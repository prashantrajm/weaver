import { lazy, Suspense, useEffect } from 'react'
import { Landing } from './Landing'
import { Nav } from './Nav'
import { usePath } from './router'

const loadGuide = () => import('./guide/Guide')
const Guide = lazy(loadGuide)
const homeTitle = 'Weaver: open-source HTTPS debugging proxy for Mac'

export default function App() {
  const path = usePath()
  const inGuide = path === '/guide' || path.startsWith('/guide/')

  useEffect(() => { void loadGuide() }, [])
  useEffect(() => { if (!inGuide) document.title = homeTitle }, [inGuide])

  return (
    <>
      <Nav path={path} inGuide={inGuide} />
      {inGuide ? <Suspense fallback={null}><Guide path={path} /></Suspense> : <Landing />}
    </>
  )
}
