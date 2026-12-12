import { expect, test, type Page } from '@playwright/test'

async function load(page: Page, markdown: string) {
  await page.goto(process.env.TARO_EDITOR_BASE_URL!)
  await page.waitForFunction(() => window.__taroEditor)
  await page.evaluate(markdown => {
    window.__taroEditor.loadDocument({ markdown, docVersion: 1, mode: 'wysiwyg' })
  }, markdown)
}

async function paste(page: Page, text: string, html = '') {
  expect(await page.evaluate(({ text, html }) => {
    const data = new DataTransfer()
    data.setData('text/plain', text)
    if (html) data.setData('text/html', html)
    const event = new ClipboardEvent('paste', { bubbles: true, cancelable: true, clipboardData: data })
    document.activeElement!.dispatchEvent(event)
    return event.defaultPrevented
  }, { text, html })).toBe(true)
}

test('在虚拟文末解析粘贴的 Markdown，并用 Cmd+Z 整次撤销', async ({ page }) => {
  await load(page, 'Start\n\n---')
  await page.locator('.tiptap > p').click()
  const rule = (await page.locator('.tiptap hr').boundingBox())!
  await page.mouse.click(rule.x + 20, rule.y + rule.height + 50)
  await expect(page.locator('.taro-end-caret')).toHaveCount(1)

  await paste(page, '# Heading\n\n- [x] Task\n\n```js\nconst n = 1\n```',
    '<meta name="vscode-editor-data"><div><span># Heading</span></div>')
  await expect(page.locator('.tiptap h1')).toHaveText('Heading')
  await expect(page.locator('.tiptap li input[type=checkbox]')).toBeChecked()
  await expect(page.locator('.tiptap pre')).toHaveAttribute('data-code-language', 'js')

  await page.keyboard.press('Meta+z')
  await expect.poll(() => page.evaluate(() => window.__taroEditor.getMarkdown())).toBe('Start\n\n---')
})

test('富文本经清洗后保留语义，匹配样式按字面插入', async ({ page }) => {
  await load(page, '')
  await page.locator('.tiptap > p').click()
  await paste(page, '# fallback', '<!--StartFragment--><div><h2>Rich&nbsp;text</h2>' +
    '<p><span style="font-weight: 700">Bold</span> <u>plain</u><svg><text>discard</text></svg></p></div>')
  await expect(page.locator('.tiptap h2')).toHaveText('Rich text')
  await expect(page.locator('.tiptap strong')).toHaveText('Bold')
  await expect.poll(() => page.evaluate(() => window.__taroEditor.getMarkdown())).toBe('## Rich text\n\n**Bold** plain')
  await page.keyboard.press('Meta+z')

  await expect(page.locator('.tiptap > p')).toBeEmpty()
  expect(await page.evaluate(() => window.__taroEditor.pastePlainText('# literal\r\n**text**', 1))).toBe(true)
  await expect(page.locator('.tiptap > p')).toHaveText(['# literal', '**text**'])
  await expect(page.locator('.tiptap h1, .tiptap strong')).toHaveCount(0)
})

test('粘贴链接后继续键入时光标停在链接所在行', async ({ page }) => {
  await load(page, '')
  const paragraph = page.locator('.tiptap > p')
  await paragraph.click()
  await paste(page, 'first\nlink', '<p>first<br><a href="https://example.com">link</a><br></p>')
  await page.keyboard.type(' next')
  await expect(paragraph.locator('br')).toHaveCount(1)
  await expect(paragraph).toHaveText('firstlink next')
  await expect(paragraph.locator('a')).toHaveText('link')
})

test('表格向下进入虚拟文末后粘贴可整次撤销', async ({ page }) => {
  const markdown = '| A | B |\n| --- | --- |\n| C | D |'
  await load(page, markdown)
  await page.getByRole('cell', { name: 'C' }).click()
  await page.keyboard.press('ArrowDown')
  await expect(page.locator('.taro-end-caret')).toBeVisible()
  await paste(page, '# Heading')
  await expect(page.locator('.tiptap h1')).toHaveText('Heading')
  await page.evaluate(() => window.__taroEditor.execCommand('undo'))
  expect(await page.evaluate(() => window.__taroEditor.getMarkdown())).toBe(markdown)
  expect(await page.evaluate(() => window.__taroEditor.getState().dirty)).toBe(false)
})
