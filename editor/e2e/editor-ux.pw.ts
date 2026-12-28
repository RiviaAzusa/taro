import { mkdir } from 'node:fs/promises'
import { resolve } from 'node:path'
import { fileURLToPath } from 'node:url'
import { expect, test, type Page } from '@playwright/test'

const inlineImage = "data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' width='24' "
  + "height='24'%3E%3Crect width='24' height='24' rx='3' fill='%232f6fdb'/%3E"
  + "%3Ccircle cx='12' cy='12' r='6' fill='%23fff'/%3E%3C/svg%3E"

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

test('阅读和富文本模式下中文正文排满可用行宽再换行', async ({ page }) => {
  await openMarkdown(page, '阅读笔记'.repeat(24))
  await page.addStyleTag({ content: '.workspace { max-width: 680px; }' })

  for (const mode of ['wysiwyg', 'readonly'] as const) {
    await page.evaluate(mode => window.__taroEditor.setMode(mode), mode)
    const gaps = await page.locator('.tiptap > p').first().evaluate(p => {
      const range = document.createRange()
      range.selectNodeContents(p)
      const right = p.getBoundingClientRect().right
      const em = parseFloat(getComputedStyle(p).fontSize)
      return Array.from(range.getClientRects()).slice(0, -1).map(line => (right - line.right) / em)
    })
    expect(gaps.length).toBeGreaterThan(0)
    for (const gap of gaps) expect(gap).toBeLessThan(1)
  }
})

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

for (const [selector, markdown, text] of [
  ['> p:last-child', 'First paragraph\n\nLast paragraph', 'Last paragraph'],
  ['li:last-child > p', '- One\n- Two', 'Two'],
  ['pre code', '```\nconsole.log(1)\n```', 'console.log(1)'],
  ['blockquote p', '> Last quote', 'Last quote'],
  ['h2', '## Last heading', 'Last heading'],
] as const) {
  test(`点击 ${selector} 下方后在行尾继续输入`, async ({ page }) => {
    await openMarkdown(page, markdown)
    const editor = page.locator('.tiptap')
    const textblock = editor.locator(selector)
    const blocks = await editor.locator('> *').count()
    await clickBelowLastBlock(page, true)
    await expect(editor).toBeFocused()
    await expect(editor.locator('.taro-end-caret, .ProseMirror-gapcursor')).toHaveCount(0)
    expect(await textblock.evaluate(node => {
      const selection = document.getSelection()!
      if (!selection.isCollapsed || !node.contains(selection.anchorNode)) return false
      const preceding = document.createRange()
      preceding.selectNodeContents(node)
      preceding.setEnd(selection.anchorNode!, selection.anchorOffset)
      return preceding.toString() === node.textContent
    })).toBe(true)
    await expectClean(page, markdown)
    await page.keyboard.insertText('!')
    await expect(textblock).toHaveText(`${text}!`)
    await expect(editor.locator('> *')).toHaveCount(blocks)
  })
}

const endCases = [
  ['分割线', 'Text before divider\n\n---', 'Enter'],
  ['表格', '| Name | Value |\n| --- | --- |\n| One | Two |', 'composition'],
] as const

