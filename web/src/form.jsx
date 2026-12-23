import { useRef, useState } from 'react'
import { createRoot } from 'react-dom/client'
import { Brand, Check, Teeth } from './teeth.jsx'
import './styles.css'

const SERVICES = ['Check-up', 'Cleaning', 'Filling', 'Root canal', 'Braces or aligners', 'Something else']
const TIMES = [['Morning', '9:30 am to 12 pm', '9:30 to 12'], ['Afternoon', '12 pm to 4 pm', '12 to 4'], ['Evening', '4 pm to 6 pm', '4 to 6']]
const MESSAGES = {
  service: 'Please pick what you need.',
  name: 'Please enter your name.',
  contact: 'Please give a phone number or an email so we can reply.',
  email: 'That email address does not look right.',
  phone: 'That phone number does not look right.',
  message: 'Please pick a day above, or write your question.',
}

// The next six days the clinic is open (closed on Sundays), in Hyderabad time.
function openDays() {
  const india = new Date(Date.now() + 5.5 * 3600e3) // read with the UTC functions below
  const late = india.getUTCHours() >= 17
  const days = []
  for (let n = late ? 1 : 0; days.length < 6; n++) {
    const d = new Date(Date.UTC(india.getUTCFullYear(), india.getUTCMonth(), india.getUTCDate() + n))
    if (d.getUTCDay() === 0) continue
    const say = (o) => d.toLocaleDateString('en-IN', { timeZone: 'UTC', ...o })
    days.push({ top: n === 0 ? 'Today' : n === 1 ? 'Tomorrow' : say({ weekday: 'long' }), bottom: say({ day: 'numeric', month: 'short' }), full: say({ weekday: 'long', day: 'numeric', month: 'long', year: 'numeric' }) })
  }
  return days
}

function check(f) {
  const e = {}
  if (!f.service) e.service = MESSAGES.service
  if (!f.message.trim() && !f.day) e.message = MESSAGES.message
  if (!f.name.trim()) e.name = MESSAGES.name
  if (f.phone.trim() && !/^[+0-9 ()-]{7,20}$/.test(f.phone.trim())) e.phone = MESSAGES.phone
  if (!f.email.trim() && !f.phone.trim()) e.phone = MESSAGES.contact
  if (f.email.trim() && !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(f.email.trim())) e.email = MESSAGES.email
  return e
}

// The chosen day and time travel inside the message, so the clinic and the AI read them like any other sentence.
const compose = (f) => [
  f.message.trim() || `I would like an appointment for: ${f.service}.`,
  f.day && `Preferred day: ${f.day}${f.time ? `, in the ${f.time.toLowerCase()} (${TIMES.find(([t]) => t === f.time)[1]})` : ''}.`,
].filter(Boolean).join('\n\n')

function Field({ id, label, hint, error, children }) {
  return (
    <div className="field">
      <label htmlFor={id}>{label}{hint && <span className="hint">{hint}</span>}</label>
      {children}
      {error && <p className="error" id={`${id}-error`}>{error}</p>}
    </div>
  )
}

function Choices({ name, legend, hint, error, className, options, onClear }) {
  return (
    <fieldset className={`choices ${className}`} aria-describedby={error ? `${name}-error` : undefined}>
      <legend>{legend}{onClear ? <button type="button" className="clear" aria-label={`Clear: ${legend}`} onClick={onClear}>Clear</button> : hint && <span className="hint">{hint}</span>}</legend>
      <div>
        {options.map(({ value, top, bottom }, n) => (
          <label key={value} className="chip">
            <input type="radio" name={name} value={value} id={n === 0 ? name : undefined} />
            <span><b>{top}</b>{bottom && <small>{bottom}</small>}</span>
          </label>
        ))}
      </div>
      {error && <p className="error" id={`${name}-error`}>{error}</p>}
    </fieldset>
  )
}

