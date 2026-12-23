import { useCallback, useEffect, useRef, useState } from 'react'
import { createRoot } from 'react-dom/client'
import { Brand, Check, Teeth } from './teeth.jsx'
import './styles.css'

const KEY = 'frontdesk-passcode'
const remember = (v) => { try { v ? sessionStorage.setItem(KEY, v) : sessionStorage.removeItem(KEY) } catch { /* memory only */ } }
const LIST = 'frontdesk-list-hidden'
const recall = () => { try { return sessionStorage.getItem(KEY) ?? '' } catch { return '' } }

const EVENTS = {
  received: 'Message received', duplicate_ignored: 'Same message again, ignored', sheet_saved: 'Added to the CRM sheet',
  sheet_failed: 'Could not add to the CRM sheet', analysed: 'Sorted by the AI', analysis_failed: 'The AI step failed',
  approved: 'You approved the reply', rejected: 'You rejected it', sent: 'Reply sent', send_failed: 'The reply could not be sent',
  booked: 'Added to the clinic calendar', booking_failed: 'Booking not made',
  followup_created: 'Follow-up drafted', invoice_read: 'Invoice read and added to the sheet', invoice_failed: 'The invoice could not be read',
  sheet_replied: 'CRM sheet marked Replied', sheet_reply_failed: 'Could not mark the CRM sheet',
}
const PROBLEMS = {
  already_decided: 'This one was already decided, so nothing was sent. The list is now up to date.',
  no_email: 'There is no email address we can send to. Nothing was sent.',
  send_failed: 'The reply did not go through. Before you try again, check the Sent folder in Gmail, or WhatsApp on their phone.',
  window_closed: 'WhatsApp only allows a reply within 24 hours of their last message. Nothing was sent. Call them instead.',
  not_set_up: 'WhatsApp replies are not set up for this message. Nothing was sent.',
}
const BOOKING_PROBLEMS = {
  slot_taken: 'That time has just been taken. Pick another one.',
  already_booked: 'This message already has a booking.',
  already_decided: 'This one was rejected, so nothing was booked.',
  bad_time: 'Pick a day from today to three months ahead, during opening hours.',
  no_calendar: 'There is no calendar called "Clinic bookings" in the demo Gmail. Nothing was booked.',
  calendar_down: 'Google Calendar did not answer. Look in the calendar before you try again.',
}
const LABELS = { preferred_date_text: 'Day asked', preferred_time_text: 'Time asked', invoice_number: 'Invoice number', amount_text: 'Amount' }
const STEPS = { ai: 'The AI could not sort it', sheet: 'Not added to the CRM sheet', invoice: 'The invoice could not be read' }
const CHANNELS = { email: 'Email', web_form: 'Web form', follow_up: 'Follow-up', whatsapp: 'WhatsApp' }
const DAY = 23 * 60 * 60 * 1000 + 55 * 60 * 1000
const inIndia = (t, options) => new Date(t).toLocaleString('en-IN', { timeZone: 'Asia/Kolkata', ...options })
const bookedDay = (t) => inIndia(t, { weekday: 'long', day: 'numeric', month: 'long' })
const bookedTime = (t) => inIndia(t, { hour: 'numeric', minute: '2-digit', hour12: true })
const clock = (hhmm) => { const [h, m] = hhmm.split(':').map(Number); return `${h % 12 || 12}:${String(m).padStart(2, '0')} ${h < 12 ? 'am' : 'pm'}` }
const today = () => new Date().toLocaleDateString('en-CA', { timeZone: 'Asia/Kolkata' })
const confirmation = (i) => `Hello ${i.sender_name || i.extracted?.name || 'there'},\n\nYour appointment at Kaveri Lane Dental is booked for ${bookedDay(i.booking.starts_at)} at ${bookedTime(i.booking.starts_at)}.\n\nPlease call us if you need to change it.`
const time = (t) => new Date(t).toLocaleString('en-IN', { day: 'numeric', month: 'short', hour: '2-digit', minute: '2-digit' })
const short = (t) => new Date(t).toDateString() === new Date().toDateString() ? new Date(t).toLocaleTimeString('en-IN', { hour: 'numeric', minute: '2-digit', hour12: true }) : new Date(t).toLocaleDateString('en-IN', { day: 'numeric', month: 'short' })
const who = (i) => i.sender_name || i.sender_email || i.sender_phone || 'Unknown sender'

