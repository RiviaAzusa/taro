import { expect, test } from '@playwright/test'

test('Frontmatter 在正文画布内只读显示并随源码更新', async ({ page }) => {
  const markdown = '---\r\n# keep\r\ntitle: "Draft"\r\ncategory:\r\ntags: [one, two]\r\n---\r\n\r\n# Body'
  await page.goto(process.env.TARO_EDITOR_BASE_URL!)
  await page.waitForFunction(() => window.__taroEditor)
  await page.evaluate(markdown => window.__taroEditor.loadDocument({ markdown, docVersion: 43, mode: 'wysiwyg' }), markdown)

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

test('源码键盘编辑保留混合换行并提交增删的末尾换行', async ({ page }) => {
  await page.goto(process.env.TARO_EDITOR_BASE_URL!)
  await page.waitForFunction(() => window.__taroEditor)
  const edit = async (markdown: string, keys: string[], expected: string) => {
    await page.evaluate(markdown => window.__taroEditor.loadDocument({ markdown, docVersion: 44, mode: 'source' }), markdown)
    const source = page.locator('#source')
    await source.focus()
    await source.evaluate(node => {
      const textarea = node as HTMLTextAreaElement
      textarea.setSelectionRange(textarea.value.length, textarea.value.length)
    })
    for (const key of keys) await page.keyboard.press(key)
    expect(await page.evaluate(() => window.__taroEditor.getState().dirty)).toBe(true)
    expect(await page.evaluate(() => window.__taroEditor.getMarkdown())).toBe(expected)
  }

  await edit('abc', ['Enter'], 'abc\n')
  await edit('abc\n', ['Backspace'], 'abc')
  await edit('a\r\nb\nc', ['Backspace', 'Shift+C'], 'a\r\nb\nC')
})
