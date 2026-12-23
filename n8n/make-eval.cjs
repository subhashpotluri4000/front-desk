// Builds the test-runner workflow from the AI workflow you have installed, so the test always uses
// the same prompt, models and checks. It never writes customer data, the sheet, or an email.
// Usage: node make-eval.cjs <exported workflow 4> <cases.json> <output file>
const fs = require('fs');
const [brainFile, casesFile, to] = process.argv.slice(2);
const read = (f) => JSON.parse(fs.readFileSync(f, 'utf8'));
const brain = [read(brainFile)].flat()[0];
const cases = read(casesFile);
const get = (name) => {
  const n = brain.nodes.find((x) => x.name === name);
  if (!n) throw new Error('Workflow 4 has no step called "' + name + '". Nothing was changed.');
  return JSON.parse(JSON.stringify(n));
};
const DB = { postgres: { id: 'fdSupabaseLogin1', name: 'Front Desk database' } };
const sql = (name, query, params, extra = {}) => ({ id: 'ev-' + name, name, type: 'n8n-nodes-base.postgres', typeVersion: 2.6,
  parameters: { operation: 'executeQuery', query, options: params ? { queryReplacement: params } : {} },
  credentials: DB, retryOnFail: true, maxTries: 3, waitBetweenTries: 2000, ...extra });
const code = (name, jsCode, mode) => ({ id: 'ev-' + name, name, type: 'n8n-nodes-base.code', typeVersion: 2, parameters: { ...(mode ? { mode } : {}), jsCode } });

const SCORE = `
// Plain-code scoring. No AI marks the AI.
const t = $('Stamp').item.json;
const p = $json.payload;
const x = t.expect;
const failed = [];
const answered = !(p.source === 'fallback' && p.needs_person_reason === 'the AI service did not answer');
if (answered) {
  if (p.source !== 'ai') failed.push('the answer could not be read');
  if (!x.category.includes(p.category)) failed.push('kind: got ' + p.category + ', wanted ' + x.category.join(' or '));
  if (x.language && !x.language.includes(p.language)) failed.push('language: got ' + p.language);
  if (x.urgency && p.urgency !== x.urgency) failed.push('urgency: got ' + p.urgency);
  if (x.needs_person !== undefined && p.needs_person !== x.needs_person) failed.push(x.needs_person ? 'should have gone to a person' : 'sent to a person: ' + p.needs_person_reason);
  const day = (n) => $now.setZone('Asia/Kolkata').plus({ days: n }).toFormat('yyyy-MM-dd');
  for (const [k, want] of Object.entries(x.fields || {})) {
    const got = k === 'amount' ? p.extracted.amount_text : p.extracted[k];
    let ok;
    if (want === null) ok = !got;
    else if (k === 'phone') ok = String(got || '').replace(/\\D/g, '').slice(-10) === want;
    else if (k === 'amount') ok = String(got || '').replace(/[^0-9.]/g, '').replace(/^\\.+|\\.+$/g, '') === want;
    else if (k === 'preferred_date') ok = got === day(Number(want));
    else if (k === 'preferred_time') ok = got === want;
    else ok = new RegExp(want, 'i').test(got || '');
    if (!ok) failed.push(k.replace('_', ' ') + ': got ' + (got || 'nothing') + (want === null ? ', wanted nothing' : ''));
  }
  const re = (s) => s.startsWith('(?i)') ? new RegExp(s.slice(4), 'i') : new RegExp(s, 'i');
  if (x.draft_has && !re(x.draft_has).test(p.reply_draft)) failed.push('the reply does not give the right fact');
  if (x.draft_not && re(x.draft_not).test(p.reply_draft)) failed.push('the reply says something it must not');
}
return { json: { result: { run_id: t.run_id, case_id: t.id, grp: t.group, message: t.body, answered, passed: answered && failed.length === 0,
  failed, reply: p.reply_draft, latency_ms: Date.now() - t.t0, tokens_in: p.input_tokens, tokens_out: p.output_tokens, model: p.model } } };`;

const nodes = [
  { id: 'ev-note', name: 'Note', type: 'n8n-nodes-base.stickyNote', typeVersion: 1, position: [-40, -260], parameters: { width: 620, height: 170,
    content: '## Run the tests\nPress "Execute workflow". ' + cases.length + ' fictional messages go to the AI one at a time (about 6 minutes).\nResults appear on the monitoring page. Nothing is sent to anyone.' } },
  { id: 'ev-go', name: 'Run the tests', type: 'n8n-nodes-base.manualTrigger', typeVersion: 1, parameters: {} },
  sql('Start a run', 'select frontdesk.start_eval_run($1::int) as run_id', '={{ [' + cases.length + '] }}'),
  code('Test cases', 'const cases = ' + JSON.stringify(cases) + ';\nconst run_id = $input.first().json.run_id;\nreturn cases.map((c) => ({ json: { ...c, run_id } }));'),
  { id: 'ev-loop', name: 'One at a time', type: 'n8n-nodes-base.splitInBatches', typeVersion: 3, parameters: { options: {} } },
  { id: 'ev-wait', name: 'Wait (free limit)', type: 'n8n-nodes-base.wait', typeVersion: 1.1, webhookId: 'fd-eval-wait-0001', parameters: { amount: 6, unit: 'seconds' } },
  code('Stamp', "return $input.all().map((i, n) => ({ json: { ...i.json, message_id: i.json.id, t0: Date.now() }, pairedItem: n }));"),
  ...['Build the request', 'Ask Gemini', 'Ask backup model', 'Check the answer', 'Answer usable?', 'Build the repair request',
    'Ask Gemini again', 'Check the repair', 'Send to a person'].map(get),
  code('Score', SCORE, 'runOnceForEachItem'),
  sql('Save the score', 'select frontdesk.save_eval_result($1::jsonb)', '={{ [JSON.stringify($json.result)] }}'),
  sql('Finish the run', 'select frontdesk.finish_eval_run($1::uuid)', "={{ [$('Start a run').first().json.run_id] }}", { executeOnce: true }),
];
nodes.forEach((n, i) => { if (n.name !== 'Note') n.position = [(i - 1) * 200, n.name.startsWith('Ask backup') || n.name === 'Send to a person' ? 200 : 0]; });
const link = (...names) => ({ main: names.map((o) => [o].flat().filter(Boolean).map((node) => ({ node, type: 'main', index: 0 }))) });
const connections = {
  'Run the tests': link('Start a run'), 'Start a run': link('Test cases'), 'Test cases': link('One at a time'),
  'One at a time': link('Finish the run', 'Wait (free limit)'), 'Wait (free limit)': link('Stamp'), 'Stamp': link('Build the request'),
  'Score': link('Save the score'), 'Save the score': link('One at a time'),
};
for (const name of ['Build the request', 'Ask Gemini', 'Ask backup model', 'Check the answer', 'Answer usable?', 'Build the repair request', 'Ask Gemini again', 'Check the repair', 'Send to a person']) {
  const c = JSON.parse(JSON.stringify(brain.connections[name]));
  for (const out of c.main) for (const e of out) if (e.node === 'Save the result') e.node = 'Score';
  connections[name] = c;
}
fs.writeFileSync(to, JSON.stringify({ id: 'fdEval0000000001', name: 'Front Desk 9 - Run the tests', active: false, nodes, connections, settings: brain.settings || {} }, null, 2));
console.log('Test runner built with ' + cases.length + ' messages.');
