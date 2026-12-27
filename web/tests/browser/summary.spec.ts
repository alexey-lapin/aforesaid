import { expect } from '@playwright/test'
import { origin, test } from './app'

test.afterEach(({ app }) => {
  expect(app.outside, 'errors, and requests that left this Mac').toEqual([])
})

test('says who gets the text before a summary is written, and shows it', async ({ page, app }) => {
  await page.goto(`${origin}/recordings/long#code=good`)
  await page.getByRole('tab', { name: 'Summary' }).click()
  await expect(page.getByText('Choose in the settings which program writes summaries.')).toBeVisible()
  await page.getByRole('link', { name: 'in the settings' }).click()
  await page.getByLabel('Written by', { exact: true }).click()
  await expect(page.getByRole('option', { name: 'Codex (not found)' })).toBeDisabled()
  await page.getByRole('option', { name: 'Claude Code' }).click()
  await expect(page.getByText('Sends the text of a transcript to Anthropic.')).toBeVisible()

  await page.getByRole('link', { name: /Teams call/ }).click()
  await page.getByRole('tab', { name: 'Summary' }).click()
  await expect(page.getByText('sends it to Anthropic')).toBeVisible()
  await page.getByRole('button', { name: 'Write a summary' }).click()
  await expect(page.getByText('A summary is being written.')).toBeVisible()

  app.summary = { state: 'done', revision: 1, madeBy: 'Claude Code', text: 'All **good** [0:00:20].\n\n## Next steps\n- <b>Tom</b> checks it' }
  app.status = { ...app.status, changes: 2 }
  const text = page.getByRole('article', { name: 'Summary' })
  await expect(text).toContainText('<b>Tom</b> checks it')
  await expect(text.getByRole('heading', { name: 'Next steps' })).toBeVisible()
  await text.getByRole('button', { name: 'Play from 0:00:20' }).click()
  await expect(page.getByRole('button', { name: 'Pause playback' })).toBeVisible()
})

test('a failed summary keeps the old one, and an own command is only shown', async ({ page, app }) => {
  app.preferences.summary = { automatic: false, tool: 'command', command: 'llm -m local' }
  app.summary = { state: 'failed', problem: 'No more credits.', text: 'Old text.', revision: 0, madeBy: 'your command' }
  await page.goto(`${origin}/recordings/long#code=good`)
  await page.getByRole('tab', { name: 'Summary' }).click()
  await expect(page.getByText('No new summary: No more credits.')).toBeVisible()
  await expect(page.getByRole('article', { name: 'Summary' })).toHaveText('Old text.')
  await expect(page.getByText('There is a newer transcript since.')).toBeVisible()
  await page.goto(`${origin}/settings`)
  await expect(page.getByText('Runs: llm -m local')).toBeVisible()
  await page.getByLabel('What a summary should be like').fill('In Russian.')
  await page.getByLabel('What a summary should be like').blur()
  await expect.poll(() => app.sent).toEqual({ summary: { wishes: 'In Russian.' } })
})
