import { expect } from '@playwright/test'
import { origin, test } from './app'

test.beforeEach(async ({ page, app }) => {
  void app
  await page.goto(`${origin}/#code=good`)
})
test.afterEach(({ app }) => {
  expect(app.outside, 'errors, and requests that left this computer').toEqual([])
})

test('opens with the code, keeps the key after a reload, and takes the code out of the address', async ({ page }) => {
  await expect(page.getByRole('link', { name: /Teams call/ })).toBeVisible()
  expect(page.url()).toBe(`${origin}/recordings`)
  await page.reload()
  await expect(page.getByRole('link', { name: /Teams call/ })).toBeVisible()
})

test('explains how to open the page without a code', async ({ page }) => {
  await expect(page.getByRole('link', { name: /Teams call/ })).toBeVisible()
  await page.evaluate(() => sessionStorage.clear())
  await page.goto(`${origin}/recordings/long`)
  await expect(page.getByRole('heading', { name: 'Open this page from the menu bar' })).toBeVisible()
})

test('draws only what can be seen of a long transcript', async ({ page }) => {
  await page.getByRole('link', { name: /Teams call/ }).click()
  await expect(page.getByText('Good morning, can everybody hear me?').first()).toBeVisible()
  await expect(page.getByText('10:00:00')).toBeVisible()
  expect(await page.getByRole('article').count()).toBeLessThan(60)
  await page.screenshot({ path: 'test-results/recording.png' })
})

test('plays from a sentence, marks it, follows, and stops following when the reader scrolls', async ({ page }) => {
  await page.getByRole('link', { name: /Teams call/ }).click()
  await page.getByRole('button', { name: 'They went up a little.' }).first().click()
  await expect(page.getByRole('button', { name: 'Pause playback' })).toBeVisible()
  await expect(page.locator('[aria-current=true].line')).toHaveText('They went up a little.')
  // Far ahead: the text comes along.
  await page.getByRole('slider', { name: 'Place in the recording' }).fill('1804')
  await expect(page.locator('.line.current')).toBeInViewport()
  await expect(page.getByText('+30:0').first()).toBeVisible()
  await page.screenshot({ path: 'test-results/playing.png' })
  await page.getByLabel('Transcript').hover()
  await page.mouse.wheel(0, -3000)
  const back = page.getByRole('button', { name: 'Go to what is playing' })
  await expect(back).toBeVisible()
  await expect(page.locator('.line.current')).not.toBeInViewport()
  await back.click()
  await expect(page.locator('.line.current')).toBeInViewport()
  await expect(back).toBeHidden()
})

test('plays a sentence chosen before the sound was ready', async ({ page, app }) => {
  let ready = () => {}
  app.soundReady = new Promise((resolve) => { ready = resolve })
  await page.getByRole('link', { name: /Teams call/ }).click()
  await page.getByRole('button', { name: 'They went up a little.' }).first().click()
  await expect(page.locator('.line.current')).toHaveText('They went up a little.')
  ready()
  await expect.poll(() => page.locator('audio').evaluate((a: HTMLAudioElement) => !a.paused && a.currentTime)).toBeGreaterThan(24)
})

test('starts again at the beginning in another recording', async ({ page }) => {
  await page.getByRole('link', { name: /Teams call/ }).click()
  await page.getByRole('button', { name: 'They went up a little.' }).first().click()
  await expect(page.getByRole('button', { name: 'Pause playback' })).toBeVisible()
  await page.getByRole('link', { name: /FaceTime call/ }).click()
  await expect(page.getByText('The speech models are missing.')).toBeVisible()
  await expect(page.getByRole('button', { name: 'Play', exact: true })).toBeVisible()
  await expect(page.getByRole('slider', { name: 'Place in the recording' })).toHaveValue('0')
})

test('records and stops', async ({ page, app }) => {
  await page.getByRole('button', { name: 'Record', exact: true }).click()
  await expect(page.getByRole('status').filter({ hasText: 'Recording' })).toBeVisible()
  await page.getByRole('button', { name: 'Stop' }).click()
  await expect(page.getByText('Waiting for a call')).toBeVisible()
  expect(app.asked).toEqual(['POST start', 'POST stop'])
})

test('turns automatic recording off', async ({ page, app }) => {
  const toggle = page.getByRole('switch', { name: 'Record calls automatically' })
  await expect(toggle).toBeChecked()
  await toggle.click()
  await expect(toggle).not.toBeChecked()
  expect(app.asked).toEqual(['POST automatic'])
})

test('notices what was deleted elsewhere, and stops playing it', async ({ page, app }) => {
  await page.getByRole('link', { name: /Teams call/ }).click()
  await page.getByRole('button', { name: 'They went up a little.' }).first().click()
  await expect(page.getByRole('button', { name: 'Pause playback' })).toBeVisible()
  app.recordings = app.recordings.filter((r) => r.id !== 'long')
  app.status = { ...app.status, changes: 2 }
  await expect(page.getByText('This recording does not exist any more.')).toBeVisible()
  await expect(page.getByRole('link', { name: /Teams call/ })).toBeHidden()
  expect(await page.locator('audio').evaluate((a: HTMLAudioElement) => a.paused)).toBe(true)
})

test('plays a sentence with the keyboard', async ({ page }) => {
  await page.getByRole('link', { name: /Teams call/ }).click()
  await page.getByRole('button', { name: 'They went up a little.' }).first().press('Space')
  await expect(page.getByRole('button', { name: 'Pause playback' })).toBeVisible()
})

