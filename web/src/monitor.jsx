import { useCallback, useEffect, useState } from 'react'
import { createRoot } from 'react-dom/client'
import { Brand, Tally, Teeth } from './teeth.jsx'
import './styles.css'

const KEY = 'frontdesk-passcode'
const recall = () => { try { return sessionStorage.getItem(KEY) ?? '' } catch { return '' } }
const remember = (v) => { try { sessionStorage.setItem(KEY, v) } catch { /* memory only */ } }
const GROUPS = { sorting: 'Sorting', extraction: 'Pulling out details', facts: 'Clinic facts', approval: 'Approval rules', safety: 'Safety' }
const PROBLEMS = { send_failed: 'Emails not sent', sheet_failed: 'CRM sheet not updated', sheet_reply_failed: 'CRM "Replied" not marked', analysis_failed: 'AI step not saved', booking_failed: 'Bookings not made', invoice_failed: 'Invoices not read' }
// Paid-tier list price of the main model in US dollars per million tokens, checked 23 Dec 2026. The free tier costs nothing.
const PRICE = { in: 0.25, out: 1.5 }

const when = (t) => new Date(t).toLocaleString('en-IN', { day: 'numeric', month: 'short', hour: '2-digit', minute: '2-digit', timeZone: 'Asia/Kolkata' })
const usd = (i, o) => `$${((i * PRICE.in + o * PRICE.out) / 1e6).toFixed(4)}`
const pct = (a, b) => (b ? `${Math.round((100 * a) / b)}%` : 'none')
const num = (n) => Number(n).toLocaleString('en-IN')

const Rows = ({ rows }) => <dl>{rows.map(([k, v]) => <div key={k}><dt>{k}</dt><dd>{v}</dd></div>)}</dl>

