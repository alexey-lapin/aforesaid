import { expect } from '@playwright/test'
import type { LiveSegment } from '../../src/api/types'
import { origin, test } from './app'

const segment = (n: number, text: string, state: LiveSegment['state'] = 'done', speaker?: string): LiveSegment => {
  const track = speaker === 'you' ? 'mic' : 'remote'
  return { id: `${track}-${n}`, track, state, lines: [{ id: n * 2000, track, speaker, start: n * 5, end: n * 5 + 4, text }] }
}

test.beforeEach(async ({ page, app }) => {
  void app
  await page.goto(`${origin}/#code=good`)
  await page.getByRole('button', { name: 'Record', exact: true }).click()
  await page.getByRole('navigation', { name: 'Recordings' }).getByRole('link', { name: /^Recording/ }).click()
})
test.afterEach(({ app }) => {
  expect(app.outside, 'errors, and requests that left this computer').toEqual([])
})

test('shows the text as it is spoken, and keeps it after the call', async ({ page, app }) => {
  await expect(page.getByText('Listening.')).toBeVisible()
  app.live = [segment(1, 'Shall we start?', 'done', 'you'), segment(2, 'Give me a min', 'speaking')]
  await expect(page.getByText('Give me a min')).toHaveClass(/italic/)
  await expect(page.getByText('Others', { exact: true })).toBeVisible()
  app.live = [app.live[0]!, segment(2, 'Give me a minute.', 'done', 's1')]
  await expect(page.getByRole('article').getByText('Speaker 1')).toBeVisible()
  await expect(page.getByText('Give me a minute.')).not.toHaveClass(/italic/)
  await page.screenshot({ path: 'test-results/live.png' })
  await page.getByRole('button', { name: 'Stop' }).click()
  await expect(page.getByText('Written during the call. The transcript will be more accurate.')).toBeVisible()
  await expect(page.getByText('Give me a minute.')).toBeVisible()
})

test('stays with the newest line until the reader scrolls up', async ({ page, app }) => {
  app.live = Array.from({ length: 60 }, (_, n) => segment(n, `Sentence number ${n}.`, 'done', n % 2 ? 'you' : 's1'))
  await expect(page.getByText('Sentence number 59.')).toBeInViewport()
  app.live = [...app.live, segment(60, 'One more.', 'done', 's2')]
  await expect(page.getByText('One more.')).toBeInViewport()
  await page.getByLabel('Transcript').hover()
  await page.mouse.wheel(0, -2000)
  const back = page.getByRole('button', { name: 'Go to the newest' })
  await expect(back).toBeVisible()
  app.live = [...app.live, segment(61, 'The last one.', 'done', 'you')]
  await page.waitForTimeout(1500)
  await expect(page.getByText('The last one.')).not.toBeInViewport()
  await back.click()
  await expect(page.getByText('The last one.')).toBeInViewport()
})

test('offers both texts once the transcript is there', async ({ page, app }) => {
  app.live = [segment(1, 'Quick and rough.', 'done', 's1')]
  await page.getByRole('link', { name: /Teams call/ }).click()
  await expect(page.getByText('Good morning, can everybody hear me?').first()).toBeVisible()
  await page.getByRole('tab', { name: 'Live text' }).click()
  await expect(page.getByText('Quick and rough.')).toBeVisible()
  await page.getByRole('tab', { name: 'Transcript', exact: true }).click()
  await expect(page.getByText('Good morning, can everybody hear me?').first()).toBeVisible()
})

test('waits for the last words after the recording', async ({ page, app }) => {
  app.finishing = true
  app.live = [segment(1, 'So we agree', 'speaking')]
  await expect(page.getByText('So we agree')).toBeVisible()
  await page.getByRole('button', { name: 'Stop' }).click()
  await expect(page.getByRole('button', { name: 'Record', exact: true })).toBeVisible()
  app.live = [segment(1, 'So we agree on Friday.', 'done', 's1')]
  await expect(page.getByText('So we agree on Friday.')).toBeVisible()
  app.status = { ...app.status, live: 'off', liveRecording: undefined, changes: 9 }
  await expect(page.getByText('Written during the call.')).toBeVisible()
  await expect(page.getByText('So we agree on Friday.')).toBeVisible()
})

test('comes back when live text is switched on again, and asks for nothing while it is off', async ({ page, app }) => {
  app.live = [segment(1, 'Before.', 'done', 's1')]
  await expect(page.getByText('Before.')).toBeVisible()
  app.status = { ...app.status, live: 'off', liveRecording: undefined }
  await page.waitForTimeout(2500)
  const before = app.followed
  await page.waitForTimeout(1500)
  expect(app.followed).toBe(before)
  app.live = [...app.live, segment(2, 'After.', 'done', 's1')]
  app.status = { ...app.status, live: 'running', liveRecording: 'now' }
  await expect(page.getByText('After.')).toBeVisible()
})
