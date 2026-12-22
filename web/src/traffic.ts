import { useEffect, useRef, useState } from 'react'

export type Method = 'GET' | 'POST' | 'PUT' | 'DELETE'

export interface Flow {
  id: number
  method: Method
  host: string
  path: string
  client: string
  status: number
  ms: number
  size: string
  proto: string
}

type Seed = Omit<Flow, 'id'>

const mac: Seed[] = [
  { method: 'GET', host: 'api.github.com', path: '/repos/swiftlang/swift', client: 'curl', status: 200, ms: 31, size: '6.6 KB', proto: 'H2' },
  { method: 'GET', host: 'news.ycombinator.com', path: '/news.css', client: 'Google Chrome', status: 200, ms: 216, size: '1.8 KB', proto: 'H2' },
  { method: 'POST', host: 'api.linear.app', path: '/graphql', client: 'Linear', status: 200, ms: 88, size: '12.4 KB', proto: 'H2' },
  { method: 'GET', host: 'en.wikipedia.org', path: '/wiki/Spider_web', client: 'Safari', status: 200, ms: 142, size: '84.1 KB', proto: 'H2' },
  { method: 'GET', host: 'fonts.gstatic.com', path: '/s/inter/v13/UcC73Fw.woff2', client: 'Google Chrome', status: 304, ms: 12, size: '0 B', proto: 'H2' },
  { method: 'GET', host: 'api.example.dev', path: '/v2/orders?limit=20', client: 'curl', status: 200, ms: 64, size: '4.8 KB', proto: 'H1' },
  { method: 'GET', host: 'api.open-meteo.com', path: '/v1/forecast?latitude=52.5', client: 'Safari', status: 200, ms: 203, size: '3.2 KB', proto: 'H2' },
  { method: 'POST', host: 'collector.github.com', path: '/github/collect', client: 'Google Chrome', status: 202, ms: 47, size: '24 B', proto: 'H2' },
  { method: 'GET', host: 'api.example.dev', path: '/v2/orders?limit=20', client: 'Xcode', status: 401, ms: 38, size: '96 B', proto: 'H1' },
  { method: 'GET', host: 'avatars.githubusercontent.com', path: '/u/42816656?v=4', client: 'Google Chrome', status: 200, ms: 118, size: '15.3 KB', proto: 'H2' },
  { method: 'DELETE', host: 'api.example.dev', path: '/v2/sessions/current', client: 'Xcode', status: 500, ms: 412, size: '212 B', proto: 'H1' },
  { method: 'GET', host: 'news.ycombinator.com', path: '/item?id=42137321', client: 'Google Chrome', status: 200, ms: 176, size: '41.0 KB', proto: 'H2' },
]

const phone: Seed[] = [
  { method: 'GET', host: 'api.weather.example', path: '/v3/now', client: 'Weather', status: 200, ms: 140, size: '2.1 KB', proto: 'H2' },
  { method: 'POST', host: 'events.example.io', path: '/batch', client: 'Mail', status: 200, ms: 61, size: '18 B', proto: 'H2' },
  { method: 'GET', host: 'images.example.net', path: '/p/9f2c.jpg', client: 'Photos', status: 200, ms: 220, size: '182 KB', proto: 'H2' },
  { method: 'GET', host: 'api.github.com', path: '/notifications', client: 'GitHub', status: 200, ms: 95, size: '7.4 KB', proto: 'H2' },
  { method: 'GET', host: 'en.wikipedia.org', path: '/api/rest_v1/page/summary/Weaver', client: 'Safari', status: 200, ms: 132, size: '1.9 KB', proto: 'H2' },
  { method: 'POST', host: 'api.example.dev', path: '/v2/login', client: 'Your app', status: 201, ms: 77, size: '640 B', proto: 'H2' },
]

export const macSeed = mac
/** Weighted, so the iPhone's hosts don't all end up with the same count. */
export const phoneSeed = [0, 5, 1, 0, 3, 5, 2, 0, 4, 5, 1, 3].map((i) => phone[i])

function build(pool: Seed[], from: number, count: number): Flow[] {
  return Array.from({ length: count }, (_, i) => {
    const n = from + i
    const s = pool[n % pool.length]
    return { ...s, id: n, ms: Math.max(8, Math.round(s.ms * (0.8 + ((n * 37) % 40) / 100))) }
  }).reverse()
}

/**
 * A capture that keeps going: a new flow lands at the top every `every` ms
 * while `live` is true. Newest first, capped at `keep`.
 */
export function useTraffic(pool: Seed[], { every, keep, start, live }: { every: number; keep: number; start: number; live: boolean }) {
  const next = useRef(start)
  const [flows, setFlows] = useState(() => build(pool, 0, start))
  const [total, setTotal] = useState(start)

  useEffect(() => {
    if (!live) return
    const timer = setInterval(() => {
      const n = next.current++
      setFlows((f) => [build(pool, n, 1)[0], ...f].slice(0, keep))
      setTotal((t) => t + 1)
    }, every)
    return () => clearInterval(timer)
  }, [pool, every, keep, live])

  return { flows, total }
}

export function statusTone(status: number) {
  if (status >= 500) return 'danger'
  if (status >= 400) return 'warning'
  if (status >= 300) return 'caution'
  return 'success'
}
