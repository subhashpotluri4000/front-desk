// The signature detail: a quiet row of X-ray teeth. In the inbox each one is a recent message, and the lit ones are waiting.
const SHAPES = {
  molar: ['M8 78 C4 52 8 20 15 6 C19 -2 25 4 26 18 C28 34 30 48 35 52 C40 48 42 34 44 18 C45 4 51 -2 55 6 C62 20 66 52 62 78 Z', 'M5 74 C14 67 24 71 35 70 C46 71 56 67 65 74 C70 90 67 112 58 122 C51 129 43 122 35 122 C27 122 19 129 12 122 C3 112 0 90 5 74 Z'],
  premolar: ['M17 76 C15 46 24 10 34 3 C40 0 45 12 48 30 C51 48 53 62 53 76 Z', 'M13 74 C22 67 48 67 57 74 C62 92 58 112 48 122 C42 127 39 120 35 120 C31 120 28 127 22 122 C12 112 8 92 13 74 Z'],
  canine: ['M19 76 C18 40 26 4 35 -4 C44 4 52 40 51 76 Z', 'M15 73 C24 66 46 66 55 73 C60 92 52 114 38 128 C36 130 34 130 32 128 C18 114 10 92 15 73 Z'],
  incisor: ['M19 76 C19 48 27 18 35 11 C43 18 51 48 51 76 Z', 'M15 73 C24 67 46 67 55 73 C59 90 60 108 57 121 C55 126 15 126 13 121 C10 108 11 90 15 73 Z'],
}
const HALF = ['molar', 'molar', 'molar', 'premolar', 'premolar', 'canine', 'incisor', 'incisor']
const JAW = [...HALF, ...HALF.toReversed()]

const TOOTH = 'M35 11 C26 4 10 4 6 18 C2 32 10 40 13 54 C15 66 17 77 23 77 C30 77 28 55 35 55 C42 55 40 77 47 77 C53 77 55 66 57 54 C60 40 68 32 64 18 C60 4 44 4 35 11 Z'

/** teeth: up to 16 of { state: 'waiting' | 'open' | 'answered', name, onOpen }, oldest first. Those with onOpen can be clicked. */
export function Teeth({ teeth = [], label, className = '' }) {
  const row = [...Array(16).fill({}), ...teeth].slice(-16)
  return (
    <div className={`teeth ${className}`} {...(label ? { role: 'group', 'aria-label': label } : { 'aria-hidden': true })}>
      {JAW.map((kind, i) => {
        const { state, name, onOpen } = row[i]
        const art = <svg viewBox="0 -5 70 136" aria-hidden="true"><path className="root" d={SHAPES[kind][0]} /><path className="crown" d={SHAPES[kind][1]} /></svg>
        // the row sits in a gentle arch, like a jaw
        const place = { '--drop': `${Math.round(9 - (i - 7.5) ** 2 * 0.16)}px`, '--n': i }
        return onOpen
          // out of the Tab order: every message is also a normal button in the list
          ? <button key={i} type="button" tabIndex={-1} className={`tooth ${state}`} style={place} data-name={name} aria-label={name} onClick={onOpen}>{art}</button>
          : <span key={i} className={`tooth ${state ?? ''}`} style={place}>{art}</span>
      })}
    </div>
  )
}

/** A count drawn as small teeth: passed ones solid, failed ones amber. The numbers are always written next to it. */
export const Tally = ({ passed, total }) => (
  <span className="tally" aria-hidden="true">
    {Array.from({ length: total }, (_, i) => <svg key={i} viewBox="2 4 66 76" className={i < passed ? undefined : 'missed'}><path d={TOOTH} /></svg>)}
  </span>
)

export const Check = () => <svg className="check" viewBox="0 0 24 24" aria-hidden="true"><circle cx="12" cy="12" r="10.5" /><path d="M7 12.5 L10.6 16 L17 8.8" /></svg>

export const Brand = () => (
  <p className="brand">
    <svg viewBox="2 4 66 76" aria-hidden="true"><path d={TOOTH} /></svg>
    Kaveri Lane Dental
  </p>
)
