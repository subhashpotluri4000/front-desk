import assert from 'node:assert';
import { createHmac } from 'node:crypto';
import { handle } from '../whatsapp/handler.js';
const env = { verifyToken: 'test-token', appSecret: 'test-secret' };
let saved = [], n = 0;
const save = async (m) => saved.push(m);
const sign = (b, s = env.appSecret) => 'sha256=' + createHmac('sha256', s).update(b).digest('hex');
const post = (body, sig) => handle(new Request('https://x/f', { method: 'POST', body, headers: sig ? { 'x-hub-signature-256': sig } : {} }), env, save);
const get = (t, e = env) => handle(new Request(`https://x/f?hub.mode=subscribe&hub.verify_token=${t}&hub.challenge=123`), e, save);
const is = (name, a, b) => { assert.deepStrictEqual(a, b, name); console.log('PASS ', name); n++; };

const good = await get('test-token');
is('Meta check with the right token', [good.status, await good.text()], [200, '123']);
is('wrong token refused', (await get('nope')).status, 403);
is('closed until both secrets are set', (await get('', {})).status, 503);
const body = JSON.stringify({ entry: [{ changes: [{ value: { metadata: { phone_number_id: '1234567890' }, contacts: [{ wa_id: '919999900000', profile: { name: 'Demo Person' } }],
  messages: [{ id: 'wamid.1', from: '919999900000', timestamp: '1766480000', type: 'text', text: { body: 'hi' } },
             { id: 'wamid.2', from: '919999900000', timestamp: '1766480001', type: 'image' }] } }] }] });
is('unsigned refused', (await post(body)).status, 401);
is('signed with another secret refused', (await post(body, sign(body, 'other'))).status, 401);
is('changed after signing refused', (await post(body.replace('hi', 'ho'), sign(body))).status, 401);
is('nothing was saved by those', saved.length, 0);
is('signed message accepted', (await post(body, sign(body))).status, 200);
is('text and photo saved', saved.map((m) => [m.phone, m.name, m.body]),
  [['+919999900000', 'Demo Person', 'hi'], ['+919999900000', 'Demo Person', '[sent: image, open WhatsApp to see it]']]);
is('remembers which number it came to', saved.map((m) => m.via), ['1234567890', '1234567890']);
saved = [];
const status = JSON.stringify({ entry: [{ changes: [{ value: { statuses: [{ id: 'a', status: 'read' }] } }] }] });
is('delivery receipts save nothing', [(await post(status, sign(status))).status, saved.length], [200, 0]);
is('too large refused', (await post('x'.repeat(600000), 'sha256=0')).status, 413);
await assert.rejects(handle(new Request('https://x/f', { method: 'POST', body, headers: { 'x-hub-signature-256': sign(body) } }), env, async () => { throw new Error('db down'); }));
console.log('PASS  a failed save is not reported as ok'); n++;
const pp = await handle(new Request('https://x/f?page=privacy'), {}, save);
is('privacy policy is public', [pp.status, (await pp.text()).startsWith('Privacy policy')], [200, true]);
console.log(n + ' passed');
