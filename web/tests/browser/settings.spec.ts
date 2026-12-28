import { expect } from '@playwright/test'
import { origin, test } from './app'

test.beforeEach(async ({ page, app }) => {
  void app
  await page.goto(`${origin}/#code=good`)
})
test.afterEach(({ app }) => {
  expect(app.outside, 'errors, and requests that left this computer').toEqual([])
})

test('changes only the setting that was touched', async ({ page, app }) => {
  await page.getByRole('link', { name: 'Settings' }).click()
  const login = page.getByRole('switch', { name: 'Open at login' })
  await expect(login).not.toBeChecked()
  await login.click()
  await expect(login).toBeChecked()
  expect(app.sent).toEqual({ openAtLogin: true })
  await page.screenshot({ path: 'test-results/settings.png' })
})

test('asks before sound is kept for a shorter time, also without the list, and says what the user saw', async ({ page, app }) => {
  await page.getByRole('link', { name: 'Settings' }).click()
  const keep = page.getByRole('combobox', { name: 'Keep the merged sound' })
  const choose = async (name: string) => {
    await keep.click()
    await page.getByRole('option', { name, exact: true }).click()
  }
  await choose('For good')
  await expect(keep).toHaveText('For good')
  await choose('7 days')
  await expect(page.getByRole('dialog')).toContainText('This affects 2 recordings right now.')
  await page.getByRole('button', { name: 'Leave as it is' }).click()
  expect(app.preferences.keeping).toEqual({ originals: 7, merged: 0 })

  app.recordings = []
  app.status = { ...app.status, changes: 2 }
  await expect(page.getByRole('link', { name: /Teams call/ })).toBeHidden()
  await choose('7 days')
  await page.getByRole('button', { name: 'Keep only 7 days' }).click()
  await expect(keep).toHaveText('7 days')
  expect(app.sent).toEqual({ keeping: { originals: 7, merged: 7 }, keepingBefore: { originals: 7, merged: 0 } })
})

test('keeps sound for a number of days of one\'s own', async ({ page, app }) => {
  await page.getByRole('link', { name: 'Settings' }).click()
  const keep = page.getByRole('combobox', { name: 'Keep the merged sound' }), dialog = page.getByRole('dialog')
  const custom = async (days: string) => {
    await keep.click()
    await page.getByRole('option', { name: 'Custom…' }).click()
    await dialog.getByLabel('Days').fill(days)
  }
  await custom('0')
  await expect(dialog.getByRole('button', { name: 'Save' })).toBeDisabled()
  for (const wrong of ['', '1.5', '3651']) {
    await dialog.getByLabel('Days').fill(wrong)
    await dialog.getByLabel('Days').press('Enter')
    await expect(dialog.getByRole('button', { name: 'Save' })).toBeDisabled()
  }
  expect(app.sent).toBeUndefined()
  // Longer deletes nothing, so there is nothing to warn about.
  await dialog.getByLabel('Days').fill('120')
  await expect(dialog).not.toContainText('deleted')
  await dialog.getByLabel('Days').press('Enter')
  await expect(keep).toHaveText('120 days')
  await keep.click()
  await page.getByRole('option', { name: 'For good' }).click()
  await expect(keep).toHaveText('For good')
  await custom('45')
  await expect(dialog).toContainText('This affects 2 recordings right now.')
  await page.screenshot({ path: 'test-results/custom.png' })
  await dialog.getByRole('button', { name: 'Keep only 45 days' }).click()
  await expect(keep).toHaveText('45 days')
  expect(app.sent).toEqual({ keeping: { originals: 7, merged: 45 }, keepingBefore: { originals: 7, merged: 0 } })
})

test('adds a call app that is not in the list yet', async ({ page, app }) => {
  await page.getByRole('link', { name: 'Settings' }).click()
  await page.getByRole('button', { name: 'Add an app' }).click()
  await expect(page.getByRole('option')).toHaveText(['Zoom'])
  await page.getByRole('option', { name: 'Zoom' }).click()
  await page.getByRole('button', { name: 'Add', exact: true }).click()
  await expect(page.getByRole('switch', { name: 'Record Zoom calls' })).toBeChecked()
  expect(app.sent).toEqual({ id: 'us.zoom.xos', name: 'Zoom', automatic: true })
  await expect(page.getByRole('button', { name: 'Remove Zoom' })).toBeVisible()
})

test('shows what failed, tries it again, and checks recording only when asked', async ({ page, app }) => {
  await page.getByRole('link', { name: 'Status' }).click()
  await expect(page.getByText('The speech models are missing.')).toBeVisible()
  expect(app.asked).toEqual([])
  await page.getByRole('button', { name: /Try again: FaceTime call/ }).click()
  await expect(page.getByText('Waiting', { exact: true })).toBeVisible()
  await page.getByRole('button', { name: 'Check now' }).click()
  await expect(page.getByText('1 GB free.')).toBeVisible()
  await page.screenshot({ path: 'test-results/status.png' })
})

