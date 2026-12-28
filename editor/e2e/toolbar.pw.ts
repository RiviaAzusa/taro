import { expect, test } from '@playwright/test'

const markdown = Array.from({ length: 50 }, (_, i) => `## Section ${i}\n\nText`).join('\n\n')

for (const mode of ['readonly', 'wysiwyg', 'source'] as const) {
  test(`工具栏下方保留首行和大纲跳转目标，滚动时正文下穿（${mode}）`, async ({ page }) => {
    await page.goto(process.env.TARO_EDITOR_BASE_URL!)
    await page.evaluate(({ markdown, mode }) => {
      const editor = window.__taroEditor
      editor.setZoom(1.25)
      editor.setToolbarInset(52)
      editor.loadDocument({ markdown, mode, docVersion: 1, showSourceLineNumbers: true })
    }, { markdown, mode })
    const heading = (i: number) => mode === 'source'
      ? page.locator('.source-gutter').getByText(String(i * 4 + 1), { exact: true })
      : page.locator('.tiptap h2').nth(i)
    const y = async (i: number) => (await heading(i).boundingBox())?.y ?? NaN
    await expect.poll(() => y(0)).toBeCloseTo(92, 0)
    await page.evaluate(() => window.__taroEditor.setToolbarInset(88))
    await expect.poll(() => y(0)).toBeCloseTo(128, 0)
    await page.evaluate(() => window.__taroEditor.scrollToHeading(8, 'instant'))
    await expect.poll(() => y(8)).toBeGreaterThanOrEqual(87)
    expect(await y(8)).toBeLessThan(132)
    await page.evaluate(mode => {
      if (mode === 'source') document.querySelector('#source')!.scrollTop += 70
      else window.scrollBy(0, 70)
    }, mode)
    await expect.poll(() => y(8)).toBeLessThan(88)
    expect(await page.evaluate(() => window.__taroEditor.getMarkdown())).toBe(markdown)
  })
}

test('源码键盘向上移动时，光标保持在工具栏下方', async ({ page }) => {
  await page.goto(process.env.TARO_EDITOR_BASE_URL!)
  await page.evaluate(markdown => {
    const editor = window.__taroEditor
    editor.setToolbarInset(88)
    editor.loadDocument({ markdown, mode: 'source', docVersion: 1, showSourceLineNumbers: true })
    document.querySelector<HTMLTextAreaElement>('#source')!.focus()
    editor.scrollToHeading(8, 'instant')
  }, markdown)
  for (let i = 0; i < 4; ++i) await page.keyboard.press('ArrowUp')
  const line = page.locator('.source-gutter > .is-active')
  await expect(line).toHaveText('29')
  await expect.poll(async () => (await line.boundingBox())?.y ?? NaN).toBeGreaterThanOrEqual(87)
})
