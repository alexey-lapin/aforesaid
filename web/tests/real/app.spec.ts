import { expect, test } from '@playwright/test'

/** The page of the built app with a real sound file. Run by test-page.sh, which prepares one recording of 20 seconds. */
const url = process.env.AFORESAID_PAGE!

test('opens, shows and plays a recording', async ({ page }) => {
  const problems: string[] = []
  page.on('console', (m) => { if (m.type() === 'error') problems.push(m.text()) })
  page.on('pageerror', (e) => problems.push(String(e)))
  page.on('request', (r) => { if (!r.url().startsWith(new URL(url).origin) && !r.url().startsWith('data:')) problems.push(r.url()) })

  await page.goto(url)
  await page.getByRole('navigation', { name: 'Recordings' }).getByRole('link', { name: /Test call/ }).click()
  await expect(page.getByText('0:20', { exact: true }).last()).toBeVisible()

  // A jump into the middle only works if the server sends parts of the file.
  await page.getByRole('button', { name: 'The second sentence.' }).click()
  await expect(page.getByRole('button', { name: 'Pause playback' })).toBeVisible()
  const time = () => page.locator('audio').evaluate((a: HTMLAudioElement) => a.currentTime)
  await expect.poll(time).toBeGreaterThan(12.5)
  expect(await time()).toBeLessThan(16)
  await expect(page.locator('.line.current')).toHaveText('The second sentence.')
  await page.getByRole('button', { name: 'Pause playback' }).click()

  await page.reload()
  await expect(page.getByRole('button', { name: 'The first sentence.' })).toBeVisible()
  expect(problems).toEqual([])

  await page.getByRole('link', { name: 'Status' }).click()
  await expect(page.getByText('2 recordings')).toBeVisible()
  await page.getByRole('link', { name: 'Settings' }).click()
  await expect(page.getByText('Not downloaded', { exact: true })).toHaveCount(9)  // five jobs, four models
  await expect(page.getByRole('button', { name: 'Download Parakeet Ultra' })).toBeVisible()
})
