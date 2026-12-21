import { useEffect, useRef, type ReactNode } from 'react'
import { motion, useMotionValue, useReducedMotion, useScroll, type MotionValue } from 'motion/react'
import { Check } from './icons'

interface Feature { src: string; area: string; title: string; body: string; visual: ReactNode }

const Chip = ({ dot, children, faint }: { dot?: ReactNode; children: ReactNode; faint?: boolean }) => (
  <span className={`chip${faint ? ' chip-faint' : ''}`}>
    {dot && <span className="chip-icon">{dot}</span>}
    {children}
  </span>
)

const features: Feature[] = [
  {
    src: 'apps',
    area: 'a-apps',
    title: 'Every app, every request',
    body: 'Each request carries the app that made it, grouped by app and by domain.',
    visual: (
      <div className="v-chips">
        {[['Google Chrome', '#4C8BF5', 70], ['Safari', '#3AA8F0', 28], ['curl', '#A0A0A7', 42], ['Linear', '#7C6CF2', 14], ['Xcode', '#2D8CF0', 14]].map(([n, c, k]) => (
          <Chip key={n} dot={<span className="app-dot" style={{ background: c as string }} />}>{n} <b>{k}</b></Chip>
        ))}
      </div>
    ),
  },
  {
    src: 'payload',
    area: 'a-payload',
    title: 'Read any payload',
    body: 'JSON and XML as text or a tree. Images, video and fonts preview in place.',
    visual: (
      <pre className="v-json">
        <span className="faint">▾ </span>{'{\n'}
        {'  '}<span className="j-key">"id"</span>: <span className="j-num">44838949</span>,{'\n'}
        {'  '}<span className="j-key">"name"</span>: <span className="j-str">"swift"</span>,{'\n'}
        {'  '}<span className="faint">▸ </span><span className="j-key">"owner"</span>: <span className="faint">{'{ 18 }'}</span>,{'\n'}
        {'  '}<span className="j-key">"private"</span>: <span className="j-num">false</span>,{'\n'}
        {'  '}<span className="faint">▾ </span><span className="j-key">"topics"</span>: [{'\n'}
        {'    '}<span className="j-str">"compiler"</span>,{'\n'}
        {'    '}<span className="j-str">"swift"</span>{'\n'}
        {'  '}],{'\n'}
        {'  '}<span className="j-key">"default_branch"</span>: <span className="j-str">"main"</span>,{'\n'}
        {'  '}<span className="j-key">"language"</span>: <span className="j-str">"C++"</span>,{'\n'}
        {'  '}<span className="faint">▸ </span><span className="j-key">"license"</span>: <span className="faint">{'{ 5 }'}</span>{'\n'}
        {'}'}
      </pre>
    ),
  },
  {
    src: 'protocols',
    area: 'a-protocols',
    title: 'GraphQL, gRPC, streams',
    body: 'GraphQL by operation, gRPC without a .proto, WebSocket and SSE live.',
    visual: (
      <div className="v-stream">
        <div className="v-op"><span className="tag">query</span> RepoIssues</div>
        <div className="v-msg"><span className="up">↑</span><code>{'{"op":"subscribe"}'}</code></div>
        <div className="v-msg"><span className="down">↓</span><code>{'{"last":182.4}'}</code></div>
        <div className="v-msg"><span className="down">↓</span><code>{'{"last":182.6}'}</code></div>
        <div className="v-op"><span className="tag grpc">gRPC</span> Orders/List</div>
      </div>
    ),
  },
  {
    src: 'change',
    area: 'a-change',
    title: 'Change traffic',
    body: 'Pause at a breakpoint, edit and resend, or answer with a local file.',
    visual: (
      <div className="v-break">
        <div className="v-break-head"><span className="pause" /> Paused at breakpoint</div>
        <div className="mono small"><span className="method m-POST">POST</span> /v2/login</div>
        <div className="v-break-actions"><span className="pill-btn">Edit</span><span className="pill-btn">Abort</span><span className="pill-btn primary">Continue</span></div>
      </div>
    ),
  },
  {
    src: 'ai',
    area: 'a-ai',
    title: 'Ask your AI assistant',
    body: 'Claude, Codex or any MCP client can read your traffic, and resend if you allow.',
    visual: (
      <div className="v-ai">
        <div className="v-ask">Why does sign-out fail?</div>
        <div className="v-tool mono small"><span className="faint">weaver ·</span> list_requests <span className="faint">status: 5xx</span></div>
        <div className="v-hit mono small"><span className="method m-DELETE">DELETE</span> <span className="tone-danger">500</span> /v2/sessions/current</div>
        <div className="v-answer">It returns 500 once the token has expired.</div>
      </div>
    ),
  },
  {
    src: 'keep',
    area: 'a-keep',
    title: 'Keep your work',
    body: 'Folders, pins and notes, whole sessions, and any request copied as code.',
    visual: (
      <div className="v-chips">
        <Chip dot={<span className="folder" />}>Checkout bug <b>4</b></Chip>
        <Chip dot={<span className="folder" />}>Login flow <b>7</b></Chip>
        <Chip dot="⌘">Copy as cURL</Chip>
        <Chip faint>fetch</Chip>
        <Chip faint>Python</Chip>
        <Chip faint>Swift</Chip>
      </div>
    ),
  },
  {
    src: 'iphone',
    area: 'a-iphone',
    title: 'On iPhone, on its own',
    body: "Capture the phone's own traffic, with no Mac and no cable.",
    visual: (
      <div className="v-list">
        {[['api.weather.example', '#F0A050', 16], ['api.example.dev', '#F26D70', 15], ['api.github.com', '#A0A0A7', 10]].map(([h, c, n]) => (
          <div className="ios-row" key={h}>
            <span className="letter big" style={{ color: c as string, background: `color-mix(in srgb, ${c} 16%, transparent)` }}>{(h as string).split('.').at(-2)![0].toUpperCase()}</span>
            <span className="ios-host">{h}</span>
            <span className="ios-count">{n}</span>
          </div>
        ))}
      </div>
    ),
  },
  {
    src: 'device',
    area: 'a-device',
    title: 'Stays on your device',
    body: 'No account, no server, no analytics. The key never leaves your device.',
    visual: (
      <div className="v-device">
        <span className="v-seal" />
        <div className="trusted"><Check className="ok" /> Certificate trusted</div>
      </div>
    ),
  },
]

