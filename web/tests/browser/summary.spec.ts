import { expect } from '@playwright/test'
import { origin, test } from './app'

test.afterEach(({ app }) => {
  expect(app.outside, 'errors, and requests that left this computer').toEqual([])
})

test('a command is set with an example, once the app was told to allow it', async ({ page, app }) => {
  await page.goto(`${origin}/recordings/long#code=good`)
  await page.getByRole('tab', { name: 'Summary' }).click()
  await expect(page.getByText('Set the command that writes summaries in the settings.')).toBeVisible()
  await page.getByRole('link', { name: 'in the settings' }).click()
  const command = page.getByLabel('Command', { exact: true })
  await expect(page.getByRole('switch', { name: 'After every transcript' })).toBeHidden()
  await page.getByRole('button', { name: 'Examples' }).click()
  await page.getByRole('menuitem', { name: 'One Writer' }).click()
  await expect(command).toHaveValue('one --no-tools')
  expect(app.sent).toBeUndefined()
  app.approves = false
  await page.getByRole('button', { name: 'Save' }).click()
  await expect(page.getByText('Nothing was changed.').first()).toBeVisible()
  await expect(command).toHaveValue('one --no-tools') // for another try
  expect(app.outside.splice(0)).toEqual([expect.stringContaining('409')]) // the refusal, and nothing else
  app.approves = true
  await command.press('Enter')
  await expect(page.getByRole('switch', { name: 'After every transcript' })).not.toBeChecked()
  await expect(page.getByRole('button', { name: 'Save' })).toBeHidden()
  expect(app.sent).toEqual({ summary: { command: 'one --no-tools', commandBefore: '' } })

  await page.getByRole('link', { name: /Teams call/ }).click()
  await page.getByRole('tab', { name: 'Summary' }).click()
  await expect(page.getByText('Your command gets the text of this transcript and may send it to its provider: one --no-tools')).toBeVisible()
  await page.getByRole('button', { name: 'Write a summary' }).click()
  await expect(page.getByText('A summary is being written.')).toBeVisible()
  expect(app.sent).toEqual({ command: 'one --no-tools' })

  app.summary = { state: 'done', revision: 1, madeBy: 'one', text: 'All **good** [0:00:20].\n\n## Next steps\n- <b>Tom</b> checks it' }
  app.status = { ...app.status, changes: 2 }
  const text = page.getByRole('article', { name: 'Summary' })
  await expect(text).toContainText('<b>Tom</b> checks it')
  await expect(text.getByRole('heading', { name: 'Next steps' })).toBeVisible()
  await text.getByRole('button', { name: 'Play from 0:00:20' }).click()
  await expect(page.getByRole('button', { name: 'Pause playback' })).toBeVisible()
})

test('a failed summary keeps the old one, and the instructions can be changed', async ({ page, app }) => {
  app.preferences.summary = { automatic: false, command: 'llm -m local' }
  app.summary = { state: 'failed', problem: 'No more credits.', text: 'Old text.', revision: 0, madeBy: 'your command' }
  await page.goto(`${origin}/recordings/long#code=good`)
  await page.getByRole('tab', { name: 'Summary' }).click()
  await expect(page.getByText('No new summary: No more credits.')).toBeVisible()
  await expect(page.getByRole('article', { name: 'Summary' })).toHaveText('Old text.')
  await expect(page.getByText('There is a newer transcript since.')).toBeVisible()
  await page.goto(`${origin}/settings`)
  const instructions = page.getByLabel('Instructions', { exact: true })
  await expect(instructions).toHaveValue('Begin with a short summary.')
  await instructions.fill('In Russian.')
  await page.getByRole('button', { name: 'Cancel' }).click()
  await expect(instructions).toHaveValue('Begin with a short summary.')
  await instructions.fill('Half a tho')
  await page.getByRole('link', { name: 'Status' }).click()
  await page.getByRole('link', { name: 'Settings' }).click()
  await expect(instructions).toHaveValue('Half a tho') // not lost
  await instructions.fill('Begin with a short summary.')
  await expect(page.getByRole('button', { name: 'Save' })).toBeHidden()
  await instructions.fill('In Russian.')
  await page.getByRole('button', { name: 'Save' }).click()
  await expect.poll(() => app.sent).toEqual({ summary: { instructions: 'In Russian.' } })
  await page.getByRole('button', { name: 'Use the standard text' }).click()
  await expect(instructions).toHaveValue('Begin with a short summary.')
  await page.getByRole('button', { name: 'Save' }).click()
  await expect.poll(() => app.sent).toEqual({ summary: { instructions: 'Begin with a short summary.' } })
  await page.getByRole('region', { name: 'Summaries' }).screenshot({ path: 'test-results/summaries.png' })
})

