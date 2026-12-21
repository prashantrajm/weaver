import { useEffect, useState, type ReactNode } from 'react'
import { AnimatePresence, motion } from 'motion/react'
import { Check } from './icons'

export interface VisualProps { active: boolean }

const spring = { type: 'spring', bounce: 0, duration: 0.45 } as const

/** Counts up every `ms` while active; back to zero when it stops. */
function useTick(active: boolean, ms: number) {
  const [tick, setTick] = useState(0)
  useEffect(() => {
    if (!active) return
    const id = setInterval(() => setTick((t) => t + 1), ms)
    return () => {
      clearInterval(id)
      setTick(0)
    }
  }, [active, ms])
  return active ? tick : 0
}

const Chip = ({ dot, children, faint, className = '' }: { dot?: ReactNode; children: ReactNode; faint?: boolean; className?: string }) => (
  <span className={`chip${faint ? ' chip-faint' : ''} ${className}`}>
    {dot && <span className="chip-icon">{dot}</span>}
    {children}
  </span>
)

/** A number that rolls in from above whenever it changes. */
const Roll = ({ value }: { value: number }) => (
  <span className="roll">
    <AnimatePresence initial={false} mode="popLayout">
      <motion.b key={value} initial={{ y: -10, opacity: 0 }} animate={{ y: 0, opacity: 1 }} exit={{ y: 10, opacity: 0 }} transition={spring}>
        {value}
      </motion.b>
    </AnimatePresence>
  </span>
)

const apps: [string, string, number][] = [
  ['Google Chrome', '#4C8BF5', 70], ['Safari', '#3AA8F0', 28], ['curl', '#A0A0A7', 42], ['Linear', '#7C6CF2', 14], ['Xcode', '#2D8CF0', 14],
]
const appOrder = [0, 2, 0, 1, 3, 0, 4, 2, 1, 0]

/** Requests keep landing: a chip's count rolls up and its icon pings. */
export function AppsVisual({ active }: VisualProps) {
  const tick = useTick(active, 420)
  const added = apps.map(() => 0)
  for (let t = 0; t < tick; t++) added[appOrder[t % appOrder.length]]++
  const last = tick > 0 ? appOrder[(tick - 1) % appOrder.length] : -1
  return (
    <div className="v-chips">
      {apps.map(([n, c, k], i) => (
        <Chip key={n} className={i === last ? 'is-ping' : ''} dot={<span className="app-dot" style={{ background: c }} />}>
          {n} <Roll value={k + added[i]} />
        </Chip>
      ))}
    </div>
  )
}

/** The tree opens: "owner" unfolds and its fields slide in. */
export function PayloadVisual({ active }: VisualProps) {
  return (
    <pre className="v-json">
      <span className="faint">▾ </span>{'{\n'}
      {'  '}<span className="j-key">"id"</span>: <span className="j-num">44838949</span>,{'\n'}
      {'  '}<span className="j-key">"name"</span>: <span className="j-str">"swift"</span>,{'\n'}
      {'  '}<motion.span className="faint caret" animate={{ rotate: active ? 90 : 0 }} transition={spring}>▸</motion.span>{' '}
      <span className="j-key">"owner"</span>: {active ? '{' : <span className="faint">{'{ 18 },'}</span>}{'\n'}
      <AnimatePresence initial={false}>
        {active && (
          <motion.span
            className="json-open"
            initial={{ height: 0, opacity: 0 }}
            animate={{ height: 'auto', opacity: 1 }}
            exit={{ height: 0, opacity: 0 }}
            transition={spring}
          >
            {'    '}<span className="j-key">"login"</span>: <span className="j-str">"swiftlang"</span>,{'\n'}
            {'    '}<span className="j-key">"type"</span>: <span className="j-str">"Organization"</span>,{'\n'}
            {'    '}<span className="j-key">"site_admin"</span>: <span className="j-num">false</span>{'\n'}
            {'  '}{'},\n'}
          </motion.span>
        )}
      </AnimatePresence>
      {'  '}<span className="j-key">"private"</span>: <span className="j-num">false</span>,{'\n'}
      {'  '}<span className="faint">▾ </span><span className="j-key">"topics"</span>: [{'\n'}
      {'    '}<span className="j-str">"compiler"</span>,{'\n'}
      {'    '}<span className="j-str">"swift"</span>{'\n'}
      {'  '}],{'\n'}
      {'  '}<span className="j-key">"default_branch"</span>: <span className="j-str">"main"</span>{'\n'}
      {'}'}
    </pre>
  )
}

/** The socket stays open: new frames arrive and push the old ones up. */
export function ProtocolsVisual({ active }: VisualProps) {
  const tick = useTick(active, 650)
  const frames = Array.from({ length: 3 }, (_, i) => {
    const n = tick + i
    return { id: n, price: (182.4 + Math.sin(n * 1.7) * 0.6 + n * 0.05).toFixed(1) }
  })
  return (
    <div className="v-stream">
      <div className="v-op"><span className="tag">query</span> RepoIssues</div>
      <div className="v-msg"><span className="up">↑</span><code>{'{"op":"subscribe"}'}</code></div>
      <div className="frames">
        <AnimatePresence initial={false} mode="popLayout">
          {frames.map((f) => (
            <motion.div
              key={f.id}
              layout
              className="v-msg"
              initial={{ opacity: 0, y: 12 }}
              animate={{ opacity: 1, y: 0 }}
              exit={{ opacity: 0, y: -12 }}
              transition={spring}
            >
              <span className="down">↓</span><code>{`{"last":${f.price}}`}</code>
            </motion.div>
          ))}
        </AnimatePresence>
      </div>
      <div className="v-op"><span className="tag grpc">gRPC</span> Orders/List</div>
    </div>
  )
}

