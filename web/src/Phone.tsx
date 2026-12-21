import { motion } from 'motion/react'
import { phoneSeed, statusTone, useTraffic, type Flow } from './traffic'
import { Grid, Search, Compose, More } from './icons'

const start = 58
const chips = ['All', 'JSON', 'Media', 'Errors', 'WebSocket']
const tint: Record<string, string> = {
  'api.weather.example': '#F0A050',
  'events.example.io': '#B59CFF',
  'images.example.net': '#4CC38A',
  'api.github.com': '#A0A0A7',
  'en.wikipedia.org': '#6CA8FF',
  'api.example.dev': '#F26D70',
}

interface Group { host: string; count: number; last: Flow }

/** One row per host, most recently seen first, as the iPhone app lists them. */
function groups(flows: Flow[], total: number): Group[] {
  const seen = new Map<string, Group>()
  for (const f of flows) if (!seen.has(f.host)) seen.set(f.host, { host: f.host, count: 0, last: f })
  for (let i = 0; i < total; i++) {
    const g = seen.get(phoneSeed[i % phoneSeed.length].host)
    if (g) g.count++
  }
  return [...seen.values()]
}

export function Phone({ live }: { live: boolean }) {
  const { flows, total } = useTraffic(phoneSeed, { every: 1900, keep: 12, start, live })

  return (
    <div className="phone" aria-hidden>
      <div className="phone-screen">
        <div className="status-bar"><span>9:41</span><span className="island" /><span className="sb-right">●●● ▮</span></div>
        <div className="ios-top">
          <span className="round"><Compose /></span>
          <span className="round"><More /></span>
        </div>
        <h4 className="ios-title">Traffic</h4>
        <p className="ios-sub"><span className="live-dot" /> Capturing · {total} requests</p>
        <div className="chips">
          {chips.map((c, i) => <span key={c} className={i === 0 ? 'is-on' : ''}>{c}</span>)}
        </div>
        <div className="ios-list" data-src="iphone">
          {groups(flows, total).map((g) => (
            <motion.div
              key={g.host}
              layout
              className="ios-row"
              transition={{ type: 'spring', bounce: 0, duration: 0.5 }}
            >
              <span className="letter big" style={{ color: tint[g.host], background: `color-mix(in srgb, ${tint[g.host]} 16%, transparent)` }}>
                {g.host.replace(/^(api|en|events|images)\./, '')[0].toUpperCase()}
              </span>
              <span className="ios-row-text">
                <span className="ios-host">{g.host}</span>
                <motion.span key={g.last.id} className="ios-meta" initial={{ opacity: 0 }} animate={{ opacity: 1 }}>
                  <span className={`method m-${g.last.method}`}>{g.last.method}</span>
                  <span className={`tone-${statusTone(g.last.status)}`}>{g.last.status}</span>
                  <span>{g.last.ms} ms</span>
                </motion.span>
              </span>
              <span className="ios-count">{g.count}</span>
            </motion.div>
          ))}
        </div>
        <div className="dock">
          <span className="round dock-round"><Grid /></span>
          <span className="dock-pill"><span className="live-dot" /> Capturing <span className="stop" /></span>
          <span className="round dock-round"><Search /></span>
        </div>
      </div>
    </div>
  )
}
