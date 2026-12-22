import { fileURLToPath } from 'node:url'
import react from '@vitejs/plugin-react'
import { defineConfig } from 'vite'
import { guide } from './guide-plugin.ts'

const guideDir = fileURLToPath(new URL('../guide', import.meta.url))

// https://vite.dev/config/
export default defineConfig({
  plugins: [react(), guide(guideDir)],
  server: { fs: { allow: ['.', guideDir] } },
})
