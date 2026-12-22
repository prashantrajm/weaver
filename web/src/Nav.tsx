import { useState } from 'react'
import { motion, useMotionValueEvent, useReducedMotion, useScroll } from 'motion/react'
import { platformOf, platforms } from './guide/pages'
import { ArrowRight } from './icons'
import { download, repo } from './links'

/**
 * A plain bar across the top of the page; once the page has scrolled a little,
 * it gathers into a floating pill in the middle, and opens out again at the top.
 * In the guide it stays a bar and switches between platforms instead.
 */
export function Nav({ path, inGuide }: { path: string; inGuide: boolean }) {
  const { scrollY } = useScroll()
  const reduce = useReducedMotion()
  const [scrolled, setScrolled] = useState(false)
  useMotionValueEvent(scrollY, 'change', (y) => {
    // A little hysteresis so it doesn't flicker at the threshold.
    if (!scrolled && y > 120) setScrolled(true)
    else if (scrolled && y < 60) setScrolled(false)
  })
  const floating = scrolled && !inGuide
  const platform = platformOf(path)
  const layout = reduce ? { duration: 0 } : { type: 'spring', bounce: 0, duration: 0.55 } as const

  return (
    // Fixed and measured on its own, so a jump in page scroll isn't animated as the nav moving.
    <motion.header layoutRoot layoutScroll className={`nav${inGuide ? ' is-guide' : ''}`}>
      <motion.div layout transition={layout} className={`nav-pill${floating ? ' is-floating' : ''}`} style={{ borderRadius: 999 }}>
        <motion.div layout="position" transition={layout} className="nav-home">
          <a className="brand" href={inGuide ? '/' : '#top'} aria-label="Weaver home">
            <img src="/icon.png" alt="" width={26} height={26} /><span>Weaver</span>
          </a>
          {inGuide && <a className="nav-crumb" href="/guide">Guide</a>}
        </motion.div>
        {inGuide && (
          <motion.nav
            className="nav-tabs"
            aria-label="Platform"
            initial={{ opacity: 0, y: reduce ? 0 : -8 }}
            animate={{ opacity: 1, y: 0 }}
            transition={layout}
          >
            {platforms.map((p) => (
              <a key={p.id} href={p.pages[0].path} aria-current={p === platform ? 'true' : undefined}>
                {p === platform && <motion.span layoutId="nav-tab" className="nav-tab-pill" style={{ borderRadius: 999 }} transition={layout} />}
                <span>{p.label}</span>
              </a>
            ))}
          </motion.nav>
        )}
        <motion.nav layout="position" transition={layout} className="nav-links" aria-label="Site">
          {!inGuide && <a className="nav-link" href="/guide">Guide</a>}
          <a className="nav-link" href={repo}>GitHub</a>
          <a className="nav-cta" href={download}>Download <ArrowRight /></a>
        </motion.nav>
      </motion.div>
    </motion.header>
  )
}
