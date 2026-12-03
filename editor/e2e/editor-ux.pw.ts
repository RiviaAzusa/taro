import { mkdir } from 'node:fs/promises'
import { resolve } from 'node:path'
import { fileURLToPath } from 'node:url'
import { expect, test, type Page } from '@playwright/test'

const snapshotDir = resolve(process.env.TARO_EDITOR_SNAPSHOT_DIR
  ?? fileURLToPath(new URL('../../build/editor-snapshots', import.meta.url)))

async function screenshot(page: Page, name: string) {
  await mkdir(snapshotDir, { recursive: true })
  await page.screenshot({ path: resolve(snapshotDir, `${name}.png`), animations: 'disabled' })
}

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

async function clickBelowLastBlock(page: Page, far = false) {
  const lastBlock = await page.locator('.tiptap > :not(.taro-end-caret)').last().boundingBox()
  if (!lastBlock) throw new Error('Last document block is unavailable')
  const bottom = lastBlock.y + lastBlock.height
  const y = far ? (bottom + page.viewportSize()!.height) / 2 : bottom + 28
  await page.mouse.click(lastBlock.x + lastBlock.width / 2, y)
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

const endCases = [
  ['普通段落', 'First paragraph\n\nLast paragraph', 'insertText'],
  ['列表', '- One\n- Two', 'paste'],
  ['代码块', '```\nconsole.log(1)\n```', 'insertText'],
  ['分割线', 'Text before divider\n\n---', 'Enter'],
  ['表格', '| Name | Value |\n| --- | --- |\n| One | Two |', 'composition'],
  ['引用', '> Last quote', 'insertText'],
  ['标题', '## Last heading', 'insertText'],
] as const

for (const [name, markdown, input] of endCases) {
  test(`点击${name}后的空白显示竖线光标，输入新段落可一次撤销`, async ({ page }) => {
    await openMarkdown(page, markdown)
    const editor = page.locator('.tiptap')
    const caret = editor.locator('> .taro-end-caret')
    const lastBlock = editor.locator('> :not(.taro-end-caret)').last()
    await clickBelowLastBlock(page, name === '普通段落')
    await expect(editor).toBeFocused()
    await expect(editor.locator('.ProseMirror-gapcursor')).toHaveCount(0)
    await expect(caret).toBeVisible()
    expect(await caret.locator('span').evaluate(node => {
      const style = getComputedStyle(node, '::before')
      return {
        width: style.width,
        blinking: style.animationName === 'taro-caret-blink',
        nativeInsertionPoint: node.contains(document.getSelection()?.anchorNode ?? null),
      }
    })).toEqual({ width: '1px', blinking: true, nativeInsertionPoint: true })
    const lastBounds = (await lastBlock.boundingBox())!
    const caretBounds = (await caret.boundingBox())!
    expect(caretBounds.y).toBeGreaterThan(lastBounds.y + lastBounds.height)
    expect(caretBounds.x).toBeCloseTo(lastBounds.x)
    await expectClean(page, markdown)

    if (name === '普通段落') {
      await screenshot(page, 'issue-66-end-caret')
    }
    if (name === '普通段落' || name === '分割线') {
      const previousText = editor.locator('> p:not(.taro-end-caret)').last()
      for (const key of ['Backspace', 'ArrowUp']) {
        await page.keyboard.press(key)
        await expect(caret).toHaveCount(0)
        expect(await previousText.evaluate(node => {
          const selection = document.getSelection()!
          return selection.anchorNode === node.lastChild && selection.anchorOffset === node.textContent!.length
        })).toBe(true)
        await expectClean(page, markdown)
        await clickBelowLastBlock(page, true)
        await expect(caret).toBeVisible()
      }
    }

    let content = 'After the block'
    if (input === 'Enter') {
      await page.keyboard.press('Enter')
      await expect(editor.locator('> p').last()).toHaveText('')
      expect(await page.evaluate(() => window.__taroEditor.getState().dirty)).toBe(true)
    } else if (input === 'paste') {
      await editor.evaluate((node, text) => {
        const clipboardData = new DataTransfer()
        clipboardData.setData('text/plain', text)
        node.dispatchEvent(new ClipboardEvent('paste', { bubbles: true, cancelable: true, clipboardData }))
      }, content)
    } else if (input === 'composition') {
      content = '你好'
      await editor.evaluate((node, text) => {
        node.dispatchEvent(new CompositionEvent('compositionstart', { bubbles: true }))
        const paragraph = node.lastElementChild!
        const preedit = document.createTextNode('ni hao')
        paragraph.prepend(preedit)
        document.getSelection()!.collapse(preedit, preedit.length)
        node.dispatchEvent(new CompositionEvent('compositionupdate', { bubbles: true, data: preedit.data }))
        preedit.data = text
        document.getSelection()!.collapse(preedit, text.length)
        node.dispatchEvent(new CompositionEvent('compositionend', { bubbles: true, data: text }))
      }, content)
    } else {
      await page.keyboard.insertText(content)
    }
    await expect(caret).toHaveCount(0)
    await expect(editor.locator('> :last-child')).toHaveText(input === 'Enter' ? '' : content)
    expect(await page.evaluate(() => window.__taroEditor.getState().dirty)).toBe(true)
    await page.keyboard.press(process.platform === 'darwin' ? 'Meta+z' : 'Control+z')
    await expectClean(page, markdown)
  })
}

test('点击空段落下方复用原段落，readonly 点击空白保持只读', async ({ page }) => {
  await openMarkdown(page, '')
  const editor = page.locator('.tiptap')
  await clickBelowLastBlock(page, true)
  await expect(editor).toBeFocused()
  await expect(editor.locator('> p')).toHaveCount(1)
  await expect(editor.locator('.taro-end-caret, .ProseMirror-gapcursor')).toHaveCount(0)
  await expectClean(page, '')
  await page.keyboard.insertText('First line')
  await expect(editor.locator('> p')).toHaveCount(1)
  await expect(editor.locator('> p')).toHaveText('First line')

  await page.evaluate(() => window.__taroEditor.loadDocument({
    markdown: 'Read only', mode: 'readonly', docVersion: 3,
  }))
  await clickBelowLastBlock(page, true)
  await expect(editor).not.toBeFocused()
  await expect(editor).toHaveAttribute('contenteditable', 'false')
  await expectClean(page, 'Read only')
})

test('取消文末组字后回到干净的虚拟空行，可以继续输入替换文字', async ({ page }) => {
  const markdown = 'Last paragraph\r\n'
  await openMarkdown(page, markdown)
  await clickBelowLastBlock(page)
  const editor = page.locator('.tiptap')
  await editor.evaluate(node => {
    node.dispatchEvent(new CompositionEvent('compositionstart', { bubbles: true }))
    const paragraph = node.lastElementChild!
    const preedit = document.createTextNode('ni')
    paragraph.prepend(preedit)
    document.getSelection()!.collapse(preedit, preedit.length)
    node.dispatchEvent(new CompositionEvent('compositionupdate', { bubbles: true, data: preedit.data }))
  })
  await expect(editor.locator('> p').last()).toHaveText('ni')
  await editor.evaluate(node => {
    const paragraph = node.lastElementChild!
    paragraph.firstChild!.remove()
    document.getSelection()!.collapse(paragraph, 0)
    node.dispatchEvent(new CompositionEvent('compositionend', { bubbles: true, data: '' }))
  })
  const caret = editor.locator('.taro-end-caret')
  await expect(caret).toBeVisible()
  await expectClean(page, markdown)
  expect(await page.evaluate(() => window.__taroEditor.execCommand('undo'))).toBe(false)

  await editor.evaluate(node => {
    const dataTransfer = new DataTransfer()
    dataTransfer.setData('text/plain', '你好')
    const event = new InputEvent('beforeinput', {
      inputType: 'insertReplacementText', bubbles: true, cancelable: true,
    })
    Object.defineProperty(event, 'dataTransfer', { value: dataTransfer })
    node.dispatchEvent(event)
  })
  await expect(caret).toHaveCount(0)
  await expect(editor.locator('> p').last()).toHaveText('你好')
})

test('无语言代码标签位于复制按钮左侧并避开短行和长行', async ({ page }) => {
  const longLine = 'const value = ' + '1234567890'.repeat(30)
  await openMarkdown(page, ['```', 'short()', '```', '', '```', longLine, '```'].join('\n'))
  const blocks = page.locator('.tiptap pre')
  for (const [index, line] of ['short()', longLine].entries()) {
    const block = blocks.nth(index)
    const label = block.locator('.code-language')
    await block.hover()
    await expect(label).toHaveCSS('opacity', '1')
    const geometry = await label.evaluate(node => {
      const pre = node.closest('pre')!
      const code = pre.querySelector('code')!
      const rect = node.getBoundingClientRect()
      const button = pre.querySelector('.code-copy')!.getBoundingClientRect()
      const range = document.createRange()
      range.selectNodeContents(code)
      const text = range.getBoundingClientRect()
      const preRect = pre.getBoundingClientRect()
      return {
        right: preRect.right - button.right,
        top: rect.top - preRect.top,
        gap: button.left - rect.right,
        separated: Math.max(rect.bottom, button.bottom) <= text.top,
        overflow: code.scrollWidth > code.clientWidth,
      }
    })
    expect(geometry.right).toBeGreaterThanOrEqual(7)
    expect(geometry.right).toBeLessThanOrEqual(10)
    expect(geometry.top).toBeGreaterThanOrEqual(3)
    expect(geometry.top).toBeLessThanOrEqual(7)
    expect(geometry.gap).toBeGreaterThanOrEqual(4)
    expect(geometry.separated).toBe(true)
    expect(geometry.overflow).toBe(line === longLine)

    const background = await label.evaluate(node => getComputedStyle(node).backgroundColor)
    await label.hover()
    await expect.poll(() => label.evaluate(node => getComputedStyle(node).backgroundColor)).not.toBe(background)
  }
  await screenshot(page, 'issue-66-plain-text')
  await page.evaluate(() => window.__taroEditor.setMode('readonly'))
  await blocks.last().hover()
  await expect(blocks.last().locator('.code-language')).toBeHidden()
  await expect(blocks.last().locator('.code-copy')).toHaveCSS('opacity', '1')
})

for (const [name, markdown, selector, after] of [
  ['段落', 'ni h', '.tiptap > p', '.tiptap > p:nth-child(2)'],
  ['列表', '- ni h', '.tiptap li > p', '.tiptap li:nth-child(2) > p'],
  ['标题', '## ni h', '.tiptap h2', '.tiptap > p'],
  ['代码块', '```\nni h\n```', '.tiptap pre code', '.tiptap pre code'],
  ['表格', '| ni h | Next |\n| --- | --- |\n| One | Two |', '.tiptap th:first-child p', '.tiptap th:nth-child(2) p'],
] as const) {
  test(`${name}只拦截 IME 确认键，紧接的普通 Enter 正常执行`, async ({ page }) => {
    await openMarkdown(page, markdown)
    const text = page.locator(selector)
    await text.click()
    const events = await text.evaluate(node => {
      document.getSelection()!.collapse(node.firstChild, node.textContent!.length)
      const initial = document.querySelector('.tiptap')!.innerHTML
      const keydown = (keyCode: number, isComposing = false) => node.dispatchEvent(
        new KeyboardEvent('keydown', { key: 'Enter', keyCode, isComposing, bubbles: true, cancelable: true }),
      )
      node.dispatchEvent(new CompositionEvent('compositionstart', { bubbles: true }))
      node.dispatchEvent(new CompositionEvent('compositionupdate', { bubbles: true, data: 'ni h' }))
      const composingPrevented = !keydown(13, true)
      node.dispatchEvent(new CompositionEvent('compositionend', { bubbles: true, data: 'ni h' }))
      const confirmationPrevented = !keydown(229)
      const unchanged = document.querySelector('.tiptap')!.innerHTML === initial
      keydown(13)
      return { composingPrevented, confirmationPrevented, unchanged }
    })
    expect(events).toEqual({ composingPrevented: true, confirmationPrevented: true, unchanged: true })
    const destination = page.locator(after)
    if (name === '代码块') {
      expect(await destination.textContent()).toBe('ni h\n')
    } else {
      await expect(destination).toBeVisible()
      expect(await destination.evaluate(node => node.contains(document.getSelection()?.anchorNode ?? null))).toBe(true)
    }
  })
}

test('输入法选词提交后直接按普通 Enter 仍创建新段落', async ({ page }) => {
  await openMarkdown(page, '你好')
  const paragraph = page.locator('.tiptap > p')
  await paragraph.click()
  await paragraph.evaluate(node => {
    document.getSelection()!.collapse(node.firstChild, node.textContent!.length)
    node.dispatchEvent(new CompositionEvent('compositionstart', { bubbles: true }))
    node.dispatchEvent(new CompositionEvent('compositionend', { bubbles: true, data: '你好' }))
    node.dispatchEvent(new KeyboardEvent('keydown', {
      key: 'Enter', keyCode: 13, bubbles: true, cancelable: true,
    }))
  })
  await expect(paragraph).toHaveCount(2)
  await expect(paragraph.first()).toHaveText('你好')
  await expect(paragraph.last()).toHaveText('')
})

test('正文和源码越过滚动阈值时横坐标保持稳定', async ({ page }) => {
  await openMarkdown(page, 'Short')
  const root = page.locator('html')
  const workspace = page.locator('.workspace')
  const source = page.locator('#source')
  await expect(root).toHaveCSS('scrollbar-gutter', 'stable')
  await expect(source).toHaveCSS('scrollbar-gutter', 'stable')
  const before = (await workspace.boundingBox())!
  expect(await page.evaluate(() => document.scrollingElement!.scrollHeight)).toBeLessThanOrEqual(900)
  const long = Array.from({ length: 70 }, (_, i) => `Paragraph ${i}`).join('\n\n')
  await page.evaluate(markdown => window.__taroEditor.loadDocument({ markdown, mode: 'wysiwyg', docVersion: 3 }), long)
  expect(await page.evaluate(() => document.scrollingElement!.scrollHeight)).toBeGreaterThan(900)
  expect((await workspace.boundingBox())!.x).toBe(before.x)
  expect(await page.evaluate(() => {
    window.scrollTo(0, 300)
    return [window.scrollY, document.scrollingElement!.scrollTop]
  })).toEqual([300, 300])

  await page.evaluate(() => window.__taroEditor.loadDocument({
    markdown: 'Short', mode: 'source', docVersion: 4,
  }))
  const sourceBefore = await source.evaluate(node => ({
    x: node.getBoundingClientRect().x,
    width: node.clientWidth,
    scrollHeight: node.scrollHeight,
    height: node.clientHeight,
  }))
  expect(sourceBefore.scrollHeight).toBe(sourceBefore.height)
  await source.fill(long)
  const sourceAfter = await source.evaluate(node => ({
    x: node.getBoundingClientRect().x,
    width: node.clientWidth,
    scrollHeight: node.scrollHeight,
  }))
  expect(sourceAfter.scrollHeight).toBeGreaterThan(sourceBefore.height)
  expect(sourceAfter.x).toBe(sourceBefore.x)
  expect(sourceAfter.width).toBe(sourceBefore.width)
})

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