/** Paused, edited, sent on, answered; then round again. */
export function ChangeVisual({ active }: VisualProps) {
  const step = useTick(active, 900) % 4
  const sent = active && step === 3
  return (
    <div className="v-break">
      <div className={`v-break-head${sent ? ' is-sent' : ''}`}>
        {sent ? <><Check className="ok" /> Sent · 200 OK</> : <><span className={`pause${active ? ' is-pulsing' : ''}`} /> Paused at breakpoint</>}
      </div>
      <div className="mono small"><span className="method m-POST">POST</span> /v2/login</div>
      <div className="mono small v-edit">
        <span className="j-key">"remember"</span>: <motion.span
          key={active && step >= 1 ? 'f' : 't'}
          className={`j-num${active && step === 1 ? ' is-editing' : ''}`}
          initial={{ opacity: 0, y: -4 }}
          animate={{ opacity: 1, y: 0 }}
        >{active && step >= 1 ? 'false' : 'true'}</motion.span>
      </div>
      <div className="v-break-actions">
        <span className="pill-btn">Edit</span>
        <span className="pill-btn">Abort</span>
        <motion.span className="pill-btn primary" animate={{ scale: active && step === 2 ? 0.92 : 1 }} transition={{ type: 'spring', bounce: 0.4, duration: 0.3 }}>
          Continue
        </motion.span>
      </div>
    </div>
  )
}

const answer = 'It returns 500 once the token has expired.'

/** The assistant calls Weaver, finds the failure, then writes its answer. */
export function AIVisual({ active }: VisualProps) {
  const t = useTick(active, 38)
  const found = !active || t > 14
  const typed = active ? answer.slice(0, Math.max(0, t - 20)) : answer
  return (
    <div className="v-ai">
      <div className="v-ask">Why does sign-out fail?</div>
      <div className={`v-tool mono small${active && !found ? ' is-running' : ''}`}>
        <span className="faint">weaver ·</span> list_requests <span className="faint">status: 5xx</span>
      </div>
      <motion.div className="v-hit mono small" animate={{ opacity: found ? 1 : 0, y: found ? 0 : 6 }} transition={spring}>
        <span className="method m-DELETE">DELETE</span> <span className="tone-danger">500</span> /v2/sessions/current
      </motion.div>
      <div className="v-answer">{typed}{active && typed.length < answer.length && <span className="caret-blink" />}</div>
    </div>
  )
}

const langs: [string, string][] = [
  ['cURL', "curl -X POST https://api.example.dev/v2/login"],
  ['fetch', 'await fetch("https://api.example.dev/v2/login", …)'],
  ['Python', 'requests.post("https://api.example.dev/v2/login")'],
  ['Swift', 'URLRequest(url: URL(string: "…/v2/login")!)'],
]

/** "Copy as" walks through the languages, the snippet following along. */
export function KeepVisual({ active }: VisualProps) {
  const i = useTick(active, 1000) % langs.length
  return (
    <div className="v-keep">
      <div className="v-chips">
        <Chip dot={<span className="folder" />}>Checkout bug <b>4</b></Chip>
        <Chip dot={<span className="folder" />}>Login flow <b>7</b></Chip>
      </div>
      <div className="langs">
        {langs.map(([l], k) => (
          <span key={l} className={k === i ? 'is-on' : ''}>
            {k === i && <motion.span layoutId="lang-pill" className="lang-pill" transition={spring} />}
            <span className="lang-label">{l}</span>
          </span>
        ))}
      </div>
      <AnimatePresence initial={false} mode="wait">
        <motion.code key={i} className="v-curl" initial={{ opacity: 0, y: 4 }} animate={{ opacity: 1, y: 0 }} exit={{ opacity: 0, y: -4 }} transition={{ duration: 0.18 }}>
          {langs[i][1]}
        </motion.code>
      </AnimatePresence>
    </div>
  )
}

const hosts: [string, string, number][] = [
  ['api.weather.example', '#F0A050', 16], ['api.example.dev', '#F26D70', 15], ['api.github.com', '#A0A0A7', 10], ['en.wikipedia.org', '#6CA8FF', 5],
]
const hostOrder = [1, 2, 1, 3, 0, 2]

/** The phone's list stays live: a host gets a request and moves to the top. */
export function IPhoneVisual({ active }: VisualProps) {
  const tick = useTick(active, 800)
  const counts = hosts.map(([, , n]) => n)
  const seen = hosts.map((_, i) => -i)
  for (let t = 0; t < tick; t++) {
    const h = hostOrder[t % hostOrder.length]
    counts[h]++
    seen[h] = t + 1
  }
  const order = hosts.map((_, i) => i).sort((a, b) => seen[b] - seen[a])
  return (
    <div className="v-list">
      {order.slice(0, 3).map((i) => {
        const [h, c] = hosts[i]
        return (
          <motion.div layout key={h} className="ios-row" transition={spring}>
            <span className="letter big" style={{ color: c, background: `color-mix(in srgb, ${c} 16%, transparent)` }}>{h.split('.').at(-2)![0].toUpperCase()}</span>
            <span className="ios-host">{h}</span>
            <span className="ios-count"><Roll value={counts[i]} /></span>
          </motion.div>
        )
      })}
    </div>
  )
}

/** The seal sends out slow rings, and the certificate checks itself. */
export function DeviceVisual({ active }: VisualProps) {
  return (
    <div className={`v-device${active ? ' is-active' : ''}`}>
      <span className="v-seal"><i /><i /></span>
      <div className="trusted"><Check className="ok" /> Certificate trusted</div>
    </div>
  )
}
