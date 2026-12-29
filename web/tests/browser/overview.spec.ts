import { expect } from '@playwright/test'
import { origin, test } from './app'

test.beforeEach(async ({ page }) => { await page.clock.setFixedTime(new Date('2026-03-03T15:00:00+01:00')) })
test.afterEach(({ app }) => {
  expect(app.outside, 'errors, and requests that left this computer').toEqual([])
})

test('shows the latest recording without its words, and opens it at a place', async ({ page, app }) => {
  app.speakers.transcript.s1 = { person: 'tom', name: 'Tom', source: 'confirmed' }
  await page.goto(`${origin}/#code=good`)
  const latest = page.getByRole('region', { name: 'Latest recording' })
  await expect(latest.getByRole('heading', { name: 'Teams call' })).toBeVisible()
  await expect(latest).toContainText('Yesterday at 10:00, 1 hour')
  await expect(latest).toContainText('You, Tom and 2 voices without a name')
  await expect(page.getByText('Good morning')).toHaveCount(0)
  await expect(page.getByText('The transcript of FaceTime call failed.')).toBeVisible()
  expect(app.asked, 'no sound is prepared before anyone wants to listen').toEqual([])
  await latest.getByTitle('Open at this place').click()
  await expect(page).toHaveURL(/recordings\/long\?at=1[78]\d\d$/)
})

test('has a calendar that opens recordings and goes back in time', async ({ page, app }) => {
  app.recordings.push({ ...app.recordings[0]!, id: 'none', title: 'Old call', startedAt: '2026-02-20T09:00:00Z', endedAt: '2026-02-20T09:20:00Z', transcript: undefined })
  app.recordings.splice(1, 1)
  await page.goto(`${origin}/#code=good`)
  const days = page.getByRole('region', { name: 'Last seven days' })
  await expect(days.getByRole('link')).toHaveCount(1)
  await expect(days.getByRole('button', { name: 'Seven days later' })).toBeDisabled()
  await days.getByRole('button', { name: 'Seven days earlier' }).click()
  const before = page.getByRole('region', { name: '18 February to 24 February' })
  await expect(before.getByRole('button', { name: 'Seven days earlier' })).toBeDisabled()
  await before.getByRole('link', { name: 'Old call, Friday 10:00' }).click()
  await expect(page).toHaveURL(`${origin}/recordings/none`)
})

test('puts the running recording first', async ({ page, app }) => {
  await page.goto(`${origin}/#code=good`)
  await page.getByRole('button', { name: 'Record', exact: true }).click()
  const current = page.getByRole('region', { name: 'Current recording' })
  await expect(current).toContainText('Recording now')
  app.status = { ...app.status, state: 'starting' }
  await expect(current).toContainText('Starting')
  app.status = { ...app.status, state: 'paused' }
  await expect(current).toContainText('Paused')
  await current.getByRole('link', { name: 'Follow the live text' }).click()
  await expect(page).toHaveURL(`${origin}/recordings/now`)
})

test('offers no place to jump to without sound, and does not take an echo for you', async ({ page, app }) => {
  app.recordings[0]!.audioDeletedAt = '2026-03-03T10:00:00Z'
  app.transcript.lines = [{ id: 1, track: 'remote', start: 1, end: 5, text: 'Hello.' }, { id: 2, track: 'mic', speaker: 'you', start: 1, end: 5, text: 'Hello.', flags: ['echo'] }]
  await page.goto(`${origin}/#code=good`)
  const latest = page.getByRole('region', { name: 'Latest recording' })
  await expect(latest).toContainText('unknown voices')
  await expect(latest).not.toContainText('You')
  await expect(latest.locator('path')).toHaveCount(1)
  await expect(latest.getByTitle('Open at this place')).toHaveCount(0)
})

test('promises no recording while that is off until tomorrow', async ({ page, app }) => {
  app.recordings = []
  await page.goto(`${origin}/#code=good`)
  await expect(page.getByText('Calls in Teams are recorded by themselves.')).toBeVisible()
  await expect(page.getByText('are recorded without asking')).toBeVisible()
  app.status = { ...app.status, state: 'off', suspendedUntil: '2026-03-04T00:00:00+01:00' }
  await expect(page.getByText('Automatic recording is off for now.')).toBeVisible()
  await expect(page.getByText('Calls in Teams are recorded by themselves.')).toHaveCount(0)
  await expect(page.getByText('are recorded without asking')).toHaveCount(0)
})

test('says how far the transcript is', async ({ page, app }) => {
  app.recordings[0]!.transcript = { state: 'running' }
  app.status = { ...app.status, work: { ...app.status.work, recording: 'long', progress: 0.42 } }
  await page.goto(`${origin}/#code=good`)
  const latest = page.getByRole('region', { name: 'Latest recording' })
  await expect(latest).toContainText('Making the transcript, 42%')
  await expect(latest.getByRole('link', { name: 'Open recording' })).toBeVisible()
})

test('helps with the first steps', async ({ page, app }) => {
  app.recordings = []
  app.status = { ...app.status, state: 'off', automatic: false, apps: [{ id: 'iphone', name: 'iPhone or FaceTime', automatic: false, inCall: false, custom: false }], work: { ...app.status.work, models: 'missing' } }
  await page.goto(`${origin}/#code=good`)
  await expect(page.getByRole('heading', { name: 'Your first call will appear here' })).toBeVisible()
  await expect(page.getByText('Without one, only your own voice is recorded.')).toBeVisible()
  await page.screenshot({ path: 'test-results/first.png', fullPage: true })
  await page.getByRole('switch', { name: 'Record iPhone or FaceTime calls' }).click()
  await expect(page.getByText('Press Record when a call begins, or switch on')).toBeVisible()
  await page.getByRole('button', { name: 'Download, 200 MB' }).click()
  await expect.poll(() => app.asked).toContain('POST models/download')
  await expect(page.getByText('40%')).toBeVisible()
  await expect(page.getByRole('button', { name: /^Download/ })).toHaveAttribute('aria-disabled', 'true')
  await page.getByRole('button', { name: 'Check now' }).click()
  await expect(page.getByText('1 GB free.')).toBeVisible()
})

test('does not show the progress of another download as its own', async ({ page, app }) => {
  app.recordings = []
  app.status = { ...app.status, work: { ...app.status.work, models: 'waiting', downloading: ['parakeet'], toDownload: ['gigaam'], progress: 0.8 } }
  await page.goto(`${origin}/#code=good`)
  await expect(page.getByText('Waiting to download')).toBeVisible()
  await expect(page.getByText('80%')).toBeHidden()
  await expect(page.getByRole('button', { name: /^Download/ })).toHaveAttribute('aria-disabled', 'true')
})

test('is dark if the computer is or the user wants it, also after a reload', async ({ page, app }) => {
  void app
  await page.goto(`${origin}/#code=good`)
  const html = page.locator('html')
  await expect(html).not.toHaveClass(/dark/)
  await page.emulateMedia({ colorScheme: 'dark' })
  await expect(html).toHaveClass(/dark/)
  await page.emulateMedia({ colorScheme: 'light' })
  await page.getByRole('link', { name: 'Settings' }).click()
  await page.getByRole('button', { name: 'Appearance' }).click()
  await page.getByRole('option', { name: 'Dark' }).click()
  await expect(html).toHaveClass(/dark/)
  await page.reload()
  await expect(html).toHaveClass(/dark/)
  await page.getByRole('button', { name: 'Appearance' }).click()
  await page.getByRole('option', { name: 'System' }).click()
  await expect(html).not.toHaveClass(/dark/)
})
