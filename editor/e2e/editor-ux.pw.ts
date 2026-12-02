import { expect, test, type Page } from '@playwright/test'

async function openMarkdown(page: Page, markdown: string, mode: 'wysiwyg' | 'source' = 'wysiwyg') {
  const baseURL = process.env.TARO_EDITOR_BASE_URL
  if (!baseURL) throw new Error('Vite preview URL is unavailable')
  await page.goto(baseURL)
  await page.waitForFunction(() => Boolean(window.__taroEditor))
  await page.evaluate(({ markdown, mode }) => {
    window.__taroEditor.loadDocument({ markdown, mode, docVersion: 2 })
  }, { markdown, mode })
}

async function expectClean(page: Page, markdown: string) {
  expect(await page.evaluate(() => ({
    markdown: window.__taroEditor.getMarkdown(),
    dirty: window.__taroEditor.getState().dirty,
  }))).toEqual({ markdown, dirty: false })
}

async function clickBelowLastBlock(page: Page) {
  const lastBlock = await page.locator('.tiptap > :last-child').boundingBox()
  if (!lastBlock) throw new Error('Last document block is unavailable')
  await page.mouse.click(lastBlock.x + lastBlock.width / 2, lastBlock.y + lastBlock.height + 28)
}

test('切换编辑模式保留选区与视口，原样保留 BOM、CRLF 和 Markdown 标记', async ({ page }) => {
  const paragraphs = Array.from({ length: 100 }, (_, index) =>
    `Paragraph ${index}: **unique phrase ${index}** and trailing text.`)
  const markdown = '\uFEFF---\r\ntitle: Example\r\n---\r\n\r\n' + paragraphs.join('\r\n\r\n') + '\r\n'
  await openMarkdown(page, markdown)
  const phrase = 'unique phrase 64'
  const body = page.locator('.tiptap')
  await page.getByText(phrase, { exact: true }).click()
  await page.evaluate(phrase => {
    const text = [...document.querySelectorAll('.tiptap strong')].find(node => node.textContent === phrase)!.firstChild!
    document.getSelection()!.setBaseAndExtent(text, 0, text, phrase.length)
  }, phrase)
  const source = page.locator('#source')
  for (let attempt = 0; attempt < 2; attempt += 1) {
    await expect.poll(() => page.evaluate(() => window.__taroEditor.getState().selectionText)).toBe(phrase)
    await page.evaluate(() => window.__taroEditor.setMode('source'))
    await expect(source).toBeFocused()
    const sourcePosition = await source.evaluate((node: HTMLTextAreaElement) => ({
      selected: node.value.slice(node.selectionStart, node.selectionEnd),
      offset: node.selectionStart,
      top: node.scrollTop,
    }))
    expect(sourcePosition.selected).toBe(phrase)
    expect(sourcePosition.offset).toBe(markdown.replaceAll('\r\n', '\n').indexOf(phrase))
    expect(sourcePosition.top).toBeGreaterThan(1500)
    await expectClean(page, markdown)

    await page.evaluate(() => window.__taroEditor.setMode('wysiwyg'))
    await expect(body).toBeFocused()
    await expect(page.getByText(phrase, { exact: true })).toBeInViewport()
    expect(await page.evaluate(() => window.__taroEditor.getState().selectionText)).toBe(phrase)
    await expectClean(page, markdown)
  }

  await page.evaluate(() => window.__taroEditor.setMode('source'))
  await source.evaluate((node: HTMLTextAreaElement) => {
    const next = node.value.indexOf('unique phrase 65')
    node.setSelectionRange(next, next + 'unique phrase 65'.length)
  })
  await page.keyboard.insertText('Revised paragraph')
  await page.evaluate(() => window.__taroEditor.setMode('wysiwyg'))
  await expect(page.getByText('Revised paragraph', { exact: true })).toBeInViewport()
  await page.keyboard.insertText('!')
  await expect(page.getByText('Revised paragraph!', { exact: true })).toBeVisible()
})

test('点击文末段落下的空白将光标移到段末，readonly 保持只读', async ({ page }) => {
  const markdown = 'First paragraph\n\nLast paragraph'
  await openMarkdown(page, markdown)
  await clickBelowLastBlock(page)
  await expect(page.locator('.tiptap')).toBeFocused()
  await expectClean(page, markdown)
  await page.keyboard.insertText(' finishes here')
  await expect(page.locator('.tiptap > p').last()).toHaveText('Last paragraph finishes here')

  await page.evaluate(() => window.__taroEditor.setMode('readonly'))
  await clickBelowLastBlock(page)
  await page.keyboard.insertText(' ignored')
  await expect(page.locator('.tiptap')).toHaveAttribute('contenteditable', 'false')
  await expect(page.locator('.tiptap > p').last()).toHaveText('Last paragraph finishes here')
})

