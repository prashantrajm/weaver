import { StrictMode } from 'react'
import { createRoot } from 'react-dom/client'
import './index.css'
import './guide/guide.css'
import App from './App.tsx'

createRoot(document.getElementById('root')!).render(
  <StrictMode>
    <App />
  </StrictMode>,
)
