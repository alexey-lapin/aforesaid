import { readFileSync } from 'node:fs'
import { homedir } from 'node:os'
import ui from '@nuxt/ui/vite'
import vue from '@vitejs/plugin-vue'
import { defineConfig } from 'vitest/config'

/** `npm run dev` passes requests on to the running app, which only answers pages from its own address. */
function app() {
  const { port } = JSON.parse(readFileSync(`${homedir()}/Library/Application Support/Aforesaid/agent.json`, 'utf8'))
  const target = `http://127.0.0.1:${port}`
  return { target, changeOrigin: true, headers: { origin: target } }
}

/** Of the app that this page is built into. */
const version = readFileSync(new URL('../App/Info.plist', import.meta.url), 'utf8').match(/CFBundleShortVersionString<\/key><string>([^<]+)/)![1]

export default defineConfig(({ command, mode }) => ({
  plugins: [
    vue(),
    ui({
      ui: { colors: { primary: 'teal', neutral: 'mist' } },
      // Icons are built in. Otherwise the page would fetch them from the internet.
      icon: { clientBundle: { scan: true } }
    })
  ],
  server: command === 'serve' && mode === 'development' ? { host: '127.0.0.1', proxy: { '/v1': app(), '/page': app(), '/audio': app() } } : {},
  define: { __VERSION__: JSON.stringify(version) },
  // Everything comes from this computer, so one larger file does not matter.
  build: { license: { fileName: 'licenses.md' }, chunkSizeWarningLimit: 1500 },
  test: { environment: 'happy-dom', include: ['tests/**/*.test.ts'] }
}))
