import { readFileSync, readdirSync } from 'node:fs'
import path from 'node:path'
import { Marked, type Tokens } from 'marked'
import type { Plugin } from 'vite'

interface Heading { id: string; text: string; depth: number }
interface Page { route: string; title: string; description: string; headings: Heading[]; html: string; links: string[] }

const escape = (s: string) => s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;')
const plain = (s: string) => s.replace(/\[([^\]]*)\]\([^)]*\)/g, '$1').replace(/[*`]/g, '').replace(/\s+/g, ' ').trim()

const routeOf = (file: string) => (file === 'README.md' ? '/guide' : `/guide/${file.replace(/\.md$/, '')}`)

/** Heading ids match GitHub's, so the anchors in the Markdown work in both places. */
function slugger() {
  const seen = new Map<string, number>()
  return (text: string) => {
    const slug = text.toLowerCase().replace(/[^\p{L}\p{N}\s_-]/gu, '').replace(/\s/g, '-')
    const n = seen.get(slug) ?? 0
    seen.set(slug, n + 1)
    return n ? `${slug}-${n}` : slug
  }
}

function compile(file: string, source: string): Page {
  const route = routeOf(file)
  const slug = slugger()
  const headings: Heading[] = []
  const links: string[] = []
  let title = ''
  let description = ''

  const marked = new Marked({
    renderer: {
      heading({ tokens, depth, text }: Tokens.Heading) {
        const id = slug(plain(text))
        if (depth === 1) title = plain(text)
        else headings.push({ id, text: plain(text), depth })
        return `<h${depth} id="${id}">${this.parser.parseInline(tokens)}</h${depth}>\n`
      },
      link({ href, tokens }: Tokens.Link) {
        let to = href
        if (!/^[a-z]+:/.test(href)) {
          const [target, hash] = href.split('#')
          const page = target ? routeOf(path.posix.join(path.posix.dirname(file), target)) : route
          to = hash ? `${page}#${hash}` : page
          links.push(to)
        }
        return `<a href="${escape(to)}">${this.parser.parseInline(tokens)}</a>`
      },
      code({ text }: Tokens.Code) {
        return `<div class="code"><pre><code>${escape(text)}</code></pre><button type="button" data-copy>Copy</button></div>\n`
      },
    },
    hooks: {
      postprocess: (html: string) => html.replace(/<table>/g, '<div class="table"><table>').replace(/<\/table>/g, '</table></div>'),
    },
  })

  const intro = marked.lexer(source).find((t) => t.type === 'paragraph')
  if (intro) description = plain(intro.raw)
  const html = marked.parse(source, { async: false })
  return { route, title, description, headings, html, links }
}

/** Serves the repo's Markdown user guide as pages, and gives each one its own HTML file in the build. */
export function guide(dir: string): Plugin {
  const load = () =>
    readdirSync(dir, { recursive: true, encoding: 'utf8' })
      .filter((f) => f.endsWith('.md'))
      .map((f) => compile(f.split(path.sep).join('/'), readFileSync(path.join(dir, f), 'utf8')))

  return {
    name: 'weaver-guide',
    enforce: 'post',
    transform: {
      order: 'pre',
      handler(source, id) {
        const file = path.relative(dir, id.split('?')[0]).split(path.sep).join('/')
        if (file.startsWith('..') || !file.endsWith('.md')) return
        const { route, title, headings, html } = compile(file, source)
        return { code: `export default ${JSON.stringify({ route, title, headings, html })}`, map: null, moduleType: 'js' }
      },
    },
    generateBundle(_, bundle) {
      const index = bundle['index.html']
      if (index?.type !== 'asset') return
      const template = String(index.source)
      const pages = load()
      const anchors = new Set(pages.flatMap((p) => [p.route, ...p.headings.map((h) => `${p.route}#${h.id}`)]))
      for (const page of pages) {
        for (const link of page.links) {
          if (!anchors.has(link)) this.error(`${page.route} links to ${link}, which doesn't exist`)
        }
        const title = escape(page.route === '/guide' ? page.title : `${page.title} · Weaver`)
        const description = escape(page.description)
        this.emitFile({
          type: 'asset',
          fileName: `${page.route.slice(1)}.html`,
          source: template
            .replace(/<title>.*?<\/title>/, () => `<title>${title}</title>`)
            .replace(/(<meta name="description" content=")[^"]*/, (_m, a) => a + description)
            .replace(/(<meta property="og:title" content=")[^"]*/, (_m, a) => a + title)
            .replace(/(<meta property="og:description" content=")[^"]*/, (_m, a) => a + description),
        })
      }
    },
  }
}
