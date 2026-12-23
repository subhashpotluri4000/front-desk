// Puts the sheet YOU chose in workflow 3 into the invoice workflow.
// Usage: node patch-invoice.cjs <exported workflow 3> <invoice workflow file> <output file>
const fs = require('fs');
const [crmFile, invoiceFile, to] = process.argv.slice(2);
const one = (f) => { const w = JSON.parse(fs.readFileSync(f, 'utf8')); return Array.isArray(w) ? w[0] : w; };
const value = String(one(crmFile).nodes.find((n) => n.name === 'Write the row')?.parameters?.documentId?.value ?? '');
const id = value.match(/\/d\/([\w-]+)/)?.[1] ?? value;
if (!/^[\w-]+$/.test(id) || id === 'CHOOSE_YOUR_SHEET_HERE') throw new Error('No sheet is chosen in workflow 3. Nothing was changed.');
const w = one(invoiceFile);
const node = w.nodes.find((n) => n.name === 'Which sheet');
node.parameters.jsCode = node.parameters.jsCode.replace('CHOOSE_YOUR_SHEET_HERE', () => id);
fs.writeFileSync(to, JSON.stringify(w, null, 2));
console.log('Invoices will go to your sheet.');
