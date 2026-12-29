import { expect } from '@playwright/test'
import { origin, test } from './app'

test('finds sentences, shows the words, and leads to the moment and back', async ({ page, app }) => {
  const at = { recording: 'long', title: 'Teams call', startedAt: '2026-03-02T09:00:00Z', timeZone: 'Europe/Berlin' }
  app.hits = [{ ...at, line: 501, start: 2000, speaker: 'Speaker 2', text: 'They discussed the release.', marks: [[19, 26]] }, { ...at, line: 4, start: 12, speaker: 'Ann', text: 'The release is ready.', marks: [[4, 11]] }]
  await page.goto(`${origin}/#code=good`)
  await expect(page.getByLabel('Search what was said')).toBeVisible()
  await page.keyboard.press('ControlOrMeta+k')
  await expect(page.getByLabel('Search what was said')).toBeFocused()
  await page.keyboard.type('releases')
  await expect(page).toHaveURL(/\/search$/) // the words stay out of the browser's history
  await expect(page.locator('mark')).toHaveText(['release', 'release'])
  expect(app.sent).toEqual({ text: 'releases', limit: 50 })
  await page.getByLabel('Said by').click()
  await page.getByRole('option', { name: 'Ann' }).click()
  await expect.poll(() => app.sent).toEqual({ text: 'releases', person: 'Ann', limit: 50 })

  await page.getByRole('link', { name: /They discussed/ }).click()
  await expect(page.locator('.line.current')).toBeInViewport()
  await expect(page.getByRole('article').filter({ has: page.locator('.line.current') })).toContainText('+33:20')
  await expect(page.getByRole('button', { name: 'Play', exact: true })).toBeVisible() // it does not begin by itself
  await page.goBack()
  await expect(page.getByLabel('Search what was said')).toHaveValue('releases')
  await expect(page.locator('mark')).toHaveCount(2)

  app.hits = []
  await page.getByLabel('Search what was said').fill('nonsense')
  await expect(page.getByText('Nobody said this in your recordings.')).toBeVisible()
  await page.getByLabel('Search what was said').fill('')
  await expect(page).toHaveURL(/\/recordings$/)
  expect(app.outside).toEqual([])
})