for (const [name, markdown, input] of endCases) {
  test(`点击${name}后的空白显示竖线光标，输入新段落可一次撤销`, async ({ page }) => {
    await openMarkdown(page, markdown)
    const editor = page.locator('.tiptap')
    const caret = editor.locator('> .taro-end-caret')
    const lastBlock = editor.locator('> :not(.taro-end-caret)').last()
    await clickBelowLastBlock(page)
    await expect(editor).toBeFocused()
    await expect(editor.locator('.ProseMirror-gapcursor')).toHaveCount(0)
    await expect(caret).toBeVisible()
    await expect(caret).toHaveCSS('position', 'absolute')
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

    if (name === '分割线') {
      await screenshot(page, 'issue-66-end-caret')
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

    const content = '你好'
    if (input === 'Enter') {
      await page.keyboard.press('Enter')
      await expect(editor.locator('> p').last()).toHaveText('')
      expect(await page.evaluate(() => window.__taroEditor.getState().dirty)).toBe(true)
    } else {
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
  const markdown = 'Last paragraph\r\n\r\n---\r\n'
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
        left: rect.left - preRect.left,
        top: rect.top - preRect.top,
        gap: button.left - rect.right,
        separated: Math.max(rect.bottom, button.bottom) <= text.top,
        overflow: code.scrollWidth > code.clientWidth,
      }
    })
    expect(geometry.left).toBeGreaterThanOrEqual(10)
    expect(geometry.left).toBeLessThanOrEqual(20)
    expect(geometry.right).toBeGreaterThanOrEqual(7)
    expect(geometry.right).toBeLessThanOrEqual(10)
    expect(geometry.top).toBeGreaterThanOrEqual(10)
    expect(geometry.top).toBeLessThanOrEqual(13)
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
  await expect(blocks.last().locator('.block-actions')).toHaveCSS('opacity', '1')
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

for (const preedit of ['j', 'j k']) {
  test(`退格清空组字 ${preedit} 后保留新段落，再按普通退格才合并`, async ({ page }) => {
    await openMarkdown(page, 'Previous')
    const paragraphs = page.locator('.tiptap > p')
    await paragraphs.first().evaluate(node => {
      node.parentElement!.focus()
      document.getSelection()!.collapse(node.firstChild, node.textContent!.length)
    })
    await page.keyboard.press('Enter')
    await expect(paragraphs).toHaveCount(2)
    const emptyLine = paragraphs.last()

    await emptyLine.evaluate((node, preedit) => {
      const text = document.createTextNode('')
      node.dispatchEvent(new CompositionEvent('compositionstart', { bubbles: true }))
      node.dispatchEvent(new CompositionEvent('compositionupdate', { bubbles: true, data: preedit }))
      const input = { bubbles: true, inputType: 'insertCompositionText', isComposing: true, data: preedit }
      node.dispatchEvent(new InputEvent('beforeinput', input))
      text.data = preedit
      node.replaceChildren(text)
      document.getSelection()!.collapse(text, text.length)
      node.dispatchEvent(new InputEvent('input', input))
    }, preedit)
    await expect(emptyLine).toHaveText(preedit)

    if (preedit === 'j k') {
      await emptyLine.evaluate(node => {
        node.dispatchEvent(new CompositionEvent('compositionupdate', { bubbles: true, data: 'j' }))
        const input = { bubbles: true, inputType: 'insertCompositionText', isComposing: true, data: 'j' }
        node.dispatchEvent(new InputEvent('beforeinput', input))
        const text = node.firstChild as Text
        text.data = 'j'
        document.getSelection()!.collapse(text, text.length)
        node.dispatchEvent(new InputEvent('input', input))
        node.dispatchEvent(new KeyboardEvent('keydown', {
          key: 'Backspace', keyCode: 229, bubbles: true, cancelable: true, isComposing: true,
        }))
      })
      await expect(emptyLine).toHaveText('j')
      expect(await page.evaluate(() => window.__taroEditor.getState().isComposing)).toBe(true)
    }

    const prevented = await emptyLine.evaluate(async node => {
      const text = node.firstChild as Text
      const input = { bubbles: true, inputType: 'deleteCompositionText', isComposing: true }
      const deletion = new InputEvent('beforeinput', input)
      Object.defineProperty(deletion, 'getTargetRanges', { value: () => [new StaticRange({
        startContainer: text, endContainer: text, startOffset: 0, endOffset: text.length,
      })] })
      node.dispatchEvent(deletion)
      node.replaceChildren(document.createElement('br'))
      document.getSelection()!.collapse(node, 0)
      node.dispatchEvent(new InputEvent('input', input))
      node.dispatchEvent(new CompositionEvent('compositionend', { bubbles: true, data: '' }))
      // The native keydown arrives after WebKit's final composition DOM update has been processed.
      await new Promise(resolve => setTimeout(resolve, 0))
      return !node.dispatchEvent(new KeyboardEvent('keydown', {
        key: 'Backspace', keyCode: 229, bubbles: true, cancelable: true, isComposing: false,
      }))
    })
    await expect(paragraphs).toHaveCount(2)
    expect(prevented).toBe(true)
    await expect(emptyLine).toBeEmpty()
    expect(await emptyLine.evaluate(node => {
      const selection = document.getSelection()!
      return selection.isCollapsed && node.contains(selection.anchorNode) && selection.anchorOffset === 0
    })).toBe(true)

    await page.keyboard.press('Backspace')
    await expect(paragraphs).toHaveCount(1)
    await expect(paragraphs.first()).toHaveText('Previous')
    expect(await paragraphs.first().evaluate(node => {
      const selection = document.getSelection()!
      return selection.isCollapsed && selection.anchorNode === node.firstChild && selection.anchorOffset === node.textContent!.length
    })).toBe(true)
  })
}

for (const key of ['Enter', ' ']) {
  test(`代码块清除组字文本时模拟 WebKit 剪枝，${key === ' ' ? '空格' : key}确认后保留围栏`, async ({ page }) => {
    await openMarkdown(page, 'Previous\n\n```txt\nni\n```')
    const code = page.locator('.tiptap pre code')
    await code.click()
    await page.keyboard.press('End')
    expect(await code.evaluate((node, key) => {
      const text = node.firstChild!
      node.dispatchEvent(new CompositionEvent('compositionstart', { bubbles: true }))
      const confirmation = new KeyboardEvent('keydown', {
        key, isComposing: true, keyCode: 229, bubbles: true, cancelable: true,
      })
      const prevented = !node.dispatchEvent(confirmation)
      const deletion = new InputEvent('beforeinput', {
        inputType: 'deleteCompositionText', bubbles: true, isComposing: true,
      })
      Object.defineProperty(deletion, 'getTargetRanges', { value: () => [new StaticRange({
        startContainer: text, endContainer: text, startOffset: 0, endOffset: 2,
      })] })
      node.dispatchEvent(deletion)
      node.closest('pre')!.remove()
      return prevented
    }, key)).toBe(key === 'Enter')
    await expect(code).toHaveText('')
    await code.evaluate(node => node.dispatchEvent(new CompositionEvent('compositionend', {
      bubbles: true, data: '你好',
    })))
    await page.keyboard.insertText('你好')
    await expect(code).toHaveText('你好')
    expect(await page.evaluate(() => window.__taroEditor.getMarkdown())).toBe('Previous\n\n```txt\n你好\n```')
  })
}

test('WebKit 更换代码内容节点后同步文档，并继续接收输入', async ({ page }) => {
  await openMarkdown(page, '```txt\nni\n```')
  const code = page.locator('.tiptap pre code')
  await code.evaluate(node => {
    const replacement = document.createElement('code')
    replacement.textContent = '你好'
    node.replaceWith(replacement)
  })
  await expect.poll(() => page.evaluate(() => window.__taroEditor.getMarkdown())).toBe('```txt\n你好\n```')
  await code.click()
  await page.keyboard.press('End')
  await page.keyboard.insertText('!')
  await expect(code).toHaveText('你好!')
})

test('代码块正文、空块与工具栏留白可点击输入', async ({ page }) => {
  await openMarkdown(page, '```\nfirst\n```\n\n```\n\n```')
  const blocks = page.locator('.tiptap pre')
  const filled = blocks.first().locator('code')
  const empty = blocks.last().locator('code')
  await expect(filled).toHaveCSS('transform', 'none')
  await expect(empty).toHaveCSS('transform', 'none')
  await expect(blocks.last().locator('.code-language')).toHaveCSS('pointer-events', 'none')
  await filled.click()
  await page.keyboard.press('End')
  await page.keyboard.insertText('!')
  await expect(filled).toHaveText('first!')
  await empty.click()
  await page.keyboard.insertText('empty')
  await expect(empty).toHaveText('empty')
  const bar = blocks.first().locator('.code-toolbar')
  const bounds = (await bar.boundingBox())!
  await page.mouse.click(bounds.x + bounds.width - 110, bounds.y + bounds.height / 2)
  await expect.poll(() => filled.evaluate(node => node.contains(document.getSelection()?.anchorNode ?? null))).toBe(true)
  await page.keyboard.insertText('?')
  const edited = (await filled.textContent())!
  expect(edited).toContain('?')
  expect(edited.replace('?', '')).toBe('first!')
})

for (const theme of ['light', 'dark'] as const) {
  test(`图片单击进入节点选区并呈现 ${theme} 主题蒙版`, async ({ page }) => {
    await page.emulateMedia({ colorScheme: theme })
    await openMarkdown(page, '![Mountain](./sample-image.svg)')
    const image = page.getByRole('img', { name: 'Mountain' })
    const block = page.locator('.image-block')
    await expect.poll(() => image.evaluate((node: HTMLImageElement) => node.naturalWidth)).toBeGreaterThan(0)
    await expect(block).toHaveAttribute('draggable', 'true')
    await expect(block.locator('.image-mask')).toHaveCount(0)
    await image.click()
    await expect(block).toHaveClass(/ProseMirror-selectednode/)
    const { margin, width } = await block.evaluate(node => {
      const image = node.querySelector('img')!.getBoundingClientRect()
      return {
        margin: getComputedStyle(node).marginInlineStart,
        width: node.getBoundingClientRect().width - image.width,
      }
    })
    expect(margin).toBe('2px')
    expect(width).toBeCloseTo(0)
    const overlay = await block.evaluate(node => {
      const style = getComputedStyle(node, '::after')
      return { background: style.backgroundColor, shadow: style.boxShadow, events: style.pointerEvents }
    })
    expect(overlay.background).not.toBe('rgba(0, 0, 0, 0)')
    expect(overlay.shadow).not.toBe('none')
    expect(overlay.events).toBe('none')
    await screenshot(page, `image-selection-${theme}`)
    await expectClean(page, '![Mountain](./sample-image.svg)')
  })
}

test('图片左侧的光标完整落在图片像素之外', async ({ page }) => {
  await openMarkdown(page, `hello ![Dot](${inlineImage}) world`)
  const image = page.getByRole('img', { name: 'Dot' })
  await expect.poll(() => image.evaluate((node: HTMLImageElement) => node.naturalWidth)).toBeGreaterThan(0)
  await page.locator('.tiptap > p').click({ position: { x: 4, y: 8 } })
  await page.keyboard.press('Home')
  for (let index = 0; index < 'hello '.length; index += 1) await page.keyboard.press('ArrowRight')
  const geometry = await page.evaluate(() => {
    const bounds = document.querySelector('.image-block > img')!.getBoundingClientRect()
    const caret = document.getSelection()!.getRangeAt(0).getBoundingClientRect()
    return {
      caretLeft: caret.left,
      caretRight: caret.right,
      caretTop: caret.top,
      caretBottom: caret.bottom,
      imageLeft: bounds.left,
      imageTop: bounds.top,
      imageBottom: bounds.bottom,
    }
  })
  expect(geometry.caretRight).toBeLessThan(geometry.imageLeft)
  expect(geometry.imageLeft - geometry.caretLeft).toBeGreaterThanOrEqual(2)
  expect(geometry.imageLeft - geometry.caretLeft).toBeLessThanOrEqual(4)
  expect(geometry.caretBottom).toBeGreaterThan(geometry.imageTop)
  expect(geometry.caretTop).toBeLessThan(geometry.imageBottom)
  await screenshot(page, 'image-caret-left')
})

test('点击图片本体选中图片，点左侧槽位或按左方向键落光标', async ({ page }) => {
  const markdown = `![Dot](${inlineImage})`
  await openMarkdown(page, markdown)
  const block = page.locator('.image-block')
  await expect.poll(() => page.getByRole('img', { name: 'Dot' })
    .evaluate((node: HTMLImageElement) => node.naturalWidth)).toBeGreaterThan(0)
  const image = (await page.locator('.image-block > img').boundingBox())!

  await page.mouse.click(image.x - 1, image.y + image.height / 2)
  await expect(block).not.toHaveClass(/ProseMirror-selectednode/)
  expect(await page.evaluate(() => document.getSelection()!.isCollapsed)).toBe(true)

  await page.mouse.click(image.x + image.width / 2, image.y + image.height / 2)
  await expect(block).toHaveClass(/ProseMirror-selectednode/)
  await page.keyboard.press('ArrowLeft')
  await expect(block).not.toHaveClass(/ProseMirror-selectednode/)
  expect(await page.evaluate(() => {
    const bounds = document.querySelector('.image-block > img')!.getBoundingClientRect()
    const caret = document.getSelection()!.getRangeAt(0).getBoundingClientRect()
    return caret.right <= bounds.left
  })).toBe(true)
  await expectClean(page, markdown)
})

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

test('源码区下方和画布空白可以聚焦并保留光标位置', async ({ page }) => {
  const markdown = 'First line\nLast line'
  await openMarkdown(page, markdown, 'source')
  const source = page.locator('#source')
  const bounds = await source.boundingBox()
  if (!bounds) throw new Error('Source field is unavailable')
  await source.evaluate((node: HTMLTextAreaElement) => {
    node.setSelectionRange(node.value.length, node.value.length)
  })
  await page.mouse.click(bounds.x + bounds.width / 2, bounds.y + bounds.height + 20)
  await expect(source).toBeFocused()
  expect(await source.evaluate((node: HTMLTextAreaElement) => ({
    start: node.selectionStart,
    end: node.selectionEnd,
    top: node.scrollTop,
  }))).toEqual({ start: markdown.length, end: markdown.length, top: 0 })
  await expectClean(page, markdown)
  await page.keyboard.insertText(' ends here')
  await expect(source).toHaveValue('First line\nLast line ends here')
  await source.evaluate((node: HTMLTextAreaElement) => {
    node.setSelectionRange(0, 0)
    node.blur()
  })
  await page.mouse.click(bounds.x - 20, bounds.y + 10)
  await expect(source).toBeFocused()
  expect(await source.evaluate((node: HTMLTextAreaElement) => node.selectionStart)).toBe(0)
  await page.keyboard.insertText('.')
  await expect(source).toHaveValue('.First line\nLast line ends here')
})

test('源码模式自下而上拖选出界后不跳到文末', async ({ page }) => {
  const markdown = Array.from({ length: 60 }, (_, index) => `Source line ${index}`).join('\n')
  await openMarkdown(page, markdown, 'source')
  const source = page.locator('#source')
  const bounds = (await source.boundingBox())!
  await page.mouse.move(bounds.x + 60, bounds.y + 240)
  await page.mouse.down()
  await page.mouse.move(bounds.x + 60, bounds.y - 14, { steps: 10 })
  await page.mouse.up()
  const selection = await source.evaluate((node: HTMLTextAreaElement) => ({
    start: node.selectionStart,
    end: node.selectionEnd,
    top: node.scrollTop,
    length: node.value.length,
  }))
  expect(selection.start).toBe(0)
  expect(selection.end).toBeGreaterThan(0)
  expect(selection.end).toBeLessThan(selection.length)
  expect(selection.top).toBeLessThan(200)
  await expect(source).toBeFocused()
  await expectClean(page, markdown)
})

test('源码大纲与查找按软换行后的视觉行定位', async ({ page }) => {
  const tail = Array.from({ length: 90 }, (_, index) => `tail ${index}`).join('\n')
  const markdown = '# First\n\n' + 'long repeated text '.repeat(400) + '\n\n## Wrapped heading\n\n' + tail
  await openMarkdown(page, markdown, 'source')
  const source = page.locator('#source')
  const dimensions = async () => source.evaluate((node: HTMLTextAreaElement) => {
    const style = getComputedStyle(node)
    return {
      top: node.scrollTop,
      expected: node.scrollHeight - Number.parseFloat(style.paddingBottom) - 92 * Number.parseFloat(style.lineHeight),
      height: node.clientHeight,
    }
  })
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
    expect(Math.abs(match.top - (match.expected - match.height / 2))).toBeLessThan(3)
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
  const propertiesStatus = page.locator('#frontmatter').getByRole('rowheader')
  await expect(page.locator('html')).toHaveAttribute('lang', 'en')
  await expect(page.getByRole('textbox', { name: 'Markdown editor' })).toBeVisible()
  await expect(propertiesStatus).toContainText('Parse Error')
  await expect(codeLanguage).toHaveAttribute('aria-label', 'Set code language')
  await expect(codeLanguage).toHaveText('Plain Text')

  await page.evaluate(() => window.__taroEditor.setLanguage('zh-Hans'))
  await expect(page.locator('html')).toHaveAttribute('lang', 'zh-CN')
  await expect(page.getByRole('textbox', { name: 'Markdown 编辑器' })).toBeVisible()
  await expect(propertiesStatus).toContainText('解析错误')
  await expect(codeLanguage).toHaveAttribute('aria-label', '设置代码语言')
  await expect(codeLanguage).toHaveText('纯文本')

  await page.evaluate(() => window.__taroEditor.setMode('source'))
  const source = page.getByRole('textbox', { name: 'Markdown 源码' })
  await expect(source).toBeFocused()
  await source.fill(markdown.replace('example', 'updated'))
  await page.evaluate(() => window.__taroEditor.setMode('wysiwyg'))
  await expect(codeLanguage).toHaveAttribute('aria-label', '设置代码语言')
  await expect(codeLanguage).toHaveText('纯文本')
  await page.evaluate(() => window.__taroEditor.setLanguage('en-US'))
  await expect(propertiesStatus).toContainText('Parse Error')
  await expect(codeLanguage).toHaveText('Plain Text')
  await page.evaluate(() => window.__taroEditor.setMode('source'))
  await expect(page.getByRole('textbox', { name: 'Markdown source' })).toBeFocused()
})

for (const theme of ['light', 'dark'] as const) {
  test(`分隔线在 ${theme} 主题下有宽热区、选中高亮并可删除`, async ({ page }) => {
    await page.emulateMedia({ colorScheme: theme })
    const markdown = '前端文字\n\n---\n\n后端文字'
    await openMarkdown(page, markdown)
    const divider = page.locator('.tiptap > hr')
    const box = (await divider.boundingBox())!
    expect(box.height).toBeGreaterThanOrEqual(16)
    expect(box.height).toBeLessThanOrEqual(18)
    expect(await divider.evaluate(node => ({
      clip: getComputedStyle(node).backgroundClip,
      border: getComputedStyle(node).borderBlockStartWidth,
      rule: node.clientHeight,
    }))).toEqual({ clip: 'content-box', border: '8px', rule: 1 })

    const spacing = await page.evaluate(() => {
      const hr = document.querySelector('.tiptap hr')!.getBoundingClientRect()
      const [above, below] = [...document.querySelectorAll<HTMLElement>('.tiptap > p')]
      const line = hr.top + hr.height / 2
      return {
        above: line - above!.getBoundingClientRect().bottom,
        below: below!.getBoundingClientRect().top - line,
      }
    })
    expect(spacing.above).toBeGreaterThan(11)
    expect(spacing.above).toBeLessThan(14)
    expect(spacing.below).toBeCloseTo(spacing.above, 0)

    const unselectedLine = await divider.evaluate(node => getComputedStyle(node).backgroundColor)
    const lineY = box.y + box.height / 2
    for (const offset of [-6, -3, 0, 5]) {
      // 远距离点击重置多击计数，保证每次都是单击
      await page.mouse.click(box.x + 3, box.y + 400)
      await page.mouse.click(box.x + box.width / 2, lineY + offset)
      await expect(divider).toHaveClass(/ProseMirror-selectednode/)
    }
    const highlight = await divider.evaluate(node => {
      const style = getComputedStyle(node)
      return { line: style.backgroundColor, backdrop: style.borderBlockStartColor }
    })
    expect(highlight.line).toBe(unselectedLine)
    expect(highlight.backdrop).not.toBe('rgba(0, 0, 0, 0)')
    await screenshot(page, `divider-selection-${theme}`)

    await page.keyboard.press('Backspace')
    await expect(page.locator('.tiptap > hr')).toHaveCount(0)
    expect(await page.evaluate(() => window.__taroEditor.getMarkdown())).toBe('前端文字\n后端文字')
  })
}

test('文本选区跨过分隔线时分隔线稳定高亮', async ({ page }) => {
  const markdown = '第一段文字\n\n---\n\n第二段文字\n\n---\n\n第三段文字'
  await openMarkdown(page, markdown)
  const dividers = page.locator('.tiptap > hr')
  const spanned = () => dividers.evaluateAll(nodes => nodes.map(node => node.classList.contains('taro-selected-block')))
  expect(await spanned()).toEqual([false, false])

  await page.getByText('第一段文字').click()
  await page.keyboard.press('End')
  await page.keyboard.press('Shift+ArrowDown')
  expect(await spanned()).toEqual([true, false])
  expect(await dividers.first().evaluate(node => getComputedStyle(node).borderBlockStartColor)).not.toBe('rgba(0, 0, 0, 0)')
  await screenshot(page, 'divider-spanned-selection')

  await page.keyboard.press('Shift+ArrowDown')
  expect(await spanned()).toEqual([true, true])
  await page.keyboard.press('ArrowLeft')
  expect(await spanned()).toEqual([false, false])
  await page.keyboard.press('Shift+ArrowDown')
  expect(await spanned()).toEqual([true, false])
  await expectClean(page, markdown)
})

test('查找取消恢复源码反向选区，手动点击优先于命中', async ({ page }) => {
  await openMarkdown(page, 'first\n\nsecond\n\nlast', 'source')
  const source = page.locator('#source')
  await source.focus()
  await source.evaluate((node: HTMLTextAreaElement) => {
    node.setSelectionRange(1, 4, 'backward')
    window.__taroEditor.find('last')
    window.__taroEditor.clearFind(true)
  })
  expect(await source.evaluate((node: HTMLTextAreaElement) => [
    node.selectionStart, node.selectionEnd, node.selectionDirection,
  ])).toEqual([1, 4, 'backward'])
  await page.evaluate(() => {
    const editor = window.__taroEditor
    editor.setMode('wysiwyg')
    editor.find('last')
  })
  await page.locator('.tiptap p').nth(1).click()
  await page.evaluate(() => window.__taroEditor.clearFind())
  await page.keyboard.insertText('!')
  await expect(page.locator('.tiptap p').nth(1)).toContainText('!')
})

test('查找跨模式保留第二处，完成后续写，取消回到大纲落点', async ({ page }) => {
  await openMarkdown(page, '# Start\n\nword\n\n## End\n\nword')
  await page.locator('.tiptap h1').click()
  await page.evaluate(() => {
    const editor = window.__taroEditor
    editor.find('word')
    editor.findNext()
    editor.setMode('source')
  })
  expect(await page.locator('#source').evaluate((s: HTMLTextAreaElement) => s.selectionEnd)).toBe(27)
  await page.evaluate(() => {
    const editor = window.__taroEditor
    editor.setMode('wysiwyg')
    editor.clearFind()
  })
  await page.keyboard.insertText('!')
  expect(await page.locator('.tiptap p').last().textContent()).toBe('word!')
  await page.evaluate(() => {
    const editor = window.__taroEditor
    editor.scrollToHeading(1)
    editor.find('Start')
    editor.clearFind(true)
  })
  await page.keyboard.insertText('?')
  expect(await page.locator('.tiptap h2').textContent()).toBe('End?')
})

test('源码往返单步撤销和重做衔接富文本历史，保留前言与换行', async ({ page }) => {
  const original = '---\r\ntitle: old\r\n---\r\n\r\nalpha\r\n\r\n* keep\r\n'
  await openMarkdown(page, original)
  await page.locator('.tiptap > p').first().click()
  await page.keyboard.press('Meta+ArrowRight')
  await page.keyboard.insertText('!')
  const rich = original.replace('alpha', 'alpha!')
  const changed = rich.replace('old', 'new').replace('alpha', 'Xalpha')
  await page.evaluate(() => window.__taroEditor.setMode('source'))
  await page.locator('#source').fill(changed)
  await page.evaluate(() => window.__taroEditor.setMode('wysiwyg'))
  for (const [command, expected] of [['undo', rich], ['undo', original], ['redo', rich], ['redo', changed]] as const) {
    expect(await page.evaluate(command => window.__taroEditor.execCommand(command), command)).toBe(true)
    expect(await page.evaluate(() => window.__taroEditor.getMarkdown())).toBe(expected)
  }
})

test('三种模式拷贝当前草稿本节，保留子节和围栏、选区与滚动', async ({ page }) => {
  const section = '## A\r\n\r\n~~~sh\r\n# script\r\n~~~\r\n\r\n### Child\r\n\r\n- ![x](./x.png)\r\n\r\n'
  const last = 'Last\r\n====\r\n\r\nend'
  const draft = '---\r\ntitle: abc\r\n---\r\n\r\n' + section + last
  await openMarkdown(page, 'disk')
  for (const mode of ['readonly', 'wysiwyg', 'source'] as const) {
    const result = await page.evaluate(({ mode, draft }) => {
      const editor = window.__taroEditor
      editor.loadDocument({ markdown: 'disk', draftMarkdown: draft, docVersion: 4, mode })
      const source = document.querySelector<HTMLTextAreaElement>('#source')!
      const position = () => [editor.captureSelectionBookmark(), window.scrollY, source.scrollTop]
      const before = position()
      const sections = [0, 1, 2, 3].map(index => editor.getSectionMarkdown(index))
      return { before, after: position(), sections }
    }, { mode, draft })
    expect(result.after).toEqual(result.before)
    expect(result.sections).toEqual([section, section.slice(section.indexOf('###')), last, null])
  }
})