async function api(passcode, path, body) {
  const res = await fetch(path, {
    method: body ? 'POST' : 'GET',
    headers: { 'x-frontdesk-passcode': passcode, ...(body && { 'Content-Type': 'application/json' }) },
    body: body && JSON.stringify(body),
    signal: AbortSignal.timeout(60000),
  })
  if (res.status === 401 || res.status === 403) throw new Error('passcode')
  if (res.status === 429) throw new Error('slow')
  return res.json()
}

// Shows what the clinic calendar has free on a day, and books only when the owner presses the button.
function Booking({ item, passcode, onBooked }) {
  const wanted = item.extracted?.preferred_time
  const [date, setDate] = useState(item.extracted?.preferred_date ?? '')
  const [pick, setPick] = useState('')
  const [day, setDay] = useState(null)
  const [problem, setProblem] = useState('')
  const [busy, setBusy] = useState(false)
  const [round, setRound] = useState(0)

  useEffect(() => {
    setDay(null); setPick('')
    if (!date || date < today()) return
    let stale = false
    api(passcode, '/api/inbox/slots', { date })
      .then((d) => {
        if (stale) return
        if (!d.ok) return setProblem(BOOKING_PROBLEMS[d.reason] ?? 'Could not read the calendar.')
        setDay(d); if (d.slots.includes(wanted)) setPick(wanted)
      })
      .catch(() => !stale && setProblem('Could not read the calendar.'))
    return () => { stale = true }
  }, [date, passcode, wanted, round])

  async function book() {
    setBusy(true); setProblem('')
    try {
      const r = await api(passcode, '/api/inbox/book', { message_id: item.id, date, time: pick })
      if (!r.ok) { setProblem(BOOKING_PROBLEMS[r.reason] ?? 'Nothing was booked.'); setRound((n) => n + 1) }
      await onBooked(r.ok)
    } catch {
      setProblem('No answer came back. Look in the calendar before you try again.')
    }
    setBusy(false)
  }

  return (
    <section className="booking">
      <h3>Appointment</h3>
      <label htmlFor="day">Day</label>
      <input id="day" type="date" min={today()} value={date} onChange={(e) => { setDate(e.target.value); setProblem('') }} />
      {!item.extracted?.preferred_date && !date && <p className="why">They did not name an exact day. Pick one to see free times.</p>}
      {date && date < today() && <p className="why">That day has passed.</p>}
      {date >= today() && !day && !problem && <p className="why">Reading the calendar</p>}
      {day && (
        <>
          {day.closed && <p className="why">The clinic is closed on Sundays.</p>}
          {!day.closed && day.slots.length === 0 && <p className="why">Nothing is free that day.</p>}
          {wanted && date === item.extracted?.preferred_date && !day.closed && (
            <p>They asked for {clock(wanted)}. {day.slots.includes(wanted) ? 'It is free.' : 'It is not free, or is not a half-hour start in opening hours.'}</p>
          )}
          <div className="slots" role="group" aria-label="Free times">
            {day.slots.map((t) => <button type="button" key={t} className="secondary" aria-pressed={t === pick} onClick={() => setPick(t)}>{clock(t)}</button>)}
          </div>
        </>
      )}
      {problem && <p className="error" role="alert">{problem}</p>}
      <div className="actions">
        <button type="button" disabled={busy || !pick} onClick={book}>{busy ? 'Booking' : pick ? `Book ${clock(pick)}` : 'Pick a time'}</button>
      </div>
    </section>
  )
}

// A short message at the bottom after something worked. It waits while the mouse is on it.
function Toast({ toast, onClose }) {
  const [held, setHeld] = useState(false)
  useEffect(() => {
    if (!toast || held) return
    const timer = setTimeout(onClose, 7000)
    return () => clearTimeout(timer)
  }, [toast, held, onClose])
  return (
    <div className="toasts" role="status">
      {toast && (
        <div key={toast.key} className="toast" onPointerEnter={() => setHeld(true)} onPointerLeave={() => setHeld(false)}>
          {toast.good && <Check />}<span>{toast.text}</span>
          {toast.onNext && <button type="button" onClick={toast.onNext}>Next message</button>}
        </div>
      )}
    </div>
  )
}