for (const [name, markdown, key] of [
  ['代码块', '```\nconsole.log(1)\n```', 'text'],
  ['分割线', 'Text before divider\n\n---', 'Enter'],
  ['表格', '| Name | Value |\n| --- | --- |\n| One | Two |', 'text'],
] as const) {
  test(`点击${name}后的空白仅移动光标，输入后新增段落`, async ({ page }) => {
    await openMarkdown(page, markdown)
    await clickBelowLastBlock(page)
    await expect(page.locator('.tiptap')).toBeFocused()
    await expect(page.locator('.tiptap > .ProseMirror-gapcursor')).toBeVisible()
    await expectClean(page, markdown)
    if (key === 'Enter') {
      await page.keyboard.press('Enter')
      await expect(page.locator('.tiptap > p').last()).toHaveText('')
    }
    await page.keyboard.insertText('After the block')
    await expect(page.locator('.tiptap > p').last()).toHaveText('After the block')
    expect(await page.evaluate(() => window.__taroEditor.getState().dirty)).toBe(true)
    expect(await page.evaluate(() => window.__taroEditor.execCommand('undo'))).toBe(true)
    await expectClean(page, markdown)
  })
}

test('源码区下方和画布空白可以聚焦并继续输入', async ({ page }) => {
  await openMarkdown(page, 'First line\nLast line', 'source')
  const source = page.locator('#source')
  const bounds = await source.boundingBox()
  if (!bounds) throw new Error('Source field is unavailable')
  await page.mouse.click(bounds.x + bounds.width / 2, bounds.y + bounds.height + 20)
  await expect(source).toBeFocused()
  await expectClean(page, 'First line\nLast line')
  await page.keyboard.insertText(' ends here')
  await expect(source).toHaveValue('First line\nLast line ends here')
  await source.evaluate((node: HTMLTextAreaElement) => {
    node.setSelectionRange(0, 0)
    node.blur()
  })
  await page.mouse.click(bounds.x - 20, bounds.y + 10)
  await expect(source).toBeFocused()
  await page.keyboard.insertText('.')
  await expect(source).toHaveValue('First line\nLast line ends here.')
})

test('源码大纲与查找按软换行后的视觉行定位', async ({ page }) => {
  const tail = Array.from({ length: 90 }, (_, index) => `tail ${index}`).join('\n')
  const markdown = '# First\n\n' + 'long repeated text '.repeat(400) + '\n\n## Wrapped heading\n\n' + tail
  await openMarkdown(page, markdown, 'source')
  const source = page.locator('#source')
  const dimensions = async () => source.evaluate((node: HTMLTextAreaElement) => ({
    top: node.scrollTop,
    expected: node.scrollHeight - 92 * Number.parseFloat(getComputedStyle(node).lineHeight),
    height: node.clientHeight,
  }))
  const verifyPosition = async () => {
    expect(await page.evaluate(() => window.__taroEditor.moveHeading(false))).toBe(true)
    const heading = await dimensions()
    expect(heading.top).toBeGreaterThan(1500)
    expect(Math.abs(heading.top - heading.expected)).toBeLessThan(3)
    await page.evaluate(() => window.dispatchEvent(new WheelEvent('wheel')))
    expect(await page.evaluate(() => window.__taroEditor.getActiveHeading())).toBe(1)

    await source.evaluate((node: HTMLTextAreaElement) => { node.scrollTop -= 25 })
    expect(await page.evaluate(() => window.__taroEditor.getActiveHeading())).toBe(0)
    expect(await page.evaluate(() => window.__taroEditor.find('Wrapped heading'))).toEqual({ activeIndex: 0, total: 1 })
    const match = await dimensions()
    expect(Math.abs(match.top - (match.expected - match.height / 3))).toBeLessThan(3)
  }
  await verifyPosition()
  await page.setViewportSize({ width: 640, height: 780 })
  await page.evaluate(() => window.__taroEditor.setZoom(1.25))
  await source.evaluate((node: HTMLTextAreaElement) => { node.scrollTop = 0 })
  await verifyPosition()
  await expectClean(page, markdown)
})

test('桥接同步中英文，包括重建编辑器后的无语言代码块', async ({ page }) => {
  const markdown = '---\ntitle: [\n---\n\n```\nexample\n```'
  await openMarkdown(page, markdown)
  const codeLanguage = page.locator('[data-code-language-trigger]')
  await expect(page.locator('html')).toHaveAttribute('lang', 'en')
  await expect(page.getByRole('textbox', { name: 'Markdown editor' })).toBeVisible()
  await expect(page.getByRole('rowheader', { name: 'Parse Error' })).toBeVisible()
  await expect(codeLanguage).toHaveAttribute('aria-label', 'Set code language')
  await expect(codeLanguage).toHaveText('Plain Text')

  await page.evaluate(() => window.__taroEditor.setLanguage('zh-Hans'))
  await expect(page.locator('html')).toHaveAttribute('lang', 'zh-CN')
  await expect(page.getByRole('textbox', { name: 'Markdown 编辑器' })).toBeVisible()
  await expect(page.getByRole('rowheader', { name: '解析错误' })).toBeVisible()
  await expect(codeLanguage).toHaveAttribute('aria-label', '设置代码语言')

  await page.evaluate(() => window.__taroEditor.setMode('source'))
  const source = page.getByRole('textbox', { name: 'Markdown 源码' })
  await expect(source).toBeFocused()
  await source.fill(markdown.replace('example', 'updated'))
  await page.evaluate(() => window.__taroEditor.setMode('wysiwyg'))
  await expect(codeLanguage).toHaveAttribute('aria-label', '设置代码语言')
  await page.evaluate(() => window.__taroEditor.setLanguage('en-US'))
  await expect(page.getByRole('rowheader', { name: 'Parse Error' })).toBeVisible()
  await page.evaluate(() => window.__taroEditor.setMode('source'))
  await expect(page.getByRole('textbox', { name: 'Markdown source' })).toBeFocused()
})
