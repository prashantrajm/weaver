import { useEffect, useRef, type ReactNode } from 'react'
import { motion, useMotionValue, useReducedMotion, useScroll, type MotionValue } from 'motion/react'
import { Check } from './icons'

interface Feature { src: string; title: string; body: string; visual: ReactNode }

const features: Feature[] = [
  {
    src: 'apps',
    title: 'Every app, every request',
    body: 'Each request carries the app that made it, grouped by app and by domain.',
    visual: (
      <div className="v-list">
        {[['Google Chrome', '#4C8BF5', 70], ['Safari', '#3AA8F0', 28], ['Linear', '#7C6CF2', 14], ['Xcode', '#2D8CF0', 14], ['curl', 'var(--ink-faint)', 42]].map(([n, c, k]) => (
          <div className="side-row" key={n}><span className="app-dot" style={{ background: c as string }} /><span>{n}</span><b>{k}</b></div>
        ))}
      </div>
    ),
  },
  {
    src: 'payload',
    title: 'Read any payload',
    body: 'JSON and XML as text or a tree. Images, video, fonts and pages preview in place.',
    visual: (
      <pre className="v-json">
        <span className="faint">▾ </span>{'{\n'}
        {'  '}<span className="j-key">"name"</span>: <span className="j-str">"swift"</span>,{'\n'}
        {'  '}<span className="faint">▸ </span><span className="j-key">"owner"</span>: <span className="faint">{'{ 18 }'}</span>,{'\n'}
        {'  '}<span className="j-key">"private"</span>: <span className="j-num">false</span>,{'\n'}
        {'  '}<span className="faint">▾ </span><span className="j-key">"topics"</span>: [{'\n'}
        {'    '}<span className="j-str">"compiler"</span>, <span className="j-str">"swift"</span>{'\n'}
        {'  '}]{'\n'}
        {'}'}
      </pre>
    ),
  },
  {
    src: 'protocols',
    title: 'GraphQL, gRPC and live streams',
    body: 'Operations by name, gRPC without a .proto, and WebSocket and SSE messages as they arrive.',
    visual: (
      <div className="v-stream">
        <div className="v-op"><span className="tag">query</span> RepoIssues <span className="faint mono">· 88 ms</span></div>
        <div className="v-msg"><span className="up">↑</span><code>{'{"op":"subscribe","ch":"prices"}'}</code></div>
        <div className="v-msg"><span className="down">↓</span><code>{'{"ch":"prices","last":182.4}'}</code></div>
        <div className="v-msg"><span className="down">↓</span><code>{'{"ch":"prices","last":182.6}'}</code></div>
        <div className="v-op"><span className="tag grpc">gRPC</span> orders.v1.Orders/List</div>
      </div>
    ),
  },
  {
    src: 'change',
    title: 'Change traffic',
    body: 'Pause at a breakpoint, edit and resend, or answer a URL with a local file.',
    visual: (
      <div className="v-break">
        <div className="v-break-head"><span className="pause" /> Paused at breakpoint</div>
        <div className="mono small"><span className="method m-POST">POST</span> /v2/login</div>
        <div className="v-break-body mono small"><span className="j-key">"remember"</span>: <span className="j-num">true</span></div>
        <div className="v-break-actions"><span className="pill-btn">Edit</span><span className="pill-btn">Abort</span><span className="pill-btn primary">Continue</span></div>
      </div>
    ),
  },
  {
    src: 'keep',
    title: 'Keep your work',
    body: 'Save requests into folders, pin and annotate them, and copy any one as code.',
    visual: (
      <div className="v-keep">
        <div className="side-row"><span className="folder" /> <span>Checkout bug</span><b>4</b></div>
        <div className="side-row"><span className="folder" /> <span>Login flow</span><b>7</b></div>
        <div className="v-copy">
          {['cURL', 'fetch', 'Python', 'Swift', 'Go'].map((c, i) => <span key={c} className={i === 0 ? 'is-on' : ''}>{c}</span>)}
        </div>
        <code className="v-curl">curl -X POST https://api.example.dev/v2/login \<br />  -H 'content-type: application/json'</code>
      </div>
    ),
  },
  {
    src: 'ai',
    title: 'Ask your AI assistant',
    body: 'Any MCP client can search what you captured, read requests and resend them if you allow it.',
    visual: (
      <div className="v-ai">
        <div className="v-ask">Why does sign-out fail?</div>
        <div className="v-tool mono small"><span className="faint">weaver ·</span> list_requests <span className="faint">status: 5xx</span></div>
        <div className="v-hit mono small"><span className="method m-DELETE">DELETE</span> <span className="tone-danger">500</span> /v2/sessions/current</div>
        <div className="v-answer">The session endpoint returns 500 when the token has already expired.</div>
      </div>
    ),
  },
  {
    src: 'iphone',
    title: 'On iPhone, on its own',
    body: "Capture the phone's own traffic right on the phone, with no Mac and no cable.",
    visual: (
      <div className="v-list">
        {[['api.weather.example', '#F0A050', 16], ['api.example.dev', '#F26D70', 15], ['api.github.com', '#A0A0A7', 10], ['en.wikipedia.org', '#6CA8FF', 5]].map(([h, c, n]) => (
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
    title: 'Stays on your device',
    body: 'No account, no server, no analytics. The certificate is made here and its key never leaves.',
    visual: (
      <div className="v-device">
        <div className="v-cert">
          <span className="v-seal" />
          <div><b>Weaver CA</b><span className="faint small">Made on this Mac</span></div>
        </div>
        <div className="trusted"><Check className="ok" /> Certificate trusted</div>
        <div className="v-nos"><span>No account</span><span>No server</span><span>No analytics</span></div>
      </div>
    ),
  },
]

const ease = (t: number) => (t < 0.5 ? 4 * t * t * t : 1 - (-2 * t + 2) ** 3 / 2)
const clamp = (t: number) => Math.min(1, Math.max(0, t))

/**
 * One feature's component. At the start of its flight it sits over the part of
 * the app it comes from; scroll carries it into its own cell, and the part it
 * left behind dims.
 */
function Flyer({ feature, index, progress }: { feature: Feature; index: number; progress: MotionValue<number> }) {
  const slot = useRef<HTMLDivElement>(null)
  const x = useMotionValue(0)
  const y = useMotionValue(0)
  const scale = useMotionValue(1)
  const opacity = useMotionValue(0)
  const shadow = useMotionValue('none')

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
      const cur = s + (1 - s) * e
      const dx = from.left + from.width / 2 - (to.left + (to.width * s) / 2)
      const dy = from.top + from.height / 2 - (to.top + (to.height * s) / 2)
      x.set(dx * (1 - e))
      y.set(dy * (1 - e))
      scale.set(cur)
      opacity.set(clamp(local * 8))
      const lift = Math.sin(Math.PI * e)
      shadow.set(`0 ${30 * lift}px ${60 * lift}px -20px rgb(0 0 0 / ${0.45 * lift}), 0 0 0 1px var(--hairline)`)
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
  }, [feature.src, index, progress, x, y, scale, opacity, shadow])

  return (
    <div ref={slot} className="slot">
      <motion.div className="flyer" style={{ x, y, scale, opacity, boxShadow: shadow }}>
        {feature.visual}
      </motion.div>
    </div>
  )
}

export function Features() {
  const ref = useRef<HTMLElement>(null)
  const reduce = useReducedMotion()
  const { scrollYProgress } = useScroll({ target: ref, offset: ['start end', 'start 0.12'] })
  const fly = !reduce && typeof window !== 'undefined' && window.matchMedia('(min-width: 821px)').matches

  return (
    <section className="features" ref={ref}>
      <div className="feature-grid">
        {features.map((f, i) => (
          <article className="cell" key={f.src}>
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
                <div className="flyer static">{f.visual}</div>
              </motion.div>
            )}
            <h3>{f.title}</h3>
            <p>{f.body}</p>
          </article>
        ))}
      </div>
    </section>
  )
}
