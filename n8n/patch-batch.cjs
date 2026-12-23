// Fix: when several messages arrive together, each one now gets its own sheet row.
// Usage: node patch-batch.cjs <exported workflow 2> <output file>
const fs = require('fs');
const [from, to] = process.argv.slice(2);
const parsed = JSON.parse(fs.readFileSync(from, 'utf8'));
const w = Array.isArray(parsed) ? parsed[0] : parsed;
for (const n of w.nodes) if (n.type.endsWith('.executeWorkflow')) n.parameters.mode = 'each';
fs.writeFileSync(to, JSON.stringify(w, null, 2));