test('shows which model does what, and gets the optional one', async ({ page, app }) => {
  await page.getByRole('link', { name: 'Settings' }).click()
  await expect(page.getByText('Text during and after a call, 486 MB')).toBeVisible()
  // At its job, and in the list.
  await expect(page.getByText('Not downloaded')).toHaveCount(2)
  await expect(page.getByRole('button', { name: 'Download the needed models, 200 MB' })).toBeVisible()
  await expect(page.getByText('/Users/x/Library/Application Support/Aforesaid/models')).toBeVisible()
  await page.getByRole('button', { name: 'Show the models in Finder' }).click()
  await expect.poll(() => app.sent).toEqual({ folder: 'models' })
  const choice = page.getByRole('combobox', { name: 'The others’ words after a call' })
  await expect(choice).toHaveAccessibleDescription(/^GigaAM v4 for now/)
  const picture = async (name: string) => {
    await page.setViewportSize({ width: page.viewportSize()!.width, height: 1500 })
    await page.getByRole('region', { name: 'Models' }).screenshot({ path: `test-results/${name}.png` })
  }
  await picture('models')
  await choice.click()
  await expect(page.getByRole('option', { name: /^Parakeet Ultra/ })).toBeDisabled()
  await page.keyboard.press('Escape')
  const get = page.getByRole('button', { name: 'Download Parakeet Ultra' })
  await get.press('Enter')
  await expect(page.getByRole('status').filter({ hasText: 'Getting and checking' })).toBeVisible()
  await expect(page.getByText('40%')).toBeVisible()
  await expect(get).toBeFocused()  // and asking twice does nothing
  await expect(get).toHaveAttribute('aria-disabled', 'true')
  expect(app.sent).toEqual({ model: 'parakeet' })
  app.status = { ...app.status, work: { ...app.status.work, downloading: [], hasParakeet: true } }
  await expect(page.getByRole('button', { name: 'Remove Parakeet Ultra' })).toBeVisible()
  await expect(choice).toHaveAccessibleDescription(/^Parakeet Ultra if the live text/)
  await choice.click()
  await page.getByRole('option', { name: 'Parakeet Ultra' }).click()
  await expect(choice).toHaveText('Parakeet Ultra')
  expect(app.sent).toEqual({ speech: 'parakeet' })
  await page.getByRole('button', { name: 'Remove Parakeet Ultra' }).click()
  await expect(page.getByRole('button', { name: 'Download Parakeet Ultra' })).toBeVisible()
  await page.setViewportSize({ width: 320, height: 1500 })
  await picture('models-narrow')
  expect(await page.evaluate(() => document.documentElement.scrollWidth)).toBeLessThanOrEqual(320)
})

test('downloads the models from another address, and from Hugging Face again', async ({ page, app }) => {
  await page.getByRole('link', { name: 'Settings' }).click()
  const host = page.getByLabel('Download from', { exact: true })
  await expect(host).toHaveValue('')
  await expect(host).toHaveAttribute('placeholder', 'https://huggingface.co')
  const download = page.getByRole('button', { name: 'Download Parakeet Ultra' })
  await host.fill('https://a.example')
  await expect(download).toHaveAttribute('aria-disabled', 'true')
  app.approves = false
  await host.press('Enter')
  await expect(page.getByText('Nothing was changed.', { exact: true })).toBeVisible()
  expect(app.outside.splice(0)).toEqual([expect.stringContaining('409')])
  await expect(host).toHaveValue('https://a.example')
  app.approves = true
  await host.press('Enter')
  await expect.poll(() => app.sent).toEqual({ modelHost: 'https://a.example' })
  await expect(download).not.toHaveAttribute('aria-disabled')
  await page.getByRole('button', { name: 'Use Hugging Face' }).click()
  await page.getByRole('button', { name: 'Save' }).click()
  await expect.poll(() => app.sent).toEqual({ modelHost: '' })
  await expect(host).toHaveValue('')
  await expect(page.getByRole('button', { name: 'Use Hugging Face' })).toBeHidden()
})

test('makes a transcript again with a chosen model, and says who wrote it', async ({ page, app }) => {
  app.status = { ...app.status, work: { ...app.status.work, hasParakeet: true } }
  await page.reload()
  await page.getByRole('link', { name: /Teams call/ }).click()
  await page.getByRole('tab', { name: 'Info' }).click()
  await expect(page.getByText('Parakeet Ultra, because several people spoke')).toBeVisible()
  await page.getByRole('button', { name: 'More' }).click()
  await page.getByRole('menuitem', { name: 'Make transcript again' }).click()
  await page.getByRole('menuitem', { name: 'GigaAM v4' }).click()
  await expect.poll(() => app.sent).toEqual({ speech: 'gigaam' })
})

test('still shows the transcript when the sound is deleted', async ({ page, app }) => {
  app.recordings = app.recordings.map((r) => ({ ...r, audioDeletedAt: '2026-04-01T09:00:00Z' }))
  app.status = { ...app.status, changes: 2 }
  await page.reload()
  await page.getByRole('link', { name: /Teams call/ }).click()
  await expect(page.getByText('Good morning, can everybody hear me?').first()).toBeVisible()
  await expect(page.getByText('The sound was deleted on')).toBeVisible()
  await expect(page.getByRole('region', { name: 'Player' })).toBeHidden()
  expect(app.asked).toEqual([])
})

test('says which version this is', async ({ page }) => {
  await expect(page.getByRole('link', { name: 'Aforesaid', exact: true })).toBeVisible()
  await page.getByRole('button', { name: /^Aforesaid \d+\.\d+/ }).click()
  await expect(page.getByRole('dialog', { name: 'About Aforesaid' })).toContainText(/Version \d+\.\d+/)
  await page.screenshot({ path: 'test-results/about.png' })
})

test('takes the models from a folder that the app asks for', async ({ page, app }) => {
  await page.getByRole('link', { name: 'Settings' }).click()
  const add = page.getByRole('button', { name: 'Add from a Folder…' })
  await add.click()
  await expect(page.getByText('There are no models for Aforesaid in this folder.', { exact: true })).toBeVisible()
  expect(app.outside.splice(0)).toEqual([expect.stringContaining('409')])  // the refusal, and nothing else
  app.modelFolder = ['gigaam', 'speakers']
  await add.click()
  await expect(page.getByRole('status').filter({ hasText: 'Getting and checking' })).toBeVisible()
  await expect(add).toHaveAttribute('aria-disabled', 'true')
})