function Form() {
  const [errors, setErrors] = useState({})
  const [state, setState] = useState('idle') // idle | sending | sent | failed
  const [filled, setFilled] = useState(0) // how many of the 4 needed parts are done
  const [day, setDay] = useState('')
  const [time, setTime] = useState('')
  const formRef = useRef(null)
  const [days] = useState(openDays)
  const submissionId = useRef(crypto.randomUUID()) // same id on a re-try, so it is saved only once
  const read = (form) => ({ service: '', day: '', time: '', ...Object.fromEntries(new FormData(form)) })

  async function submit(ev) {
    ev.preventDefault()
    if (state === 'sending') return
    const f = read(ev.currentTarget)
    const e = check(f)
    setErrors(e)
    const first = Object.keys(e)[0]
    if (first) {
      const field = document.getElementById(first)
      field?.focus({ preventScroll: true })
      field?.closest('.field, .choices')?.scrollIntoView({ block: 'center', behavior: matchMedia('(prefers-reduced-motion: reduce)').matches ? 'auto' : 'smooth' })
      return
    }
    setState('sending')
    const { day: _day, time: _time, ...send } = f
    try {
      const res = await fetch('/api/enquiry', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ ...send, message: compose(f), submission_id: submissionId.current }),
        signal: AbortSignal.timeout(30000),
      })
      const reply = await res.json()
      if (reply.ok) { setState('sent'); scrollTo(0, 0); return }
      if (res.status === 400) {
        setErrors(Object.fromEntries((reply.fields ?? []).map((k) => [k === 'contact' ? 'phone' : k, MESSAGES[k]])))
        return setState('idle')
      }
      setState('failed')
    } catch {
      setState('failed')
    }
  }

  // Fixing something removes its message, and settles the messages that depended on it.
  function changed(form, id) {
    const f = read(form)
    setDay(f.day); setTime(f.day && f.time)
    setFilled([f.service, f.message.trim() || f.day, f.name.trim(), f.email.trim() || f.phone.trim()].filter(Boolean).length)
    setErrors((e) => {
      const { [id]: _, ...rest } = e
      if (id === 'email' && rest.phone === MESSAGES.contact) delete rest.phone
      if (id === 'day') delete rest.message
      return rest
    })
  }
  const clear = (name) => {
    for (const radio of formRef.current.querySelectorAll(`[name="${name}"]`)) radio.checked = false
    changed(formRef.current, name)
  }
  const props = (id) => ({ id, name: id, 'aria-invalid': !!errors[id], 'aria-describedby': errors[id] ? `${id}-error` : undefined })
  const teeth = Array.from({ length: 16 }, (_, i) => ({ state: state === 'sent' ? 'open' : i < filled * 4 ? 'waiting' : undefined }))

  return (
    <main className="form-page">
      <div className="intro">
        <Brand />
        <h1>Book a visit or ask a question</h1>
        <p>A person at the clinic replies. Times and prices are always confirmed by them.</p>
        <Teeth teeth={teeth} />
        <p className="note">Demo site. This clinic is fictional, so please don&rsquo;t enter real personal details.</p>
      </div>
      {state === 'sent' ? (
        <section className="sent sheet" role="status">
          <Check />
          <h2>We have your message</h2>
          <p>Nothing is booked yet. A person at the clinic will read it and reply to confirm.</p>
          <button type="button" className="secondary wide" onClick={() => { submissionId.current = crypto.randomUUID(); setErrors({}); setFilled(0); setDay(''); setTime(''); setState('idle') }}>Send another message</button>
        </section>
      ) : (
        <form className="sheet" ref={formRef} onSubmit={submit} onChange={(ev) => changed(ev.currentTarget, ev.target.name)} noValidate>
          <Choices name="service" legend="What do you need?" className="two" error={errors.service} options={SERVICES.map((s) => ({ value: s, top: s }))} />
          <Choices name="day" legend="Which day suits you?" hint="Optional" onClear={day && (() => clear('day'))} className="days" options={days.map((d) => ({ value: d.full, top: d.top, bottom: d.bottom }))} />
          {day && <Choices name="time" legend="What time?" hint="Optional" onClear={time && (() => clear('time'))} className="three" options={TIMES.map(([t, , hours]) => ({ value: t, top: t, bottom: hours }))} />}
          <Field id="message" label={day ? 'Anything we should know?' : 'Your question'} hint={day ? 'Optional' : undefined} error={errors.message}>
            <textarea {...props('message')} rows={3} maxLength={4700} placeholder={day ? 'For example, which tooth hurts' : undefined} />
          </Field>
          <Field id="name" label="Your name" error={errors.name}><input {...props('name')} autoComplete="name" autoCapitalize="words" enterKeyHint="next" maxLength={200} /></Field>
          <div className="pair">
            <Field id="phone" label="Phone" error={errors.phone}><input {...props('phone')} type="tel" inputMode="tel" autoComplete="tel" enterKeyHint="next" maxLength={20} /></Field>
            <Field id="email" label="Email" hint="For a written reply" error={errors.email}><input {...props('email')} type="email" inputMode="email" autoComplete="email" autoCapitalize="none" enterKeyHint="send" maxLength={320} /></Field>
          </div>
          <div className="trap" aria-hidden="true"><label>Leave this empty<input name="website" tabIndex={-1} autoComplete="off" /></label></div>
          {state === 'failed' && <p className="error" role="alert">Your message was not confirmed. Please press Send again; it will not be saved twice.</p>}
          <button type="submit" className="wide" disabled={state === 'sending'}>{state === 'sending' ? 'Sending' : 'Send to the clinic'}</button>
        </form>
      )}
    </main>
  )
}

createRoot(document.getElementById('root')).render(<Form />)
