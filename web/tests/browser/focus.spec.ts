import { expect } from '@playwright/test'
import { origin, test } from './app'

/** How much of the glow around the focused field is cut off by something it lies in, in pixels. */
function cut(field: Element): string[] {
  const style = getComputedStyle(field), box = field.getBoundingClientRect()
  const glow = parseFloat(style.outlineWidth) + parseFloat(style.outlineOffset)
  if (!(glow > 0) || style.outlineStyle === 'none') return ['it has no glow']
  const out: string[] = []
  for (let a = field.parentElement; a && a !== document.body; a = a.parentElement) {
    const { overflowX, overflowY } = getComputedStyle(a), around = a.getBoundingClientRect()
    const left = around.left + a.clientLeft, top = around.top + a.clientTop
    const missing = [
      ...(overflowX === 'visible' ? [] : [left - (box.left - glow), box.right + glow - (left + a.clientWidth)]),
      ...(overflowY === 'visible' ? [] : [top - (box.top - glow), box.bottom + glow - (top + a.clientHeight)])
    ]
    if (Math.max(0, ...missing) > 0.5) out.push(`${a.tagName}.${a.className}`)
  }
  return out
}

test('nothing cuts off the glow around a field', async ({ page, app }) => {
  void app
  await page.goto(`${origin}/recordings/long#code=good`)
  const search = page.getByRole('searchbox')
  await search.focus()
  expect(await search.evaluate(cut)).toEqual([])
  await page.getByRole('button', { name: 'Teams call', exact: true }).click()
  expect(await page.getByRole('textbox', { name: 'Title' }).evaluate(cut)).toEqual([])
  await page.keyboard.press('Escape')
  for (const name of ['Settings', 'People', 'Status']) {
    await page.getByRole('link', { name, exact: true }).click()
    await page.waitForTimeout(200)
    for (const field of await page.locator('main, [id^=dashboard-panel]').locator('input:visible, textarea:visible, [role=combobox]:visible').all()) {
      await field.focus()
      expect(await field.evaluate(cut), name).toEqual([])
    }
  }
})
