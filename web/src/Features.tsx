import { useEffect, useRef, useState, type ComponentType, type PointerEvent, type ReactNode } from 'react'
import { motion, useInView, useMotionValue, useReducedMotion, useScroll, type MotionValue } from 'motion/react'
import {
  AIVisual, AppsVisual, ChangeVisual, DeviceVisual, IPhoneVisual, KeepVisual, PayloadVisual, ProtocolsVisual, type VisualProps,
} from './FeatureVisuals'

interface Feature { src: string; area: string; title: string; body: string; Visual: ComponentType<VisualProps> }

const features: Feature[] = [
  { src: 'apps', area: 'a-apps', title: 'Capture by app and domain', body: 'See which app sent each request. Filter by method, status or type, and search headers and bodies.', Visual: AppsVisual },
  { src: 'payload', area: 'a-payload', title: 'Inspect every detail', body: 'JSON and XML as text or a tree, with JWTs, cookies and forms parsed.', Visual: PayloadVisual },
  { src: 'protocols', area: 'a-protocols', title: 'GraphQL, gRPC and SSE', body: 'Operations by name, gRPC without a .proto, and WebSocket messages live.', Visual: ProtocolsVisual },
  { src: 'change', area: 'a-change', title: 'Breakpoints and Map Local', body: 'Pause and edit requests or responses, or mock one with a local file.', Visual: ChangeVisual },
  { src: 'ai', area: 'a-ai', title: 'MCP for AI assistants', body: 'Claude, Codex or Cursor can search your traffic, and resend if you allow.', Visual: AIVisual },
  { src: 'keep', area: 'a-keep', title: 'Save sessions, copy as code', body: 'Keep a capture with your notes, and copy any request as cURL, fetch, Python, Swift or Go.', Visual: KeepVisual },
  { src: 'iphone', area: 'a-iphone', title: 'Debug on iPhone', body: 'Capture on the phone through a local VPN, no Mac needed. Build it with Xcode.', Visual: IPhoneVisual },
  { src: 'device', area: 'a-device', title: 'Local and private', body: 'No account, server or analytics. The CA key never leaves your device.', Visual: DeviceVisual },
]

const ease = (t: number) => (t < 0.5 ? 4 * t * t * t : 1 - (-2 * t + 2) ** 3 / 2)
const clamp = (t: number) => Math.min(1, Math.max(0, t))

/**
 * One feature's component. At the start of its flight it sits over the part of
 * the app it comes from, as a lifted piece of UI; scroll carries it into its
 * cell, where it sheds its surface and sits on the page.
 */
function Flyer({ src, index, progress, children }: { src: string; index: number; progress: MotionValue<number>; children: ReactNode }) {
  const slot = useRef<HTMLDivElement>(null)
  const x = useMotionValue(0)
  const y = useMotionValue(0)
  const scale = useMotionValue(1)
  const opacity = useMotionValue(0)
  const shadow = useMotionValue('none')
  const background = useMotionValue('transparent')

  useEffect(() => {
    const source = document.querySelector<HTMLElement>(`[data-src="${src}"]`)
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
  }, [src, index, progress, x, y, scale, opacity, shadow, background])

  return (
    <div ref={slot} className="slot">
      <motion.div className="flyer" style={{ x, y, scale, opacity, boxShadow: shadow, background }}>
        {children}
      </motion.div>
    </div>
  )
}

/** The cell's outline as traffic: dashes that march, and two packets going opposite ways round. */
const Net = () => (
  <svg className="net" aria-hidden>
    <rect className="net-line" x="0.5" y="0.5" width="100%" height="100%" pathLength={100} />
    <rect className="net-packet out" x="0.5" y="0.5" width="100%" height="100%" pathLength={100} />
    <rect className="net-packet back" x="0.5" y="0.5" width="100%" height="100%" pathLength={100} />
  </svg>
)

const canHover = typeof window !== 'undefined' && window.matchMedia('(hover: hover)').matches

function Cell({ feature, index, fly, progress }: { feature: Feature; index: number; fly: boolean; progress: MotionValue<number> }) {
  const ref = useRef<HTMLElement>(null)
  const reduce = useReducedMotion()
  const [hovered, setHovered] = useState(false)
  // Without hover, a cell comes alive while it's mostly on screen.
  const inView = useInView(ref, { amount: 0.6 })
  const active = !reduce && (canHover ? hovered : inView)
  const { Visual } = feature

  const glow = (e: PointerEvent<HTMLElement>) => {
    const r = e.currentTarget.getBoundingClientRect()
    e.currentTarget.style.setProperty('--mx', `${e.clientX - r.left}px`)
    e.currentTarget.style.setProperty('--my', `${e.clientY - r.top}px`)
  }

  return (
    <article
      ref={ref}
      className={`cell ${feature.area}${active ? ' is-active' : ''}`}
      onPointerEnter={() => setHovered(true)}
      onPointerLeave={() => setHovered(false)}
      onPointerMove={canHover ? glow : undefined}
    >
      <Net />
      <h3>{feature.title}</h3>
      <p>{feature.body}</p>
      {fly ? (
        <Flyer src={feature.src} index={index} progress={progress}><Visual active={active} /></Flyer>
      ) : (
        <motion.div
          className="slot"
          initial={{ opacity: 0, y: reduce ? 0 : 30 }}
          whileInView={{ opacity: 1, y: 0 }}
          viewport={{ once: true }}
          transition={{ type: 'spring', bounce: 0, duration: 0.8 }}
        >
          <div className="flyer"><Visual active={active} /></div>
        </motion.div>
      )}
    </article>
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
        <h2>Debugging tools, no paywall.</h2>
        <p>Breakpoints, Map Local, gRPC and MCP are all in the free download, with no account to create.</p>
      </header>
      <div className="feature-grid">
        {features.map((f, i) => (
          <Cell key={f.src} feature={f} index={i} fly={fly} progress={scrollYProgress} />
        ))}
      </div>
    </section>
  )
}