function SignIn({ onSignIn, error }) {
  return (
    <main className="passcode">
      <Brand />
      <header><h1>Approvals</h1><p>Enter the inbox passcode you set in n8n.</p></header>
      <form className="sheet" onSubmit={(e) => { e.preventDefault(); const v = new FormData(e.currentTarget).get('passcode').trim(); if (v) onSignIn(v) }}>
        <div className="field">
          <label htmlFor="passcode">Passcode</label>
          <input id="passcode" name="passcode" type="password" autoComplete="current-password" autoFocus />
          {error && <p className="error" role="alert">{error}</p>}
        </div>
        <button type="submit">Open inbox</button>
      </form>
    </main>
  )
}

function Inbox() {
  const [passcode, setPasscode] = useState(recall)
  const [data, setData] = useState(null)
  const [signInError, setSignInError] = useState('')
  const [notice, setNotice] = useState('')
  const [openId, setOpenId] = useState(null)
  const [tab, setTab] = useState(() => location.hash === '#invoices' ? 'invoices' : 'messages')
  const [reading, setReading] = useState(false) // phones show the list or one item, not both
  const [hidden, setHidden] = useState(() => { try { return localStorage.getItem(LIST) === '1' } catch { return false } }) // the side list, on computers
  const [edits, setEdits] = useState({}) // kept per message, so a refresh never wipes what you typed
  const [busy, setBusy] = useState('') // 'approve' or 'reject' while it is being done
  const [toast, setToast] = useState(null)
  const [byKey, setByKey] = useState(false) // moving by keyboard is instant, without the fade
  const [justSent, setJustSent] = useState(null)
  const closeToast = useCallback(() => setToast(null), [])
  const step = useRef(null)

  const load = useCallback(async (code) => {
    try {
      const d = await api(code, '/api/inbox/list')
      if (!Array.isArray(d?.waiting)) throw new Error('bad')
      setData(d); setSignInError(''); remember(code)
    } catch (e) {
      if (e.message === 'passcode') { remember(''); setPasscode(''); setData(null); setSignInError('That passcode is not right.') }
      else if (e.message === 'slow') setNotice('Too many requests. Wait a minute.')
      else setNotice('Cannot reach Front Desk. Check that Docker Desktop is running.')
    }
  }, [])

  useEffect(() => {
    if (!passcode) return
    load(passcode)
    const timer = setInterval(() => load(passcode), 20000)
    return () => clearInterval(timer)
  }, [passcode, load])

  const toggleList = () => setHidden((h) => { try { localStorage.setItem(LIST, h ? '0' : '1') } catch { /* this visit only */ } return !h })

  // J and K move through the list. Nothing can be sent from the keyboard shortcut.
  useEffect(() => {
    const onKey = (e) => {
      if (e.ctrlKey || e.metaKey || e.altKey || e.target.closest?.('input, textarea, select')) return
      const by = { j: 1, k: -1 }[e.key.toLowerCase()]
      if (by && step.current) { e.preventDefault(); step.current(by) }
    }
    addEventListener('keydown', onKey)
    return () => removeEventListener('keydown', onKey)
  }, [])

  // A newly opened message starts at its top; going back returns to the same place in the list.
  const detail = useRef(null)
  const listAt = useRef(0)
  useEffect(() => { detail.current?.scrollTo(0, 0) }, [openId])
  useEffect(() => { if (matchMedia('(max-width: 760px)').matches) scrollTo(0, reading ? 0 : listAt.current) }, [reading, openId])

  const count = data?.waiting.length
  useEffect(() => { document.title = `${count ? `(${count}) ` : ''}Approvals - Kaveri Lane Dental (demo)` }, [count])

  if (!passcode) return <SignIn error={signInError} onSignIn={(v) => { setSignInError(''); setPasscode(v) }} />
  if (!data) return <main className="passcode"><Brand /><Teeth className={notice ? '' : 'sweep'} /><p role="status">{notice || 'Opening the inbox'}</p></main>

  // Invoices have their own tab, so they are not mixed with patients' messages.
  const onTab = (i) => Boolean(i.invoice) === (tab === 'invoices')
  const invoicesWaiting = data.waiting.filter((i) => i.invoice).length
  const waiting = data.waiting.filter(onTab)
  const failed = tab === 'invoices' ? [] : data.failed ?? []
  const bounced = data.decided.filter(onTab).filter((i) => i.bounced)
  const decided = data.decided.filter(onTab).filter((i) => !i.bounced)
  const all = [...waiting, ...bounced, ...decided]
  const item = all.find((i) => i.id === openId) ?? all[0]
  const edit = item ? edits[item.id] : undefined
  const setEdit = (v) => setEdits((e) => ({ ...e, [item.id]: v }))
  const draft = !item ? '' : item.booking?.status === 'booked' ? confirmation(item) : item.reply_draft
  const text = item ? edit ?? draft : ''
  // WhatsApp's rule: a free reply only within 24 hours of their latest message. The database checks this again.
  const isWa = item?.channel === 'whatsapp'
  const waOpen = isWa && [...data.waiting, ...data.decided].some((i) => i.channel === 'whatsapp'
    && i.sender_phone === item.sender_phone && Date.now() - new Date(i.received_at) < DAY)
  const canSend = item && (isWa ? waOpen : item.can_email)
  const open = (id) => { if (!reading) listAt.current = scrollY; setByKey(false); setOpenId(id); setNotice(''); setReading(true) }

  async function decide(action) {
    if (busy) return
    setBusy(action); setNotice(''); setToast(null)
    setOpenId(item.id)
    const next = waiting[waiting.indexOf(item) + 1] ?? waiting.find((i) => i.id !== item.id)
    try {
      const r = await api(passcode, '/api/inbox/decide', { message_id: item.id, action, text })
      if (r.ok) {
        const sent = action === 'approve'
        if (sent) setJustSent(item.id)
        setToast({ key: `${item.id}${action}`, good: sent, text: sent ? `Sent to ${who(item)}` : 'Rejected. Nothing was sent.', onNext: next && (() => { open(next.id); setToast(null) }) })
      } else setNotice(PROBLEMS[r.reason] ?? 'That did not work. Nothing was changed.')
    } catch {
      setNotice('No answer came back. Look at the history below before you try again.')
    }
    await load(passcode)
    setBusy('')
  }

  const label = (i) => i.bounced ? 'Not delivered, call the patient' : ({ sent: '', rejected: 'Rejected', send_failed: 'Send failed', approved: 'Sending' })[i.reply_status]
    ?? i.needs_person_reason
  const row = (i) => (
    <li key={i.id}>
      <button type="button" className="row" id={`row-${i.id}`} aria-current={i.id === item?.id} onClick={() => open(i.id)}>
        <span className="row-top"><strong>{who(i)}</strong><span>{short(i.received_at)}</span></span>
        <span className="row-subject">{i.subject || i.body.slice(0, 80)}</span>
        {label(i) && <span className="row-kind">{label(i)}</span>}
      </button>
    </li>
  )
  const picked = item ? Object.entries(item.extracted ?? {}).filter(([k, v]) => v && k !== 'preferred_date' && k !== 'preferred_time') : []
  // The row of teeth: the 16 newest messages, the waiting ones lit.
  const newest = [...data.waiting, ...data.decided].sort((a, b) => new Date(a.received_at) - new Date(b.received_at)).slice(-16)
  const teeth = newest.map((i) => {
    const waits = data.waiting.includes(i)
    return {
      state: i.id === item?.id ? 'open' : waits ? 'waiting' : 'answered', name: `${who(i)}, ${waits ? 'waiting' : 'answered'}`,
      onOpen: () => { setTab(i.invoice ? 'invoices' : 'messages'); open(i.id) },
    }
  })
  step.current = (by) => {
    const to = all[all.indexOf(item) + by]
    if (!to) return
    setOpenId(to.id); setNotice(''); setByKey(true)
    document.getElementById(`row-${to.id}`)?.scrollIntoView({ block: 'nearest' })
  }
  const canAct = item && ['none', 'pending_approval', 'send_failed'].includes(item.reply_status)

  return (
    <div className={`inbox${reading ? ' reading' : ''}${hidden ? ' wide-open' : ''}`}>
      <header className="top">
        <button type="button" className="toggle" aria-expanded={!hidden} aria-controls="list" title={hidden ? 'Show the list' : 'Hide the list'} aria-label="Message list" onClick={toggleList}>
          <svg viewBox="0 0 24 24" aria-hidden="true"><rect x="3" y="4.5" width="18" height="15" rx="2.5" /><path className="pane" d="M5.5 4.5 H9.5 V19.5 H5.5 A2.5 2.5 0 0 1 3 17 V7 A2.5 2.5 0 0 1 5.5 4.5 Z" /></svg>
        </button>
        <Brand />
        <Teeth teeth={teeth} label="The last 16 messages. The lit ones are waiting." />
        <nav className="sections" aria-label="Sections">
          {[['messages', 'Messages', data.waiting.length - invoicesWaiting], ['invoices', 'Invoices', invoicesWaiting]].map(([k, name, n]) => (
            <button key={k} type="button" aria-current={tab === k ? 'page' : undefined} onClick={() => { setTab(k); setOpenId(null); setNotice(''); setReading(false) }}>{name}{n > 0 && ` (${n})`}</button>
          ))}
          <a href="/monitor/">Monitoring</a>
        </nav>
      </header>
      <nav className="list" id="list" aria-label={tab === 'invoices' ? 'Invoices' : 'Messages'}><div className="list-in">
        <h1>{waiting.length ? `${waiting.length} waiting for you` : 'Nothing is waiting'}</h1>
        <ul>{waiting.map(row)}</ul>
        {bounced.length > 0 && <><h2>Not delivered</h2><ul>{bounced.map(row)}</ul></>}
        {failed.length > 0 && (
          <>
            <h2>Still failing</h2>
            <ul className="failed">{failed.map((f) => (
              <li key={f.id + f.step}>
                <details>
                  <summary><strong>{f.who}</strong><span>{STEPS[f.step]}</span></summary>
                  <p>{[time(f.received_at), f.phone, f.subject].filter(Boolean).join(', ')}</p>
                  <p>{f.body}</p>
                  <p>It was tried again 3 times. Please handle this one yourself.</p>
                </details>
              </li>
            ))}</ul>
          </>
        )}
        {decided.length > 0 && <><h2>Decided</h2><ul className="quiet">{decided.map(row)}</ul></>}
        <p className="signout"><button type="button" className="secondary" onClick={() => { remember(''); setPasscode(''); setData(null) }}>Lock inbox</button></p>
      </div></nav>
      <main className="detail sheet" ref={detail}>
        <button type="button" className="back secondary" onClick={() => setReading(false)}>Back to list</button>
        {notice && <p className="warning" role="status">{notice}</p>}
        {!item ? (
          <div className="empty">
            <h2>{tab === 'invoices' ? 'No invoices yet' : 'No messages yet'}</h2>
            <p>{tab === 'invoices' ? 'When a supplier emails a PDF, it is read and shown here.' : 'When someone writes by email, WhatsApp or the web form, a tooth lights up and the message opens here.'}</p>
          </div>
        ) : (
          <div key={item.id} className={`item${item.bounced ? ' alerted' : ''}${byKey ? ' still' : ''}`}>
            <header>
              <h2>{who(item)}</h2>
              <p>{CHANNELS[item.channel]}, {time(item.received_at)}</p>
              {[item.sender_email, item.sender_phone].filter((v) => v && v !== who(item)).map((v) => <p key={v}>{v}</p>)}
            </header>
            {item.bounced && <p className="warning" role="alert">Not delivered. The email to {item.sender_email} bounced back, so they have not read your reply. {item.sender_phone || item.extracted?.phone ? `Call them on ${item.sender_phone || item.extracted.phone}.` : 'There is no phone number on this message.'}</p>}
            <div className="about">
            <section>{(item.subject || item.channel === 'follow_up') && <h3>{item.subject || 'Why this is here'}</h3>}<blockquote className={item.body.length > 220 ? 'long' : undefined}>{item.body}</blockquote></section>
            {item.invoice && (
              <section>
                <h3>Invoice</h3>
                {item.invoice.bank_changed && <p className="warning" role="alert">The bank account is different from this supplier's first invoice. This is a common fraud. Phone them on a number you already have before paying.</p>}
                {item.invoice.duplicate && <p className="warning" role="alert">This invoice number was already received. Do not pay it twice.</p>}
                <dl>
                  {[['Supplier', item.invoice.supplier], ['Invoice number', item.invoice.invoice_number], ['Amount', item.invoice.amount && `${item.invoice.currency ?? ''} ${item.invoice.amount}`],
                    ['Invoice date', item.invoice.invoice_date], ['Due date', item.invoice.due_date], ['Account ends', item.invoice.account_ends]]
                    .filter(([, v]) => v).map(([k, v]) => <div key={k}><dt>{k}</dt><dd>{v}</dd></div>)}
                </dl>
                <p className="why">{item.invoice.in_sheet ? 'Added to the Invoices tab of your sheet.' : 'Not in the sheet yet.'} Nothing is ever paid from here.</p>
              </section>
            )}
            <section aria-label="What was picked out"><dl>
              <div><dt>Kind</dt><dd>{item.category.replace('_', ' ')}{item.urgency === 'high' && ', urgent'}</dd></div>
              {picked.map(([k, v]) => <div key={k}><dt>{LABELS[k] ?? k.replaceAll('_', ' ')}</dt><dd>{v}</dd></div>)}
            </dl></section>
            </div>
            <div className="act">
            {item.booking?.status === 'booked' ? (
              <section className="booking"><h3>Appointment</h3><p>In the clinic calendar: {bookedDay(item.booking.starts_at)} at {bookedTime(item.booking.starts_at)}.</p></section>
            ) : canAct && (item.category === 'booking' || item.extracted?.preferred_date) && (
              <Booking key={item.id} item={item} passcode={passcode} onBooked={async (ok) => {
                setOpenId(item.id)
                await load(passcode)
                if (ok) { setEdit(undefined); setToast({ key: `${item.id}booked`, good: true, text: 'Added to the clinic calendar. Now check the reply.' }) }
              }} />
            )}
            <section className="reply">
              <h3>{canAct ? 'Reply' : item.reply_status === 'rejected' ? 'Draft that was rejected' : 'Reply'}</h3>
              {canAct ? (
                <>
                  <textarea aria-label="Reply" rows={6} maxLength={isWa ? 4096 : 5000} value={text} placeholder="No draft. Write your reply here." onChange={(e) => setEdit(e.target.value)} />
                  {item.booking?.status === 'booked' && <p className="why">Booked. The reply now confirms the time; it is sent only when you press Approve and send.</p>}
                  {item.needs_person_reason && <p className="why">Check this one: {item.needs_person_reason}.</p>}
                  {!canSend && <p className="why">{isWa ? 'More than 24 hours have passed, so WhatsApp will not take a reply. Call them, then press Reject to clear it.' : 'There is no email address to send to, so contact them yourself, then press Reject to clear it.'}</p>}
                  <div className="actions">
                    <button type="button" disabled={Boolean(busy) || !canSend || !text.trim()} onClick={() => decide('approve')}>{busy === 'approve' ? 'Sending' : 'Approve and send'}</button>
                    {edit !== undefined && edit !== draft && <button type="button" className="secondary" onClick={() => setEdit(undefined)}>Undo my edits</button>}
                    <button type="button" className="secondary" disabled={Boolean(busy)} onClick={() => decide('reject')}>{busy === 'reject' ? 'Rejecting' : 'Reject'}</button>
                  </div>
                </>
              ) : (
                <>
                  <p className="draft">{item.final_reply ?? item.reply_draft}</p>
                  {item.reply_status === 'sent' && !item.bounced && <p className={justSent === item.id ? 'done fresh' : 'done'}><Check />Sent by {isWa ? 'WhatsApp' : 'email'}{item.history?.findLast((l) => l.event === 'sent') && `, ${time(item.history.findLast((l) => l.event === 'sent').at)}`}</p>}
                  {item.reply_status === 'approved' && <p className="why">This is being sent. If it stays like this, look in the Sent folder of the demo Gmail, or on WhatsApp.</p>}
                </>
              )}
            </section>
            </div>
            <details className="past"><summary>History</summary><ol className="log">{(item.history ?? []).map((l, n) => <li key={n}>{time(l.at)}  {EVENTS[l.event] ?? l.event}</li>)}</ol></details>
          </div>
        )}
      </main>
      <p className="note"><span>Demo clinic. Nothing is sent without your click.</span><span className="keys"><kbd>J</kbd> <kbd>K</kbd> next and previous message</span></p>
      <Toast toast={toast} onClose={closeToast} />
    </div>
  )
}

createRoot(document.getElementById('root')).render(<Inbox />)
