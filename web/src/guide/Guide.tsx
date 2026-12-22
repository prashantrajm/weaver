import { useEffect, useRef, useState, type MouseEvent } from 'react'
import { ArrowRight } from '../icons'
import { scrollToHash } from '../router'
import { groups, platformOf } from './pages'

type Page = typeof import('*.md')['default']

const modules = import.meta.glob<Page>('../../../guide/**/*.md', { eager: true, import: 'default' })
const pages = new Map(Object.values(modules).map((p) => [p.route, p]))

function Sidebar({ path }: { path: string }) {
  const platform = platformOf(path)
  const shown = platform ? groups.filter((g) => g === platform || g.id === 'all') : groups
  const link = (to: string, label: string) => (
    <a key={to} href={to} aria-current={to === path ? 'page' : undefined}>{label}</a>
  )
  return (
    <nav className="docs-links" aria-label="Guide">
      {link('/guide', 'Overview')}
      {shown.map((g) => (
        <div key={g.id} className="docs-group">
          <h2>{g.label}</h2>
          {g.pages.map((p) => link(p.path, p.label))}
        </div>
      ))}
    </nav>
  )
}

function Contents({ page }: { page: Page }) {
  const [active, setActive] = useState('')

  useEffect(() => {
    const update = () => {
      const atEnd = window.innerHeight + window.scrollY >= document.documentElement.scrollHeight - 2
      const passed = page.headings.filter((h) => (document.getElementById(h.id)?.getBoundingClientRect().top ?? Infinity) < 120)
      setActive((atEnd && window.scrollY > 0 ? page.headings : passed).at(-1)?.id ?? '')
    }
    update()
    window.addEventListener('scroll', update, { passive: true })
    return () => window.removeEventListener('scroll', update)
  }, [page])

  return (
    <aside className="docs-toc">
      {page.headings.length > 1 && (
        <nav aria-label="On this page">
          <h2>On this page</h2>
          {page.headings.map((h) => (
            <a key={h.id} href={`#${h.id}`} className={h.depth > 2 ? 'is-sub' : undefined} aria-current={h.id === active ? 'location' : undefined}>
              {h.text}
            </a>
          ))}
        </nav>
      )}
    </aside>
  )
}

function Pager({ path }: { path: string }) {
  const order = groups.find((g) => g.pages.some((p) => p.path === path))?.pages ?? []
  const i = order.findIndex((p) => p.path === path)
  const prev = order[i - 1]
  const next = order[i + 1]
  if (!prev && !next) return null
  return (
    <nav className="docs-pager" aria-label="More pages">
      {prev && <a className="is-prev" href={prev.path}><ArrowRight /> {prev.label}</a>}
      {next && <a className="is-next" href={next.path}>{next.label} <ArrowRight /></a>}
    </nav>
  )
}

async function copyCode(e: MouseEvent) {
  const button = (e.target as Element).closest<HTMLButtonElement>('[data-copy]')
  if (!button) return
  await navigator.clipboard.writeText(button.parentElement?.querySelector('code')?.textContent ?? '')
  button.textContent = 'Copied'
  setTimeout(() => { button.textContent = 'Copy' }, 1500)
}

export default function Guide({ path }: { path: string }) {
  const page = pages.get(path)
  const menu = useRef<HTMLDetailsElement>(null)

  useEffect(() => { scrollToHash() }, [])

  useEffect(() => {
    document.title = !page ? 'Page not found · Weaver' : path === '/guide' ? page.title : `${page.title} · Weaver`
    if (menu.current) menu.current.open = false
  }, [page, path])

  return (
    <div className="docs">
      <aside className="docs-side"><Sidebar path={path} /></aside>
      <main className="docs-main">
        <details className="docs-menu" ref={menu}>
          <summary>Guide menu</summary>
          <Sidebar path={path} />
        </details>
        {page ? (
          <article key={path} className="prose" onClick={copyCode} dangerouslySetInnerHTML={{ __html: page.html }} />
        ) : (
          <article className="prose">
            <h1>Page not found</h1>
            <p>There’s no guide page here. Start from the <a href="/guide">overview</a>.</p>
          </article>
        )}
        <Pager path={path} />
      </main>
      {page && <Contents page={page} />}
    </div>
  )
}
