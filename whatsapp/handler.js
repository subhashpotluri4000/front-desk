// Receives WhatsApp messages from Meta. Everything a customer writes is stored as data, never obeyed.
const enc = new TextEncoder();
const hex = (buf) => [...new Uint8Array(buf)].map((b) => b.toString(16).padStart(2, '0')).join('');

function same(a, b) {
  if (a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return diff === 0;
}

async function signedByMeta(bytes, header, secret) {
  const key = await crypto.subtle.importKey('raw', enc.encode(secret), { name: 'HMAC', hash: 'SHA-256' }, false, ['sign']);
  return same('sha256=' + hex(await crypto.subtle.sign('HMAC', key, bytes)), header ?? '');
}

export function messagesIn(payload) {
  const out = [];
  for (const entry of payload?.entry ?? []) {
    for (const change of entry?.changes ?? []) {
      const value = change?.value ?? {};
      for (const m of value.messages ?? []) {
        if (!m?.id || !m?.from || m.type === 'reaction') continue;
        const contact = (value.contacts ?? []).find((c) => c.wa_id === m.from);
        const text = m.text?.body ?? m.button?.text ?? m.interactive?.button_reply?.title ?? m.interactive?.list_reply?.title;
        const seconds = Number(m.timestamp);
        out.push({
          via: String(value.metadata?.phone_number_id ?? ''),
          id: String(m.id).slice(0, 200),
          phone: '+' + String(m.from).replace(/\D/g, '').slice(0, 20),
          name: contact?.profile?.name ?? null,
          body: text ?? `[sent: ${String(m.type).slice(0, 20)}, open WhatsApp to see it]`,
          sent_at: seconds > 0 && seconds < 4e9 ? new Date(seconds * 1000).toISOString() : null,
        });
      }
    }
  }
  return out;
}

const PRIVACY = `Privacy policy: Kaveri Lane Dental demo

This is a student portfolio demo, not a real dental clinic. Please don't send real personal or medical details.

What we receive: your WhatsApp number, profile name and the messages you send to the test number.

What it's used for: testing an automated front desk. Messages may be processed by Google's Gemini AI, whose free service may use them to improve Google's products. A person approves replies where needed.

Where it's kept: in a Supabase database. It isn't sold or used for advertising.

Deleting your data: send "delete my data" to the same WhatsApp number and it will be removed by hand.

Last updated 23 December 2026.
`;

export async function handle(req, env, save) {
  // the public privacy policy that Meta asks for before it delivers real messages
  if (req.method === 'GET' && new URL(req.url).searchParams.get('page') === 'privacy') {
    return new Response(PRIVACY, { headers: { 'content-type': 'text/plain; charset=utf-8' } });
  }
  if (!env.verifyToken || !env.appSecret) return new Response('not set up', { status: 503 });

  if (req.method === 'GET') {
    // Meta's one-time check that this address is ours
    const q = new URL(req.url).searchParams;
    if (q.get('hub.mode') === 'subscribe' && same(q.get('hub.verify_token') ?? '', env.verifyToken)) {
      return new Response((q.get('hub.challenge') ?? '').slice(0, 200), { headers: { 'content-type': 'text/plain' } });
    }
    return new Response('forbidden', { status: 403 });
  }
  if (req.method !== 'POST') return new Response('method not allowed', { status: 405 });

  if (Number(req.headers.get('content-length') ?? 0) > 500000) return new Response('too large', { status: 413 });
  const bytes = new Uint8Array(await req.arrayBuffer());
  if (bytes.length > 500000) return new Response('too large', { status: 413 });
  if (!(await signedByMeta(bytes, req.headers.get('x-hub-signature-256'), env.appSecret))) {
    return new Response('bad signature', { status: 401 });
  }
  let payload;
  try { payload = JSON.parse(new TextDecoder().decode(bytes)); } catch { return new Response('bad request', { status: 400 }); }

  // an error here gives Meta a 500, and Meta sends the message again later
  for (const message of messagesIn(payload)) await save(message);
  return new Response('ok');
}
