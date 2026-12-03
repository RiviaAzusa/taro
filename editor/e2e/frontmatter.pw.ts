import { expect, test } from '@playwright/test'

test('Frontmatter 在正文画布内只读显示并随源码更新', async ({ page }) => {
  const markdown = '---\r\n# keep\r\ntitle: "Draft"\r\ncategory:\r\ntags: [one, two]\r\n---\r\n\r\n# Body'
  await page.goto(process.env.TARO_EDITOR_BASE_URL!)
  await page.waitForFunction(() => window.__taroEditor)
  await page.evaluate(markdown => window.__taroEditor.loadDocument({ markdown, docVersion: 43 }), markdown)

  const panel = page.locator('#frontmatter')
  for (const mode of ['wysiwyg', 'readonly'] as const) {
    await page.evaluate(mode => window.__taroEditor.setMode(mode), mode)
    await expect(panel.getByRole('rowheader')).toHaveText(['title', 'category', 'tags'])
    await expect(panel.getByRole('cell').nth(1)).toHaveText('—')
    await expect(panel.locator('.md-fm-pill')).toHaveText(['one', 'two'])
    await expect(panel.locator('details, button, input, textarea, [contenteditable]')).toHaveCount(0)
    await expect(panel).toHaveCSS('border-bottom-width', '0px')
  }
  expect(await page.evaluate(() => window.__taroEditor.getMarkdown())).toBe(markdown)
  await page.evaluate(() => window.__taroEditor.setMode('source'))
  await expect(panel).toBeHidden()
  const source = page.locator('#source')
  await source.fill(markdown.replace('Draft', 'Review'))
  await page.evaluate(() => window.__taroEditor.setMode('wysiwyg'))
  await expect(panel.getByRole('cell').first()).toHaveText('Review')
  expect(await page.evaluate(() => window.__taroEditor.getMarkdown())).toBe(markdown.replace('Draft', 'Review'))
})