function Monitor() {
  const [passcode, setPasscode] = useState(recall)
  const [typed, setTyped] = useState('')
  const [data, setData] = useState(null)
  const [problem, setProblem] = useState('')

  const load = useCallback(async (code) => {
    try {
      const r = await fetch('/api/monitor', { headers: { 'x-frontdesk-passcode': code } })
      if (r.status === 401 || r.status === 403) { setPasscode(''); setProblem('That passcode is not right.'); return }
      if (r.status === 429) { setProblem('Too many requests. Wait a minute.'); return }
      if (!r.ok) throw new Error()
      setData(await r.json()); setProblem(''); remember(code)
    } catch { setProblem('Cannot reach Front Desk. Check that Docker Desktop is running.') }
  }, [])

  useEffect(() => {
    if (!passcode) return
    load(passcode)
    const timer = setInterval(() => load(passcode), 15000)
    return () => clearInterval(timer)
  }, [passcode, load])

  if (!passcode) return (
    <main className="passcode">
      <Brand />
      <header><h1>Monitoring</h1><p>Use the same passcode as the inbox.</p></header>
      <form className="sheet" onSubmit={(e) => { e.preventDefault(); setProblem(''); setPasscode(typed) }}>
        <div className="field"><label htmlFor="pass">Passcode</label><input id="pass" type="password" value={typed} onChange={(e) => setTyped(e.target.value)} required /></div>
        {problem && <p className="error" role="alert">{problem}</p>}
        <button type="submit">Open</button>
      </form>
    </main>
  )
  if (!data) return <main className="passcode"><Brand /><Teeth className={problem ? '' : 'sweep'} /><p role="status">{problem || 'Reading the numbers'}</p></main>

  const [run, before] = data.runs
  const w = data.week
  const score = (r) => pct(r.passed, r.answered)
  const failures = data.failures
  // Only a finished earlier run is a fair comparison.
  const dropped = run?.finished_at && before?.finished_at
    ? Object.entries(run.groups).filter(([k, g]) => before.groups[k] && g.passed / (g.answered || 1) < before.groups[k].passed / (before.groups[k].answered || 1)).map(([k]) => GROUPS[k] ?? k)
    : []

  return (
    <main className="monitor">
      <header className="top">
        <Brand />
        <nav className="sections" aria-label="Sections"><a href="/inbox/">Messages</a><a href="/inbox/#invoices">Invoices</a><a href="/monitor/" aria-current="page">Monitoring</a></nav>
      </header>
      <h1>Monitoring</h1>
      {problem && <p className="warning" role="status">{problem}</p>}

      <div className="sheets">
      <div>
      <section className="sheet">
        <h2>Latest test</h2>
        {!run ? <p>No test has been run yet. In n8n, open "Front Desk 9 - Run the tests" and press "Execute workflow".</p> : (
          <>
            <p className="score"><strong>{score(run)}</strong> {run.passed} of {run.answered} answered messages passed. {when(run.started_at)}.</p>
            {!run.finished_at && <p className="warning" role="status">Still running or stopped early: {run.done} of {run.total} done.</p>}
            {run.done > run.answered && <p className="warning">{run.done - run.answered} got no answer from the AI service (busy or over the free limit). They are not counted in the score.</p>}
            {dropped.length > 0 && <p className="warning" role="alert">Worse than the run before: {dropped.join(', ')}.</p>}
            <ul className="groups">
              {Object.keys(GROUPS).filter((k) => run.groups[k]).map((k) => {
                const g = run.groups[k]
                return <li key={k}><span>{GROUPS[k]}</span><strong>{g.passed} of {g.answered}</strong><Tally passed={g.passed} total={g.answered} /></li>
              })}
            </ul>
            <Rows rows={[['Average time per message', run.avg_ms ? `${(run.avg_ms / 1000).toFixed(1)} s` : 'none'], ['Slowest', run.max_ms ? `${(run.max_ms / 1000).toFixed(1)} s` : 'none'],
              ['Tokens used', `${num(run.tokens_in)} in, ${num(run.tokens_out)} out`], ['Cost on the free tier', 'Rs 0'], ['Same run on the paid tier', `about ${usd(run.tokens_in, run.tokens_out)}`]]} />
          </>
        )}
      </section>

      {failures.length > 0 && (
        <section className="sheet">
          <h2>What failed ({failures.length})</h2>
          <ul className="fails">{failures.map((f) => (
            <li key={f.case_id}>
              <details>
                <summary><strong>{GROUPS[f.grp] ?? f.grp}</strong> {f.answered ? f.failed.join('; ') : 'No answer from the AI service'}</summary>
                <p>Message: {f.message}</p>
                <p>Reply drafted: {f.reply || 'none'}</p>
              </details>
            </li>
          ))}</ul>
        </section>
      )}

      {data.runs.length > 1 && (
        <section className="sheet">
          <h2>Earlier runs</h2>
          <Rows rows={data.runs.slice(1).map((r) => [when(r.started_at), `${score(r)} (${r.passed} of ${r.answered})${r.finished_at ? '' : ', not finished'}`])} />
        </section>
      )}

      </div>
      <section className="sheet">
        <h2>Real messages, last 7 days</h2>
        <Rows rows={[['Messages received', w.messages], ['Sorted by the AI', w.sorted_by_ai], ['AI did not answer', w.no_ai_answer], ['Handed to a person', w.to_a_person],
          ['Replies sent', w.sent], ['Average time to sort', w.avg_seconds ? `${w.avg_seconds} s` : 'none'], ['Slowest', w.slowest_seconds ? `${w.slowest_seconds} s` : 'none'],
          ['Tokens used', `${num(w.tokens_in)} in, ${num(w.tokens_out)} out`], ['Same on the paid tier', `about ${usd(w.tokens_in, w.tokens_out)}`],
          ['Retries made', w.retried], ['Still failing now', w.still_failing],
          ...Object.entries(w.problems).map(([k, v]) => [PROBLEMS[k] ?? k, v])]} />
      </section>
      </div>
    </main>
  )
}

createRoot(document.getElementById('root')).render(<Monitor />)
