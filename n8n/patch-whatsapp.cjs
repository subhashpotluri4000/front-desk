// Adds the "send on WhatsApp" step to YOUR inbox workflow, so your sheet choice and logins stay as they are.
// Usage: node patch-whatsapp.cjs <exported workflow 6> <output file>
const fs = require('fs');
const [from, to] = process.argv.slice(2);
const parsed = JSON.parse(fs.readFileSync(from, 'utf8'));
const w = Array.isArray(parsed) ? parsed[0] : parsed;
const node = (name) => { const n = w.nodes.find((x) => x.name === name); if (!n) throw new Error(`"${name}" is missing. Nothing was changed.`); return n; };
const link = (name) => ({ node: name, type: 'main', index: 0 });
const [x, y] = node('Send the email').position;
w.nodes = w.nodes.filter((n) => n.name !== 'On WhatsApp?' && n.name !== 'Send on WhatsApp');
w.nodes.push({
  id: 'fd-0410', name: 'On WhatsApp?', type: 'n8n-nodes-base.if', typeVersion: 2.2, position: [x - 200, y - 180],
  parameters: { conditions: { options: { caseSensitive: true, leftValue: '', typeValidation: 'loose', version: 2 },
    conditions: [{ id: 'wa', leftValue: '={{ $json.result.channel }}', rightValue: 'whatsapp', operator: { type: 'string', operation: 'equals' } }],
    combinator: 'and' }, options: {} },
}, {
  // no retry on failure: a retry could send the same message twice
  id: 'fd-0411', name: 'Send on WhatsApp', type: 'n8n-nodes-base.httpRequest', typeVersion: 4.2, position: [x, y - 180], onError: 'continueErrorOutput',
  parameters: {
    method: 'POST', url: '=https://graph.facebook.com/v27.0/{{ $json.result.from }}/messages',
    authentication: 'genericCredentialType', genericAuthType: 'httpHeaderAuth',
    sendBody: true, specifyBody: 'json',
    jsonBody: "={{ JSON.stringify({ messaging_product: 'whatsapp', to: $json.result.to, type: 'text', text: { preview_url: false, body: $json.result.text } }) }}",
    options: { timeout: 30000 },
  },
  credentials: { httpHeaderAuth: { id: 'fdWhatsApp000001', name: 'WhatsApp token' } },
});
w.connections['Claimed?'].main[0] = [link('On WhatsApp?')];
w.connections['On WhatsApp?'] = { main: [[link('Send on WhatsApp')], [link('Send the email')]] };
w.connections['Send on WhatsApp'] = { main: [[link('Log: sent')], [link('Log: send failed')]] };
fs.writeFileSync(to, JSON.stringify(w, null, 2));
console.log('Inbox can now reply on WhatsApp.');