const ease = (t: number) => (t < 0.5 ? 4 * t * t * t : 1 - (-2 * t + 2) ** 3 / 2)
const clamp = (t: number) => Math.min(1, Math.max(0, t))

/**
 * One feature's component. At the start of its flight it sits over the part of
 * the app it comes from, as a lifted piece of UI; scroll carries it into its
 * cell, where it sheds its surface and sits on the page.
 */
function Flyer({ feature, index, progress }: { feature: Feature; index: number; progress: MotionValue<number> }) {
  const slot = useRef<HTMLDivElement>(null)
  const x = useMotionValue(0)
  const y = useMotionValue(0)
  const scale = useMotionValue(1)
  const opacity = useMotionValue(0)
  const shadow = useMotionValue('none')
  const background = useMotionValue('transparent')

  useEffect(() => {
    const source = document.querySelector<HTMLElement>(`[data-src="${feature.src}"]`)
    const start = index * 0.07

    const place = (p: number) => {
      const el = slot.current
      if (!el || !source) return
      const local = clamp((p - start) / 0.45)
      const e = ease(local)
      const from = source.getBoundingClientRect()
      const to = el.getBoundingClientRect()
      // Fit inside the source, centred on it, but never far from its own size.
      const s = Math.min(1.15, Math.max(0.6, Math.min(from.width / to.width, from.height / to.height)))
      const dx = from.left + from.width / 2 - (to.left + (to.width * s) / 2)
      const dy = from.top + from.height / 2 - (to.top + (to.height * s) / 2)
      x.set(dx * (1 - e))
      y.set(dy * (1 - e))
      scale.set(s + (1 - s) * e)
      opacity.set(clamp(local * 8))
      const lift = Math.sin(Math.PI * e)
      const surface = 1 - clamp((e - 0.7) / 0.3)
      shadow.set(`0 ${30 * lift}px ${60 * lift}px -20px rgb(0 0 0 / ${0.45 * lift}), 0 0 0 1px color-mix(in srgb, var(--hairline) ${surface * 100}%, transparent)`)
      background.set(`color-mix(in srgb, var(--canvas) ${surface * 100}%, transparent)`)
      source.style.opacity = String(1 - 0.8 * clamp(local * 4))
    }

    place(progress.get())
    const off = progress.on('change', place)
    const onResize = () => place(progress.get())
    window.addEventListener('resize', onResize)
    return () => {
      off()
      window.removeEventListener('resize', onResize)
      source?.style.removeProperty('opacity')
    }
  }, [feature.src, index, progress, x, y, scale, opacity, shadow, background])

  return (
    <div ref={slot} className="slot">
      <motion.div className="flyer" style={{ x, y, scale, opacity, boxShadow: shadow, background }}>
        {feature.visual}
      </motion.div>
    </div>
  )
}

export function Features() {
  const section = useRef<HTMLElement>(null)
  const reduce = useReducedMotion()
  const { scrollYProgress } = useScroll({ target: section, offset: ['start end', 'start start'] })
  const fly = !reduce && typeof window !== 'undefined' && window.matchMedia('(min-width: 821px)').matches

  return (
    <section className="features" ref={section}>
      <header className="features-head">
        <h2>Everything a request has to say.</h2>
        <p>Weaver reads HTTP and HTTPS from the apps on your Mac and iPhone, decodes it, and lets you change it on the way through.</p>
      </header>
      <div className="feature-grid">
        {features.map((f, i) => (
          <article className={`cell ${f.area}`} key={f.src}>
            <h3>{f.title}</h3>
            <p>{f.body}</p>
            {fly ? (
              <Flyer feature={f} index={i} progress={scrollYProgress} />
            ) : (
              <motion.div
                className="slot"
                initial={{ opacity: 0, y: reduce ? 0 : 30 }}
                whileInView={{ opacity: 1, y: 0 }}
                viewport={{ once: true }}
                transition={{ type: 'spring', bounce: 0, duration: 0.8 }}
              >
                <div className="flyer">{f.visual}</div>
              </motion.div>
            )}
          </article>
        ))}
      </div>
    </section>
  )
}
