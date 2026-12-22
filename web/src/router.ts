import { useEffect, useState } from 'react'
import { flushSync } from 'react-dom'

const current = () => location.pathname.replace(/\/+$/, '') || '/'

export function scrollToHash() {
  const id = decodeURIComponent(location.hash.slice(1))
  const target = id && document.getElementById(id)
  if (target) target.scrollIntoView()
  return Boolean(target)
}

/** The current path. Same-origin links change it without reloading the page. */
export function usePath() {
  const [path, setPath] = useState(current)

  useEffect(() => {
    // Rendered synchronously so the browser can restore the scroll position itself.
    const onPop = () => flushSync(() => setPath(current()))

    const onClick = (e: MouseEvent) => {
      if (e.defaultPrevented || e.button || e.metaKey || e.ctrlKey || e.shiftKey || e.altKey) return
      const link = (e.target as Element).closest?.('a')
      if (!link || link.target || link.origin !== location.origin) return
      if (link.pathname === location.pathname && link.hash) return
      e.preventDefault()
      if (link.href !== location.href) history.pushState(null, '', link.href)
      flushSync(() => setPath(current()))
      if (!scrollToHash()) window.scrollTo(0, 0)
    }

    window.addEventListener('popstate', onPop)
    document.addEventListener('click', onClick)
    return () => {
      window.removeEventListener('popstate', onPop)
      document.removeEventListener('click', onClick)
    }
  }, [])

  return path
}