test('asks before it deletes', async ({ page, app }) => {
  await page.getByRole('link', { name: /FaceTime call/ }).click()
  await page.getByRole('button', { name: 'More' }).click()
  await page.getByRole('menuitem', { name: 'Delete…' }).click()
  await expect(page.getByRole('dialog')).toContainText('FaceTime call')
  expect(app.asked).not.toContain('DELETE recordings/none')
  await page.getByRole('button', { name: 'Delete', exact: true }).click()
  await expect(page.getByRole('link', { name: /FaceTime call/ })).toBeHidden()
  await expect(page).toHaveURL(`${origin}/recordings`)
})

test('is usable in a narrow and a dark window', async ({ page }) => {
  await page.emulateMedia({ colorScheme: 'dark' })
  await page.getByRole('link', { name: /Teams call/ }).click()
  await expect(page.getByText('Good morning, can everybody hear me?').first()).toBeVisible()
  await page.screenshot({ path: 'test-results/dark.png' })
  await page.setViewportSize({ width: 390, height: 800 })
  await expect(page.getByText('Good morning, can everybody hear me?').first()).toBeVisible()
  await page.screenshot({ path: 'test-results/narrow.png' })
})

test('chooses the speed from a list', async ({ page }) => {
  await page.getByRole('link', { name: /Teams call/ }).click()
  const speed = page.getByRole('combobox', { name: 'Speed' })
  const button = await speed.boundingBox()
  await speed.click()
  const list = page.getByRole('listbox')
  await expect(list.getByRole('option')).toHaveText(['0.75×', '1×', '1.25×', '1.5×', '1.75×', '2×'])
  expect((await list.boundingBox())!.y).toBeLessThan(button!.y)
  await page.getByRole('option', { name: '1.75×' }).click()
  await expect(speed).toHaveText('1.75×')
  expect(await page.locator('audio').evaluate((a: HTMLAudioElement) => a.playbackRate)).toBe(1.75)
})

test('gives a recording another title, or leaves it', async ({ page, app }) => {
  await page.getByRole('link', { name: /Teams call/ }).click()
  await page.getByRole('button', { name: 'Teams call', exact: true }).click()
  await page.getByRole('textbox', { name: 'Title' }).fill('Never mind')
  await page.keyboard.press('Escape')
  await expect(page.getByRole('button', { name: 'Teams call', exact: true })).toBeVisible()
  expect(app.sent).toBeUndefined()
  await page.getByRole('button', { name: 'Teams call', exact: true }).click()
  await page.getByRole('textbox', { name: 'Title' }).fill('Weekly plan')
  await page.keyboard.press('Enter')
  await expect(page.getByRole('link', { name: /Weekly plan/ })).toBeVisible()
  expect(app.sent).toEqual({ title: 'Weekly plan' })
})

test('shows who spoke, the files, and keeps sound when asked', async ({ page, app }) => {
  await page.getByRole('link', { name: /Teams call/ }).click()
  await page.getByRole('tab', { name: 'Info' }).click()
  await expect(page.getByRole('list', { name: 'Speakers' }).getByRole('listitem')).toHaveCount(4)
  await expect(page.getByRole('list', { name: 'Speakers' })).toContainText('Speaker 115:03')
  await expect(page.getByText('691 MB. Old enough to go.')).toBeVisible()
  await expect(page.getByText('43 MB. Stays until 1 April 2026 at least')).toBeVisible()
  await expect(page.getByText('remote-01.caf')).toBeVisible()
  await page.screenshot({ path: 'test-results/info.png' })
  await page.getByRole('checkbox', { name: 'Keep: Original tracks' }).click()
  await expect(page.getByText('691 MB. Kept for good')).toBeVisible()
  await expect(page.getByText('43 MB. Stays as long as the originals')).toBeVisible()
  expect(app.sent).toEqual({ keepOriginals: true })
  await page.getByRole('button', { name: 'Show in Finder' }).click()
  await expect.poll(() => app.sent).toEqual({ folder: 'recording', id: 'long' })
})

test('says what will be recorded before the click', async ({ page, app }) => {
  const recorder = page.getByRole('region', { name: 'Recorder' })
  await expect(recorder.getByRole('button')).toHaveText(['Record'])
  await expect(recorder.getByRole('button')).toHaveAccessibleDescription('Records you and Teams')
  await expect(recorder).toContainText('Records you and Teams')
  const zoom = { id: 'us.zoom.xos', name: 'Zoom', automatic: false, inCall: false, custom: true }
  const teams = { ...app.status.apps[0]!, automatic: false }
  app.status = { ...app.status, state: 'off', apps: [teams, zoom] }
  await expect(recorder.getByRole('button')).toHaveText(['Record microphone'])
  await expect(recorder).toContainText('No app is chosen')
  app.status = { ...app.status, apps: [teams, { ...zoom, inCall: true }] }
  await expect(recorder.getByRole('button')).toHaveText(['Record Zoom call', 'Record microphone'])
  await expect(recorder).toContainText('In a call: Zoom')
  await page.screenshot({ path: 'test-results/call.png' })
  app.status = { ...app.status, apps: [{ ...teams, automatic: true }, { ...zoom, inCall: true }] }
  await expect(recorder.getByRole('button', { name: 'Record', exact: true })).toHaveAccessibleDescription('Records you and Teams')
  await recorder.getByRole('button', { name: 'Record Zoom call' }).click()
  await expect(recorder.getByRole('button', { name: 'Stop' })).toBeVisible()
  expect(app.sent).toEqual({ app: 'us.zoom.xos', inCall: true })
})