test('a draft never replaces a command that was not on the screen', async ({ page, app }) => {
  app.preferences.summary = { automatic: false, command: 'first' }
  await page.goto(`${origin}/settings#code=good`)
  const command = page.getByLabel('Command', { exact: true }), save = page.getByRole('button', { name: 'Save' })
  await command.fill('')
  app.preferences.summary = { automatic: false, command: 'second' }
  await page.getByRole('link', { name: 'Status' }).click()
  await page.getByRole('link', { name: 'Settings' }).click()
  await expect(page.getByText('Now it is: second')).toBeVisible()
  await expect(save).toBeHidden()
  await command.press('Enter')
  expect(app.sent).toBeUndefined()
  await page.getByRole('button', { name: 'Go on with mine' }).click()
  await save.click()
  await expect.poll(() => app.sent).toEqual({ summary: { command: '', commandBefore: 'second' } })
})

test('a command that waits for an answer cannot be edited, also after looking at another page', async ({ page, app }) => {
  let answer = () => {}
  app.answered = new Promise((done) => { answer = done })
  await page.goto(`${origin}/settings#code=good`)
  const command = page.getByLabel('Command', { exact: true })
  await command.fill('mine')
  await command.press('Enter')
  await expect(command).toBeDisabled()
  await page.getByRole('link', { name: 'Status' }).click()
  await page.getByRole('link', { name: 'Settings' }).click()
  await expect(command).toBeDisabled()
  await expect(command).toHaveValue('mine')
  answer()
  await expect(command).toBeEnabled()
  await expect(page.getByRole('switch', { name: 'After every transcript' })).toBeEnabled()
})

test('a summary can name recordings, until the reader does', async ({ page, app }) => {
  app.preferences.summary = { automatic: false, command: 'llm -m local' }
  await page.goto(`${origin}/settings#code=good`)
  await expect(page.getByLabel('Title rules', { exact: true })).toBeHidden()
  await page.getByRole('switch', { name: 'Title from the summary' }).click()
  await expect.poll(() => app.sent).toEqual({ summary: { title: true } })
  const rules = page.getByLabel('Title rules', { exact: true })
  await rules.fill('Calls at ten are called Daily and the date.')
  await rules.scrollIntoViewIfNeeded()
  await page.screenshot({ path: 'test-results/titles.png' })
  await page.getByRole('button', { name: 'Save' }).click()
  await expect.poll(() => app.sent).toEqual({ summary: { titleRules: 'Calls at ten are called Daily and the date.' } })

  await page.getByRole('link', { name: /Teams call/ }).click()
  await page.getByRole('tab', { name: 'Summary' }).click()
  await expect(page.getByRole('button', { name: 'Write a summary' })).toBeVisible()
  await expect(page.getByText('It also gives this recording a new title.')).toBeHidden()
  app.recordings = app.recordings.map((r) => ({ ...r, titleFrom: 'summary' }))
  app.status = { ...app.status, changes: 2 }
  await expect(page.getByText('It also gives this recording a new title.')).toBeVisible()
  await page.getByRole('tab', { name: 'Info' }).click()
  await page.getByRole('button', { name: 'Keep title' }).click()
  await expect.poll(() => app.sent).toEqual({ title: 'Teams call', titleBefore: 'Teams call' })
})
