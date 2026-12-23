// Changes workflow 3 to "one row per person". It edits YOUR copy, so the sheet you chose stays chosen.
// Usage: node patch-crm.cjs <exported workflow file> <output file>
const fs = require('fs');
const [from, to] = process.argv.slice(2);
let w = JSON.parse(fs.readFileSync(from, 'utf8'));
if (Array.isArray(w)) w = w[0];
const node = (name) => w.nodes.find((n) => n.name === name);
const write = node('Write the row');
if (!write) throw new Error('Could not find "Write the row" in workflow 3. Nothing was changed.');
const { documentId, sheetName } = write.parameters;
w.nodes = w.nodes.filter((n) => !['Read the CRM', 'Merge with earlier row'].includes(n.name));

const MERGE = `// One row per person, found by email address. A new message updates that row instead of adding one.
// Name and phone are only replaced when the new message actually has them.
const msg = $('Message to add').first().json;
const email = String(msg.email ?? '').trim();
// If the sheet could not be read, stop here: writing blind could wipe a name or phone. The failure is logged.
if ($('Read the CRM').all(1).length) return [];
const rows = $input.all().map((i) => i.json);
const old = email ? rows.find((r) => String(r.email ?? '').trim().toLowerCase() === email.toLowerCase()) : undefined;
const pick = (now, before) => String(now ?? '').trim() || String(before ?? '');
const ownerStatus = String(old?.status ?? '').trim();
return [{ json: {
  message_id: msg.message_id,
  received_at: $now.setZone('Asia/Kolkata').toFormat('yyyy-MM-dd HH:mm'),
  channel: msg.channel ?? '',
  name: pick(msg.name, old?.name),
  // Keep the address exactly as the sheet has it, so the row is found again. No address: a key of its own.
  email: old ? String(old.email) : email.toLowerCase() || 'no email ' + msg.message_id,
  phone: pick(msg.phone, old?.phone),
  subject: msg.subject ?? '',
  message: msg.message ?? '',
  status: !ownerStatus || ownerStatus === 'New' ? 'New' : old.message_id === msg.message_id ? ownerStatus : 'New message',
} }];`;

w.nodes.push({
  parameters: { documentId, sheetName, options: {} },
  id: 'fd-0025', name: 'Read the CRM', type: 'n8n-nodes-base.googleSheets', typeVersion: 4.5, position: [220, 0],
  credentials: write.credentials, executeOnce: true, alwaysOutputData: true,
  retryOnFail: true, maxTries: 3, waitBetweenTries: 2000, onError: 'continueErrorOutput',
}, {
  parameters: { jsCode: MERGE },
  id: 'fd-0026', name: 'Merge with earlier row', type: 'n8n-nodes-base.code', typeVersion: 2, position: [440, -60],
});

write.position = [660, -60];
write.parameters.columns.matchingColumns = ['email'];
for (const key of Object.keys(write.parameters.columns.value)) write.parameters.columns.value[key] = `={{ $json.${key} ?? '' }}`;
node('Log: row saved').position = [900, -160];
node('Log: row failed').position = [900, 100];
const note = w.nodes.find((n) => n.type === 'n8n-nodes-base.stickyNote');
if (note) note.parameters.content = '## CRM sheet\nOne row per person, found by email address. A new message updates the row.\nEvery message is still kept in the database.\nText is stored as plain text: a message starting with "=" can not become a formula.';

const to0 = (name) => ({ node: name, type: 'main', index: 0 });
w.connections = {
  'Message to add': { main: [[to0('Read the CRM')]] },
  'Read the CRM': { main: [[to0('Merge with earlier row')], [to0('Log: row failed')]] },
  'Merge with earlier row': { main: [[to0('Write the row')]] },
  'Write the row': { main: [[to0('Log: row saved')], [to0('Log: row failed')]] },
};
fs.writeFileSync(to, JSON.stringify(w, null, 2));
console.log('Workflow 3 prepared. Sheet choice kept: ' + (documentId?.value === 'CHOOSE_YOUR_SHEET_HERE' ? 'NO SHEET CHOSEN' : 'yes'));
