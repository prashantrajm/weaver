import { useEffect, useRef, useState, type ReactNode } from 'react'
import { motion, useInView, useMotionValueEvent, useReducedMotion, useScroll } from 'motion/react'
import { MacWindow } from './MacWindow'
import { Phone } from './Phone'
import { Features } from './Features'
import { Apple, ArrowRight } from './icons'

const repo = 'https://github.com/prashantrajm/weaver'
const download = `${repo}/releases/latest`
const guide = `${repo}/blob/main/guide/README.md`

const rise = { type: 'spring', bounce: 0, duration: 1.1 } as const

/** Rises into place the first time it scrolls into view. */
function Rise({ children, delay = 0, className, as = 'div' }: { children: ReactNode; delay?: number; className?: string; as?: 'div' | 'p' | 'span' }) {
  const reduce = useReducedMotion()
  const Tag = motion[as]
  return (
    <Tag
      className={className}
      initial={reduce ? { opacity: 0 } : { opacity: 0, y: 60 }}
      whileInView={{ opacity: 1, y: 0 }}
      viewport={{ once: true, margin: '0px 0px -10% 0px' }}
      transition={reduce ? { duration: 0.3 } : { ...rise, delay }}
    >
      {children}
    </Tag>
  )
}

/** Lays out a fixed-size mock at its design width, then scales it to fit. */
function Fit({ width, height, children }: { width: number; height: number; children: ReactNode }) {
  const ref = useRef<HTMLDivElement>(null)
  const [scale, setScale] = useState(1)
  useEffect(() => {
    const el = ref.current
    if (!el) return
    const ro = new ResizeObserver(([e]) => setScale(Math.min(1, e.contentRect.width / width)))
    ro.observe(el)
    return () => ro.disconnect()
  }, [width])
  return (
    <div ref={ref} className="fit" style={{ height: height * scale }}>
      <div style={{ width, height, transform: `scale(${scale})`, transformOrigin: 'top left' }}>{children}</div>
    </div>
  )
}

function DownloadButton() {
  return (
    <a className="cta" href={download}>
      <Apple /> Download for Mac
    </a>
  )
}

/**
 * A plain bar across the top of the page; once the page has scrolled a little,
 * it gathers into a floating pill in the middle, and opens out again at the top.
 */
function Nav() {
  const { scrollY } = useScroll()
  const reduce = useReducedMotion()
  const [floating, setFloating] = useState(false)
  useMotionValueEvent(scrollY, 'change', (y) => {
    // A little hysteresis so it doesn't flicker at the threshold.
    if (!floating && y > 120) setFloating(true)
    else if (floating && y < 60) setFloating(false)
  })
  const layout = reduce ? { duration: 0 } : { type: 'spring', bounce: 0, duration: 0.55 } as const

  return (
    <nav className="nav">
      <motion.div layout transition={layout} className={`nav-pill${floating ? ' is-floating' : ''}`} style={{ borderRadius: 999 }}>
        <motion.a layout="position" transition={layout} className="brand" href="#top">
          <img src="/icon.png" alt="" width={26} height={26} /><span>Weaver</span>
        </motion.a>
        <motion.div layout="position" transition={layout} className="nav-links">
          <a className="nav-link" href={guide}>Guide</a>
          <a className="nav-link" href={repo}>GitHub</a>
          <a className="nav-cta" href={download}>Download <ArrowRight /></a>
        </motion.div>
      </motion.div>
    </nav>
  )
}

function Stage() {
  const ref = useRef<HTMLDivElement>(null)
  const reduce = useReducedMotion()
  const inView = useInView(ref, { margin: '200px' })
  const live = inView && !reduce

  return (
    <div className="stage" ref={ref}>
      <Rise className="stage-mac" delay={0.25}>
        <Fit width={1080} height={680}>
          <MacWindow live={live} />
        </Fit>
      </Rise>
      <Rise className="stage-phone" delay={0.45}>
        <motion.div
          drag={!reduce}
          dragSnapToOrigin
          dragElastic={0.18}
          dragTransition={{ bounceStiffness: 260, bounceDamping: 22 }}
          whileDrag={{ scale: 1.03 }}
          className="grab"
        >
          <Phone live={live} />
        </motion.div>
      </Rise>
    </div>
  )
}

export default function App() {
  return (
    <>
      <Nav />

      <main id="top">
        <header className="hero">
          <h1>
            <Rise as="span" className="line">See every request</Rise>
            <Rise as="span" className="line" delay={0.08}>your apps make.</Rise>
          </h1>
          <Rise as="p" className="lede" delay={0.16}>
            A native HTTPS debugging proxy for Mac and iPhone. It runs on your device, and nothing leaves it.
          </Rise>
          <Rise className="hero-actions" delay={0.22}>
            <DownloadButton />
            <span className="fine">Free and open source · macOS 14 or later</span>
          </Rise>
        </header>

        <Stage />

        <Features />

        <section className="closing">
          <Rise><img className="closing-icon" src="/icon.png" alt="Weaver app icon" width={80} height={80} /></Rise>
          <Rise as="p" className="closing-title" delay={0.06}>Watch the wire.</Rise>
          <Rise delay={0.12}>
            <a className="cta-light" href={download}>Download for Mac <ArrowRight /></a>
          </Rise>
          <Rise delay={0.18}>
            <footer className="footer">
              <p><a href={repo}>GitHub</a><i /><a href={guide}>Guide</a><i /><a href={`${repo}/blob/main/CHANGELOG.md`}>Changelog</a></p>
              <p><a href="https://buymeacoffee.com/rajmauryaf1">Buy me a coffee</a><i /><a href={`${repo}/blob/main/LICENSE`}>Apache 2.0</a></p>
            </footer>
          </Rise>
        </section>
      </main>
    </>
  )
}
