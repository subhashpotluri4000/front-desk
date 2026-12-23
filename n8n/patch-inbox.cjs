// Copies the sheet YOU chose in workflow 3 into the inbox workflow, so "Replied" goes to the same sheet.
// Usage: node patch-inbox.cjs <exported workflow 3> <inbox workflow file> <output file>
const fs = require('fs');
const [crmFile, inboxFile, to] = process.argv.slice(2);
const one = (f) => { const w = JSON.parse(fs.readFileSync(f, 'utf8')); return Array.isArray(w) ? w[0] : w; };
const write = one(crmFile).nodes.find((n) => n.name === 'Write the row');
const { documentId, sheetName } = write?.parameters ?? {};
if (!documentId?.value || documentId.value === 'CHOOSE_YOUR_SHEET_HERE') throw new Error('No sheet is chosen in workflow 3. Nothing was changed.');
const inbox = one(inboxFile);
for (const n of inbox.nodes) if (n.parameters.documentId) Object.assign(n.parameters, { documentId, sheetName });
fs.writeFileSync(to, JSON.stringify(inbox, null, 2));
console.log('Inbox prepared with your sheet.');
