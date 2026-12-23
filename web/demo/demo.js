// The online demo: the real pages with a pretend server inside the browser. No keys, no database, nothing is ever sent.
import { monitoring, start } from './data.js'
import './demo.css'

const KEY = 'frontdesk-demo'
const load = () => { try { return JSON.parse(sessionStorage.getItem(KEY)) ?? start() } catch { return start() } }
const save = (s) => { try { sessionStorage.setItem(KEY, JSON.stringify(s)) } catch { /* this page only */ } }
let state = load()
save(state)
try { sessionStorage.setItem('frontdesk-passcode', 'demo') } catch { /* the page then asks for a passcode, and any word works */ }

const now = () => new Date().toISOString()
const log = (i, ...events) => i.history.push(...events.map((event) => ({ event, at: now() })))
const wait = (ms) => new Promise((r) => setTimeout(r, ms))
const pad = (v) => String(v).padStart(2, '0')

function freeSlots(date) {
  const day = new Date(`${date}T00:00:00Z`)
  if (day.getUTCDay() === 0) return { ok: true, closed: true, slots: [] }
  const taken = [...state.waiting, ...state.decided].filter((i) => i.booking).map((i) => i.booking.starts_at)
  const slots = []
  for (let m = 9 * 60 + 30; m < 18 * 60; m += 30) {
    const t = `${pad(Math.floor(m / 60))}:${pad(m % 60)}`
    if ((m / 30 + day.getUTCDate()) % 3 !== 0 && !taken.includes(`${date}T${t}:00+05:30`)) slots.push(t)
  }
  return { ok: true, closed: false, slots }
}

// A new form message. The real system asks Gemini here; the online demo fills in a ready-made draft instead.
function receive(b) {
  const picked = b.message.match(/Preferred day: (.+? \d{4})(?:, in the (\w+))?/)
  const day = picked && new Date(`${picked[1]} UTC`)
  const at = now()
  state.waiting.unshift({
    id: `form-${b.submission_id}`, channel: 'web_form', sender_name: b.name, sender_email: b.email || null, sender_phone: b.phone || null, subject: b.service, body: b.message,
    received_at: at, category: picked ? 'booking' : 'question', urgency: 'normal', needs_person_reason: null, can_email: Boolean(b.email), final_reply: null, reply_status: 'pending_approval',
    extracted: { service: b.service, ...(picked && { preferred_date_text: picked[1], preferred_time_text: picked[2], preferred_date: day.toISOString().slice(0, 10) }) },
    reply_draft: `Hello ${b.name}, thank you for writing to Kaveri Lane Dental about: ${b.service}. A member of our team will confirm the details with you shortly.`,
    bounced: false, booking: null, invoice: null, waiting: true, history: ['received', 'sheet_saved', 'analysed'].map((event) => ({ event, at })),
  })
}

async function answer(path, body) {
  state = load()
  const item = body && state.waiting.find((i) => i.id === body.message_id)
  if (path === '/api/inbox/list') return { waiting: state.waiting, decided: state.decided, failed: state.failed }
  if (path === '/api/monitor') return monitoring
  if (path === '/api/inbox/slots') { await wait(350); return freeSlots(body.date) }
  if (path === '/api/enquiry') { await wait(700); receive(body); save(state); return { ok: true } }
  if (!item) return { ok: false, reason: 'already_decided' }
  if (path === '/api/inbox/book') {
    await wait(600)
    item.booking = { status: 'booked', starts_at: `${body.date}T${body.time}:00+05:30` }
    log(item, 'booked')
  }
  if (path === '/api/inbox/decide') {
    await wait(700)
    const ok = body.action === 'approve'
    Object.assign(item, { reply_status: ok ? 'sent' : 'rejected', final_reply: body.text, waiting: false })
    log(item, ...(ok ? ['approved', 'sent'] : ['rejected']))
    state.waiting = state.waiting.filter((i) => i !== item)
    state.decided.unshift(item)
  }
  save(state)
  return { ok: true }
}

const realFetch = window.fetch
window.fetch = async (url, options) => {
  const path = new URL(url, location.href).pathname
  if (!path.startsWith('/api/')) return realFetch(url, options)
  return new Response(JSON.stringify(await answer(path, options?.body && JSON.parse(options.body))), { headers: { 'content-type': 'application/json' } })
}
// The inbox looks for new messages every 15 seconds; here every 2, so a form sent in another window shows up quickly.
const realInterval = window.setInterval
window.setInterval = (f, ms, ...rest) => realInterval(f, ms === 15000 ? 2000 : ms, ...rest)

const strip = document.createElement('nav')
strip.className = 'demo-strip'
strip.setAttribute('aria-label', 'Online demo')
strip.innerHTML = `<span><b>Online demo.</b> Made-up patients, nothing is sent.</span><a href="/">Patient form</a><a href="/inbox/">Clinic inbox</a><button type="button">Start over</button>`
const here = location.pathname === '/' ? '/' : '/inbox/'
strip.querySelector(`a[href="${here}"]`)?.setAttribute('aria-current', 'page')
strip.querySelector('button').onclick = () => { try { sessionStorage.removeItem(KEY) } catch { /* nothing saved */ } location.reload() }
document.body.prepend(strip)
document.documentElement.classList.add('demo')
