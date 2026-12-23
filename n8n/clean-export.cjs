// Cleans exported workflows before they are shared: no sheet id, test data, owner details or login data.
const fs = require('fs'), path = require('path');
const [from, to] = process.argv.slice(2);
for (const f of fs.readdirSync(from).filter((f) => f.endsWith('.json'))) {
  const w = JSON.parse(fs.readFileSync(path.join(from, f), 'utf8'));
  if (!w.id.startsWith('fd')) continue; // only Front Desk workflows
  for (const n of w.nodes) {
    if (n.parameters?.documentId) n.parameters.documentId = { __rl: true, mode: 'id', value: 'CHOOSE_YOUR_SHEET_HERE' };
    if (n.name === 'Which sheet') n.parameters.jsCode = n.parameters.jsCode.replace(/sheetId = '[^']*'/, "sheetId = 'CHOOSE_YOUR_SHEET_HERE'");
    for (const [type, c] of Object.entries(n.credentials ?? {})) n.credentials[type] = { id: c.id, name: c.name }; // label only
  }
  const clean = { id: w.id, name: w.name, nodes: w.nodes, connections: w.connections, settings: w.settings, active: false, pinData: {} };
  fs.writeFileSync(path.join(to, w.id + '.json'), JSON.stringify(clean, null, 2) + '\n');
  console.log('Saved', w.name);
}
