import { expect } from '@playwright/test'
import { origin, test } from './app'

test('a translation appears below its sentences and can be chosen for each recording', async ({ page, app }) => {
  await page.goto(`${origin}/recordings/long#code=good`)
  const text = page.getByLabel('Transcript')
  await expect(text).toContainText('Good morning, can everybody hear me?')
  await expect(page.getByLabel('Translation')).toHaveCount(0)

  app.translations = { revision: 1, live: {}, transcript: { 1: { to: 'ru', text: 'Доброе утро, всем слышно?' } }, left: 1, isWorking: true }
  await page.getByLabel('Translate into').click()
  await expect(page.getByRole('option', { name: 'German' })).toContainText('Needs a download by macOS')
  await page.getByRole('option', { name: 'Russian' }).click()
  await expect(page.getByLabel('Translation')).toHaveText(['Доброе утро, всем слышно?'])
  expect(app.sent).toEqual({ to: 'ru', isLive: false })

  // The rest comes by itself.
  app.translations = { ...app.translations, transcript: { ...app.translations.transcript, 2: { to: 'ru', text: 'Да, отлично.' } }, left: 0, isWorking: false }
  await expect(page.getByLabel('Translation')).toHaveText(['Доброе утро, всем слышно?', 'Да, отлично.'])
  expect(app.outside).toEqual([])
})

test('a translation of another text is not shown, and a reason is', async ({ page, app }) => {
  app.translations = { revision: 2, to: 'de', live: {}, transcript: { 1: { to: 'de', text: 'Falsch' } }, left: 3, isWorking: false, problem: 'macOS has not downloaded this language yet.' }
  await page.goto(`${origin}/recordings/long#code=good`)
  await expect(page.getByText('macOS has not downloaded this language yet.')).toBeVisible()
  await expect(page.getByLabel('Translation')).toHaveCount(0)
})

test('during a call the translation follows the words', async ({ page, app }) => {
  app.live = [{ id: 'r1', track: 'remote', state: 'done', lines: [{ id: 7, track: 'remote', speaker: 's1', start: 1, end: 2, text: 'The build is green.' }] }]
  app.spokenTranslations = { 7: { to: 'ru', text: 'Сборка зелёная.' } }
  await page.goto(`${origin}/#code=good`)
  await page.getByRole('button', { name: 'Record', exact: true }).click()
  await page.getByRole('link', { name: /Being recorded/ }).click()
  await expect(page.getByLabel('Translation')).toHaveText('Сборка зелёная.')
})

test('the language for new recordings is a setting', async ({ page, app }) => {
  await page.goto(`${origin}/settings#code=good`)
  await page.getByLabel('Translate new recordings').click()
  await page.getByRole('option', { name: 'Russian' }).click()
  await expect.poll(() => app.preferences.translateTo).toBe('ru')
})
