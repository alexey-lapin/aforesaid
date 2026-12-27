import { defineConfig } from '@playwright/test'

/** Needs `npm run build` first, and the browsers once:
 * `PLAYWRIGHT_SKIP_BROWSER_GC=1 npx playwright install chromium-headless-shell webkit`. Without that variable it may delete
 * browsers that other projects use. */
export default defineConfig({
  outputDir: 'test-results',
  timeout: 15_000,
  use: { viewport: { width: 1280, height: 800 }, timezoneId: 'Europe/Berlin' },
  projects: [
    { name: 'page', testDir: 'tests/browser', use: { browserName: 'chromium' } },
    // WebKit, because the Chromium for tests cannot play AAC.
    { name: 'real', testDir: 'tests/real', use: { browserName: 'webkit' } }
  ]
})
