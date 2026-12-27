import { expect, test } from '@playwright/test'

test.skip(!process.env.AFORESAID_LIVE, 'needs a call, see test-live.sh')
test.setTimeout(60_000)

test('shows live text while it is spoken', async ({ page }) => {
  await page.goto(process.env.AFORESAID_PAGE!)
  await page.getByRole('link', { name: /Fake call/ }).click()
  await expect(page.getByText(/песков пустыни/i)).toBeVisible({ timeout: 30_000 })
  await expect(page.getByText('Being recorded')).toBeVisible()
  await expect(page.getByText(/light pollution/i)).toBeVisible({ timeout: 30_000 })
  await page.screenshot({ path: 'test-results/live-real.png' })
})
