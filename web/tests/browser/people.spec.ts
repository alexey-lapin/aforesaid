import { expect } from '@playwright/test'
import { origin, test } from './app'

test.beforeEach(async ({ page, app }) => {
  void app
  await page.goto(`${origin}/#code=good`)
})
test.afterEach(({ app }) => {
  expect(app.outside, 'errors, and requests that left this Mac').toEqual([])
})

test('names a speaker, and corrects the name', async ({ page, app }) => {
  await page.getByRole('link', { name: /Teams call/ }).click()
  await page.getByRole('article').getByRole('button', { name: 'Speaker 1', exact: true }).first().click()
  const dialog = page.getByRole('dialog', { name: 'Who is Speaker 1?' })
  await expect(dialog.getByRole('button', { name: 'Ann' })).toBeVisible()
  await dialog.getByLabel('Name').fill('Tom')
  await page.screenshot({ path: 'test-results/name.png' })
  await dialog.getByLabel('Name').press('Enter')
  await expect(page.getByRole('article').getByRole('button', { name: 'Tom', exact: true }).first()).toBeVisible()
  await expect(page.getByRole('list', { name: 'Highlights' }).getByRole('button', { name: 'Tom' })).toBeVisible()
  expect(app.sent).toEqual({ revision: 1, speaker: 's1', name: 'Tom' })
  await page.screenshot({ path: 'test-results/named.png' })

  await page.getByRole('article').getByRole('button', { name: 'Tom', exact: true }).first().click()
  const named = page.getByRole('dialog', { name: 'Tom' })
  // Enter alone must not decide between a new spelling and another person.
  await named.getByLabel('Name').fill('Tomas')
  await named.getByLabel('Name').press('Enter')
  await expect(named).toBeVisible()
  await page.waitForTimeout(500) // it fades in
  await page.screenshot({ path: 'test-results/rename.png' })
  await named.getByRole('button', { name: 'Someone else' }).click()
  await expect(page.getByRole('article').getByRole('button', { name: 'Tomas', exact: true }).first()).toBeVisible()
})

test('asks about a suggested name and never shows it as a fact', async ({ page, app }) => {
  await page.getByRole('link', { name: /Teams call/ }).click()
  await expect(page.getByRole('article').getByRole('button', { name: 'Speaker 2', exact: true }).first()).toBeVisible()
  await page.getByRole('article').getByRole('button', { name: 'Ann?' }).first().click()
  await page.getByRole('button', { name: 'Yes, Ann' }).click()
  await expect(page.getByRole('article').getByRole('button', { name: 'Ann', exact: true }).first()).toBeVisible()
  expect(app.sent).toEqual({ revision: 1, speaker: 's2', person: 'ann' })
  await page.getByRole('article').getByRole('button', { name: 'Ann', exact: true }).first().click()
  await page.getByRole('button', { name: 'Not Ann' }).click()
  await expect(page.getByRole('article').getByRole('button', { name: 'Speaker 2', exact: true }).first()).toBeVisible()
})

test('names a speaker during a call', async ({ page, app }) => {
  app.live = [{ id: 'remote-0', track: 'remote', state: 'done', lines: [{ id: 1, track: 'remote', speaker: 's1', start: 0, end: 2, text: 'Hello there.' }] }]
  await page.getByRole('button', { name: 'Record' }).click()
  await page.getByRole('link', { name: /Being recorded/ }).click()
  await page.getByRole('article').getByRole('button', { name: 'Speaker 1', exact: true }).click()
  await page.getByRole('dialog').getByLabel('Name').fill('Tom')
  await page.getByRole('button', { name: 'Save' }).click()
  await expect(page.getByRole('article').getByRole('button', { name: 'Tom', exact: true })).toBeVisible()
  expect(app.sent).toEqual({ speaker: 's1', name: 'Tom' })
})

test('changes, joins and forgets people', async ({ page, app }) => {
  await page.getByRole('link', { name: 'People' }).click()
  const people = page.getByRole('list', { name: 'People' })
  await expect(people.getByRole('link', { name: /FaceTime call/ })).toBeVisible()
  await page.screenshot({ path: 'test-results/people.png' })
  await page.getByRole('button', { name: 'Change Ann' }).click()
  await page.getByRole('menuitem', { name: 'Rename' }).click()
  await page.getByRole('dialog').getByLabel('Name').fill('Anna')
  await page.getByRole('button', { name: 'Save' }).click()
  await expect(people.getByText('Anna')).toBeVisible()
  await page.getByRole('button', { name: 'Change No name' }).click()
  await page.getByRole('menuitem', { name: 'Same person as…' }).click()
  await expect(page.getByRole('button', { name: 'Make them one' })).toBeDisabled()
  await page.getByRole('combobox', { name: 'Person' }).click()
  await page.getByRole('option', { name: 'Anna' }).click()
  await page.getByRole('button', { name: 'Make them one' }).click()
  await expect(people.getByText('No name')).toBeHidden()
  expect(app.sent).toEqual({ into: 'ann' })
  await page.getByRole('button', { name: 'Change Anna' }).click()
  await page.getByRole('menuitem', { name: 'Remove name' }).click()
  await expect(people.getByText('No name')).toBeVisible()
})

test('plays a few seconds of a voice', async ({ page, app }) => {
  await page.getByRole('link', { name: 'People' }).click()
  await expect(page.getByRole('button', { name: 'Hear No name' })).toBeDisabled()
  await page.getByRole('button', { name: 'Hear Ann' }).click()
  await expect(page.getByRole('button', { name: 'Stop' })).toBeVisible()
  await expect(page.getByRole('button', { name: 'Hear Ann' })).toBeVisible() // after one second
  expect(app.asked).toContain('POST recordings/long/listen')
})

test('names of another transcript are not shown', async ({ page, app }) => {
  // The names of transcript 2 arrive while transcript 1 is still on the page.
  app.speakers = { revision: 2, live: {}, transcript: { s1: { person: 'ann', name: 'Ann', source: 'confirmed' } } }
  await page.getByRole('link', { name: /Teams call/ }).click()
  await expect(page.getByRole('article').getByRole('button', { name: 'Speaker 1', exact: true }).first()).toBeVisible()
  await expect(page.getByRole('article').getByRole('button', { name: 'Ann' })).toHaveCount(0)
})

test('takes people to another Mac', async ({ page, app }) => {
  await page.getByRole('link', { name: 'People' }).click()
  await page.getByRole('button', { name: 'Another Mac' }).click()
  const saved = page.waitForEvent('download')
  await page.getByRole('menuitem', { name: 'Save names and voices' }).click()
  const file = await (await saved).path()
  const choose = async (from: Parameters<import('@playwright/test').FileChooser['setFiles']>[0]) => {
    await page.getByRole('button', { name: 'Another Mac' }).click()
    const chooser = page.waitForEvent('filechooser')
    await page.getByRole('menuitem', { name: 'Add from a file…' }).click()
    await (await chooser).setFiles(from)
  }
  await choose(file)
  await expect(page.getByRole('list', { name: 'People' }).getByText('Eve')).toBeVisible()
  expect(app.sent).toEqual({ version: 1, people: [{ id: 'ann', name: 'Ann', voices: [] }] })
  await choose({ name: 'x.json', mimeType: 'application/json', buffer: Buffer.from('no') })
  await expect(page.getByText('This is not a file with people from Aforesaid.', { exact: true })).toBeVisible()
})
