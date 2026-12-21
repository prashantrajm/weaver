import type { SVGProps } from 'react'

const base = { width: 14, height: 14, viewBox: '0 0 16 16', fill: 'none', stroke: 'currentColor', strokeWidth: 1.5, strokeLinecap: 'round', strokeLinejoin: 'round' } as const

type P = SVGProps<SVGSVGElement>

export const Search = (p: P) => (
  <svg {...base} {...p}><circle cx="7" cy="7" r="4.5" /><path d="m10.5 10.5 3 3" /></svg>
)
export const Arrows = (p: P) => (
  <svg {...base} {...p}><path d="M2.5 5h10m-2.5-2.5L12.5 5 10 7.5M13.5 11h-10M6 8.5 3.5 11 6 13.5" /></svg>
)
export const Pin = (p: P) => (
  <svg {...base} {...p}><path d="M5 2.5h6M6 2.5v4L4 9h8l-2-2.5v-4M8 9v4.5" /></svg>
)
export const Bookmark = (p: P) => (
  <svg {...base} {...p}><path d="M4.5 2.5h7v11L8 11l-3.5 2.5z" /></svg>
)
export const Check = (p: P) => (
  <svg width="14" height="14" viewBox="0 0 16 16" {...p}>
    <circle cx="8" cy="8" r="7" fill="currentColor" />
    <path d="m5 8.2 2 2 4-4.4" stroke="var(--canvas)" strokeWidth="1.7" fill="none" strokeLinecap="round" strokeLinejoin="round" />
  </svg>
)
export const Grid = (p: P) => (
  <svg {...base} {...p}><rect x="2.5" y="2.5" width="4" height="4" rx="1" /><rect x="9.5" y="2.5" width="4" height="4" rx="1" /><rect x="2.5" y="9.5" width="4" height="4" rx="1" /><rect x="9.5" y="9.5" width="4" height="4" rx="1" /></svg>
)
export const Compose = (p: P) => (
  <svg {...base} {...p}><path d="M13 8.5V13a.5.5 0 0 1-.5.5h-9A.5.5 0 0 1 3 13V4a.5.5 0 0 1 .5-.5H8M11.5 2.5l2 2L8 10l-2.5.5L6 8z" /></svg>
)
export const More = (p: P) => (
  <svg width="14" height="14" viewBox="0 0 16 16" fill="currentColor" {...p}><circle cx="3.5" cy="8" r="1.3" /><circle cx="8" cy="8" r="1.3" /><circle cx="12.5" cy="8" r="1.3" /></svg>
)
export const ArrowRight = (p: P) => (
  <svg {...base} width="12" height="12" strokeWidth={2} {...p}><path d="M3 8h10M9 4l4 4-4 4" /></svg>
)
export const Apple = (p: P) => (
  <svg width="14" height="14" viewBox="0 0 17 20" fill="currentColor" {...p}>
    <path d="M14.1 10.6c0-2.6 2.1-3.8 2.2-3.9-1.2-1.8-3.1-2-3.7-2-1.6-.2-3.1.9-3.9.9-.8 0-2-.9-3.4-.9C3.6 4.8 2 5.8 1.1 7.4c-1.9 3.2-.5 8 1.3 10.6.9 1.3 1.9 2.7 3.3 2.6 1.3-.1 1.8-.8 3.4-.8 1.6 0 2 .8 3.4.8 1.4 0 2.3-1.3 3.2-2.6 1-1.5 1.4-2.9 1.4-3-.1 0-2.9-1.1-3-4.4ZM11.5 2.9c.7-.9 1.2-2 1.1-3.2-1 0-2.3.7-3 1.6-.7.8-1.2 2-1.1 3.1 1.1.1 2.3-.6 3-1.5Z" />
  </svg>
)
