import { AnimatePresence, motion } from 'motion/react'
import { macSeed, statusTone, useTraffic } from './traffic'
import { Arrows, Bookmark, Check, More, Pin, Search } from './icons'

const tabs = ['All', 'HTTP', 'HTTPS', 'WebSocket', 'GraphQL', 'gRPC', 'SSE', 'JSON', 'Form', 'Media']
const start = 164

/** How many of the first `total` flows match, since the stream cycles its pool. */
function tally(total: number, match: (i: number) => boolean) {
  let n = 0
  for (let i = 0; i < total; i++) if (match(i % macSeed.length)) n++
  return n
}

const apps = [
  { name: 'Google Chrome', dot: '#4C8BF5' },
  { name: 'Safari', dot: '#3AA8F0' },
  { name: 'curl', dot: 'var(--ink-faint)' },
  { name: 'Linear', dot: '#7C6CF2' },
  { name: 'Xcode', dot: '#2D8CF0' },
]
const domains = ['api.example.dev', 'api.github.com', 'news.ycombinator.com', 'en.wikipedia.org', 'fonts.gstatic.com', 'api.open-meteo.com', 'collector.github.com']

const json: [string, string, string][] = [
  ['id', '44838949', 'num'],
  ['name', '"swift"', 'str'],
  ['full_name', '"swiftlang/swift"', 'str'],
  ['private', 'false', 'num'],
  ['fork', 'false', 'num'],
  ['default_branch', '"main"', 'str'],
  ['language', '"C++"', 'str'],
  ['html_url', '"https://github.com/swiftlang/swift"', 'str'],
]

export function MacWindow({ live }: { live: boolean }) {
  const { flows, total } = useTraffic(macSeed, { every: 1400, keep: 11, start, live })

  return (
    <div className="mac" aria-hidden>
      <aside className="mac-side">
        <div className="lights"><i /><i /><i /></div>
        <nav className="side-group" data-src="keep">
          <div className="side-row is-on"><Arrows /><span>All Traffic</span><b>{total}</b></div>
          <div className="side-row"><Pin /><span>Marked</span></div>
          <div className="side-row"><Bookmark /><span>Saved</span></div>
        </nav>
        <div data-src="apps">
        <div className="side-head">Apps</div>
        {apps.map((a) => (
          <div className="side-row" key={a.name}>
            <span className="app-dot" style={{ background: a.dot }} />
            <span>{a.name}</span>
            <b>{tally(total, (i) => macSeed[i].client === a.name)}</b>
          </div>
        ))}
        </div>
        <div className="side-head">Domains</div>
        {domains.map((d) => (
          <div className="side-row" key={d}>
            <span className="letter">{d.replace(/^api\.|^en\./, '')[0].toUpperCase()}</span>
            <span>{d}</span>
            <b>{tally(total, (i) => macSeed[i].host === d)}</b>
          </div>
        ))}
        <div className="capture-card" data-src="device">
          <div><span className="live-dot" /> Capturing</div>
          <code>192.168.1.24:9090</code>
          <div className="trusted"><Check className="ok" /> Certificate trusted</div>
        </div>
      </aside>

      <section className="mac-main">
        <header className="mac-top">
          <strong>All Traffic</strong>
          <span className="faint">{total}</span>
          <div className="mac-search" data-src="ai"><Search /> Search URL, method, status</div>
          <More className="faint" />
        </header>
        <div className="mac-tabs" data-src="protocols">
          {tabs.map((t, i) => <span key={t} className={i === 0 ? 'is-on' : ''}>{t}</span>)}
        </div>
        <div className="table">
          <div className="tr th">
            <span /><span>Method</span><span>URL</span><span>Client</span><span>Status</span><span>Duration</span><span>Size</span><span>Proto</span>
          </div>
          <div className="tbody">
            <AnimatePresence initial={false}>
              {flows.map((f) => (
                <motion.div
                  key={f.id}
                  className="tr"
                  initial={{ height: 0, opacity: 0 }}
                  animate={{ height: 32, opacity: 1 }}
                  exit={{ opacity: 0, transition: { duration: 0 } }}
                  transition={{ type: 'spring', bounce: 0, duration: 0.5 }}
                >
                  <span className={`tone-${statusTone(f.status)}`}><Check /></span>
                  <span className={`method m-${f.method}`}>{f.method}</span>
                  <span className="url"><span className="host">{f.host}</span>{f.path}</span>
                  <span className="muted">{f.client}</span>
                  <span className={`mono tone-${statusTone(f.status)}`}>{f.status}</span>
                  <span className="mono muted">{f.ms} ms</span>
                  <span className="mono muted">{f.size}</span>
                  <span className="mono faint">{f.proto}</span>
                </motion.div>
              ))}
            </AnimatePresence>
          </div>
        </div>
        <div className="detail-bar" data-src="change">
          <span className="method m-GET">GET</span>
          <span className="mono tone-success">200</span>
          <span className="url muted">https://api.github.com/repos/swiftlang/swift</span>
          <span className="faint mono small">31 ms · 6.6 KB · H2</span>
          <span className="pill-btn">Resend</span>
          <span className="pill-btn">cURL</span>
        </div>
        <div className="panes">
          <div className="pane">
            <div className="pane-tabs"><b>Request</b><span className="is-on">Header</span><span>Query</span><span>Body</span></div>
            {[['host', 'api.github.com'], ['user-agent', 'curl/8.7.1'], ['accept', 'application/vnd.github+json']].map(([k, v]) => (
              <div className="kv" key={k}><span className="mono muted">{k}</span><span className="mono">{v}</span></div>
            ))}
          </div>
          <div className="pane" data-src="payload">
            <div className="pane-tabs"><b>Response</b><span>Header</span><span className="is-on">Body</span><span>Tree</span></div>
            <pre className="json">
              {'{\n'}
              {json.map(([k, v, t], i) => (
                <span key={k}>
                  {'  '}<span className="j-key">"{k}"</span>: <span className={`j-${t}`}>{v}</span>{i < json.length - 1 ? ',' : ''}{'\n'}
                </span>
              ))}
              {'}'}
            </pre>
          </div>
        </div>
      </section>
    </div>
  )
}
