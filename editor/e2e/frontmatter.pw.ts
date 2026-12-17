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

test('property and parse error jumps respect the live revision and preserve source bytes', async ({ page }) => {
  await page.goto(process.env.TARO_EDITOR_BASE_URL!)
  await page.waitForFunction(() => window.__taroEditor)
  for (const [markdown, key, expected] of [
    ['---\r\nfirst: one\r\n标题: 二\r\n---\r\n正文', '标题', '标题: 二'],
    ['+++\nfirst = 1\nsecond = 2\n+++\n', 'second', 'second = 2'],
    ['---\nfirst: one\nbad: ]\n---\n正文', null, 'bad: ]'],
  ] as const) {
    const result = await page.evaluate(({ markdown, key }) => {
      const editor = window.__taroEditor
      editor.loadDocument({ markdown, mode: 'readonly', docVersion: 101 })
      const revision = editor.getDocumentDetails().contentRevision
      const stale = editor.locateProperty(key, 101, revision + 1)
      const jumped = editor.locateProperty(key, 101, revision)
      const source = document.querySelector<HTMLTextAreaElement>('#source')!
      return { stale, jumped, selected: source.value.slice(source.selectionStart, source.selectionEnd),
        markdown: editor.getMarkdown(), dirty: editor.getState().dirty }
    }, { markdown, key })
    expect(result).toEqual({ stale: false, jumped: true, selected: expected, markdown, dirty: false })
  }
})
