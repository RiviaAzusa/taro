import { mkdir } from 'node:fs/promises'
import { resolve } from 'node:path'
import { fileURLToPath } from 'node:url'
import { expect, test, type Locator, type Page } from '@playwright/test'

const snapshotDir = resolve(process.env.TARO_EDITOR_SNAPSHOT_DIR ??
  fileURLToPath(new URL('../../build/editor-snapshots/', import.meta.url)))

async function loadMarkdown(page: Page, markdown: string, mode: 'wysiwyg' | 'readonly' | 'source' = 'wysiwyg') {
  const url = process.env.TARO_EDITOR_BASE_URL
  if (!url) throw new Error('Vite preview URL is unavailable')
  await page.goto(url)
  await page.waitForFunction(() => window.__taroEditor)
  await page.evaluate(({ markdown, mode }) => window.__taroEditor.loadDocument({
    markdown, mode, docVersion: 540,
  }), { markdown, mode })
}

async function textPoint(block: Locator, offset: number) {
  return block.evaluate((element, offset) => {
    const walker = document.createTreeWalker(element, NodeFilter.SHOW_TEXT)
    for (let text = walker.nextNode() as Text | null; text; text = walker.nextNode() as Text | null) {
      if (offset > text.length) {
        offset -= text.length
        continue
      }
      const range = document.createRange()
      range.setStart(text, offset)
      range.collapse(true)
      const { x, y, height } = range.getBoundingClientRect()
      return { x: x + 0.3, y: y + height / 2 }
    }
    throw new Error('Text offset has no DOM position')
  }, offset)
}

async function placeCaret(block: Locator, offset: number) {
  const { x, y } = await textPoint(block, offset)
  await block.page().mouse.click(x, y)
}

test('文中空段和文末空段可点击和用方向键进入', async ({ page, browserName }) => {
  await loadMarkdown(page, 'first\n\nlast')
  const paragraphs = page.locator('.tiptap > p')
  await expect(paragraphs).toHaveCount(3)
  await placeCaret(paragraphs.last(), 4)
  await page.keyboard.press('Enter')
  await expect(paragraphs).toHaveCount(4)
  await mkdir(snapshotDir, { recursive: true })

  for (const index of [1, 3]) {
    const empty = paragraphs.nth(index)
    await expect(empty.locator('br.ProseMirror-trailingBreak')).toHaveCount(1)
    await expect(empty).toHaveCSS('transform', 'none')
    await empty.click()
    const isCaretIn = () => empty.evaluate(element => {
      const selection = window.getSelection()
      return selection?.isCollapsed && element.contains(selection.anchorNode)
    })
    await expect.poll(isCaretIn).toBe(true)
    await placeCaret(paragraphs.nth(index - 1), 0)
    await page.keyboard.press('ArrowDown')
    await expect.poll(isCaretIn).toBe(true)
    await page.locator('.workspace').screenshot({
      path: resolve(snapshotDir, `issue-54-empty-${index}-${browserName}.png`),
      caret: 'initial',
    })
  }
})

test('在已有文末空段续写并回车只保留相应的空行', async ({ page }) => {
  const markdown = 'First\n\nLast\n\n\n\n'
  await loadMarkdown(page, markdown)
  const paragraphs = page.locator('.tiptap > p')
  await expect(paragraphs).toHaveCount(7)
  await paragraphs.last().click()
  await page.keyboard.insertText('Q')
  expect(await page.evaluate(() => window.__taroEditor.getMarkdown())).toBe(markdown + 'Q')

  await page.keyboard.press('Enter')
  await expect(paragraphs).toHaveCount(8)
  expect(await page.evaluate(() => window.__taroEditor.getMarkdown())).toBe(markdown + 'Q\n')
})

test('空段支持先输入内容和先配对两种反引号写法', async ({ page }) => {
  await loadMarkdown(page, 'first')
  const paragraphs = page.locator('.tiptap > p')
  await placeCaret(paragraphs.first(), 5)
  for (const ticks of ['`', '``']) {
    await page.keyboard.press('Enter')
    await page.keyboard.type(ticks + 'abc' + ticks)
    await expect(paragraphs.last().locator('code')).toHaveText('abc')
    await page.keyboard.press('Enter')
    await page.keyboard.type(ticks + ticks)
    for (const _ of ticks) await page.keyboard.press('ArrowLeft')
    await page.keyboard.type('xyz')
    await page.keyboard.press('ArrowRight')
    await page.keyboard.type('tail')
    await expect(paragraphs.last().locator('code')).toHaveText('xyz')
    await expect(paragraphs.last()).toHaveText('xyztail')
  }
})

const tableMarkdown = '| A | B |\n| --- | --- |\n| C | D |'

async function selectionIn(page: Page, selector: string) {
  return page.locator(selector).first().evaluate(element => element.contains(window.getSelection()?.anchorNode ?? null))
}

test('表格上下边界落到相邻正文，末尾表格退格保留表格', async ({ page }) => {
  await loadMarkdown(page, `before\n\n${tableMarkdown}\n\nafter`)
  await page.getByRole('columnheader', { name: 'A' }).click()
  await page.keyboard.press('ArrowUp')
  await expect.poll(() => selectionIn(page, '.tiptap > p:first-child')).toBe(true)
  await page.getByRole('cell', { name: 'D' }).click()
  await page.keyboard.press('ArrowDown')
  await expect.poll(() => selectionIn(page, '.tiptap > p:last-child')).toBe(true)
  await page.keyboard.type('next ')
  await expect(page.locator('.tiptap > p').last()).toHaveText('next after')

  await loadMarkdown(page, tableMarkdown)
  await page.getByRole('columnheader', { name: 'A' }).click()
  await page.keyboard.press('ArrowUp')
  await expect.poll(() => selectionIn(page, 'th')).toBe(true)
  await page.getByRole('cell', { name: 'D' }).click()
  await page.keyboard.press('ArrowDown')
  const caret = page.locator('.tiptap > .taro-end-caret')
  await expect(caret).toBeVisible()
  const checkTable = async () => {
    expect(await page.evaluate(() => window.__taroEditor.getMarkdown())).toBe(tableMarkdown)
    expect(await page.evaluate(() => window.__taroEditor.getState().dirty)).toBe(false)
  }
  await checkTable()
  await page.keyboard.press('ArrowUp')
  await expect(caret).toHaveCount(0)
  await checkTable()
  await page.keyboard.press('ArrowDown')
  await expect(caret).toBeVisible()
  await page.keyboard.insertText('next')
  await expect(page.locator('.tiptap > p')).toHaveText('next')
  await page.evaluate(() => window.__taroEditor.execCommand('undo'))
  await checkTable()
  await page.keyboard.press('Backspace')
  await expect(page.getByRole('table')).toHaveCount(1)
  await expect(page.locator('.ProseMirror-gapcursor')).toHaveCount(0)

  await loadMarkdown(page, tableMarkdown.split('\n').map(line => '> ' + line).join('\n'))
  await page.getByRole('cell', { name: 'D' }).click()
  await page.keyboard.press('ArrowDown')
  await expect.poll(() => selectionIn(page, '.tiptap blockquote > p')).toBe(true)
  await expect(page.locator('.tiptap > p')).toHaveCount(0)
})

test('Tab 在正文插入可重载的四个空格，在源码保留焦点和原生撤销', async ({ page }) => {
  await loadMarkdown(page, 'alpha\n\nbeta')
  const editor = page.getByRole('textbox', { name: 'Markdown editor' })
  const tabTarget = await page.evaluateHandle(() => {
    const input = document.createElement('input')
    document.body.append(input)
    return input
  })
  await placeCaret(editor.locator('p').first(), 0)
  await page.keyboard.press('Tab')
  await expect(editor).toBeFocused()
  expect(await tabTarget.evaluate(input => input === document.activeElement)).toBe(false)
  await placeCaret(editor.locator('p').first(), 5)
  await page.keyboard.press('Tab')
  const first = '    a    lpha'
  expect(await editor.locator('p').first().textContent()).toBe(first)
  const saved = await page.evaluate(() => window.__taroEditor.getMarkdown())
  await loadMarkdown(page, saved)
  await expect(editor.locator('pre')).toHaveCount(0)
  expect(await editor.locator('p').first().textContent()).toBe(first)

  await loadMarkdown(page, '')
  await editor.locator('p').click()
  await page.keyboard.press('Tab')
  const whitespace = await page.evaluate(() => window.__taroEditor.getMarkdown())
  await loadMarkdown(page, whitespace)
  expect(await editor.locator('p').textContent()).toBe('    ')

  await loadMarkdown(page, 'alpha', 'source')
  const source = page.locator('#source')
  await source.focus()
  await source.evaluate((field: HTMLTextAreaElement) => field.setSelectionRange(2, 2))
  await page.keyboard.press('Tab')
  await expect(source).toBeFocused()
  await expect(source).toHaveValue('al    pha')
  expect(await page.evaluate(() => window.__taroEditor.getMarkdown())).toBe('al    pha')
  await page.keyboard.press('Meta+z')
  await expect(source).toHaveValue('alpha')
})

test('列表缩进边界、代码行缩进与表格切格保留编辑焦点', async ({ page }) => {
  for (const markdown of ['- alpha\n- beta', '1. alpha\n2. beta', '- [ ] alpha\n- [ ] beta']) {
    await loadMarkdown(page, markdown)
    const editor = page.locator('.tiptap')
    const items = editor.locator('li')
    await items.first().locator('p').click()
    await page.keyboard.press('Tab')
    await expect(editor).toBeFocused()
    await expect(editor.locator('li li')).toHaveCount(0)
    await items.last().locator('p').click()
    await page.keyboard.press('Tab')
    await expect(editor.locator('li li p')).toHaveText('beta')
    await page.keyboard.press('Shift+Tab')
    await expect(editor.locator('li li')).toHaveCount(0)
    await expect(editor).toBeFocused()
  }

  await loadMarkdown(page, '```txt\n  one\n      two\n```')
  const code = page.locator('pre code')
  const start = await textPoint(code, 0)
  const end = await textPoint(code, '  one\n      two'.length)
  await page.mouse.move(start.x, start.y)
  await page.mouse.down()
  await page.mouse.move(end.x, end.y, { steps: 12 })
  await page.mouse.up()
  await expect.poll(() => page.evaluate(() => window.getSelection()?.toString())).toBe('  one\n      two')
  await page.keyboard.press('Shift+Tab')
  expect(await code.textContent()).toBe('one\n  two')
  await page.keyboard.press('ArrowLeft')
  await expect.poll(() => page.evaluate(() => window.__taroEditor.captureSelectionBookmark()))
    .toMatchObject({ from: 1, to: 1 })
  await page.keyboard.press('Tab')
  expect(await code.textContent()).toBe('    one\n  two')

  await loadMarkdown(page, tableMarkdown)
  const first = page.getByRole('columnheader', { name: 'A' })
  await first.click()
  await page.keyboard.press('Shift+Tab')
  await expect(first).toHaveClass(/is-active-cell/)
  await page.keyboard.press('Tab')
  await expect(page.getByRole('columnheader', { name: 'B' })).toHaveClass(/is-active-cell/)
  await page.getByRole('cell', { name: 'D' }).click()
  await page.keyboard.press('Tab')
  await expect(page.getByRole('row')).toHaveCount(3)
  await expect(page.getByRole('row').last().getByRole('cell').first()).toHaveClass(/is-active-cell/)
})

test('代码块首字符删空后保留围栏，再次退格才转成段落', async ({ page }) => {
  await loadMarkdown(page, '```txt\nx\n```')
  const code = page.locator('pre code')
  await placeCaret(code, 0)
  await page.keyboard.press('Backspace')
  await expect(code).toHaveText('x')
  await page.keyboard.press('ArrowRight')
  await page.keyboard.press('Backspace')
  await expect(code).toHaveText('')
  await expect(page.locator('pre')).toHaveAttribute('data-code-language', 'txt')
  await page.keyboard.press('Backspace')
  await expect(code).toHaveCount(0)
  await expect(page.locator('.tiptap > p')).toHaveCount(1)
  await page.keyboard.press('Meta+z')
  await expect(page.locator('pre')).toHaveAttribute('data-code-language', 'txt')
})

test('复制输出完整 Markdown 并保留可以原样粘贴的 HTML', async ({ page }) => {
  const content = '# Heading\n\n**bold** *italic* `code` [link](https://example.com) ![pic](image.png)' +
    '\n\n- item\n\n- [x] task\n\n> quote\n\n```js\nconst n = 1\n\n  n;\n```\n\n' + tableMarkdown
  await loadMarkdown(page, content)
  await page.locator('.tiptap h1').click()
  await page.keyboard.press('Meta+a')
  const clipboard = await page.evaluate(() => {
    const copy = new ClipboardEvent('copy', { bubbles: true, cancelable: true, clipboardData: new DataTransfer() })
    document.activeElement!.dispatchEvent(copy)
    return {
      markdown: copy.clipboardData!.getData('text/plain'),
      html: copy.clipboardData!.getData('text/html'),
    }
  })
  for (const expected of ['# Heading', '**bold**', '*italic*', '`code`', '[link](https://example.com)',
    '![pic](image.png)', '- item', '- [x] task', '> quote', '```js\nconst n = 1\n\n  n;\n```']) {
    expect(clipboard.markdown).toContain(expected)
  }
  expect(clipboard.markdown).toMatch(/\n\n\| A +\| B +\|\n\| -+ \| -+ \|/)
  expect(clipboard.markdown).not.toMatch(/\n{3,}|^\n|\n$/)
  expect(clipboard.html).toContain('data-pm-slice')
  expect(clipboard.html).toContain('data-code-language="js"')
  expect(clipboard.html).not.toContain('code-language-trigger')
  expect(clipboard.html).not.toContain('>Plain Text<')
  expect(clipboard.html).toContain('<table')

  await loadMarkdown(page, '')
  await page.locator('.tiptap p').click()
  await page.evaluate(({ markdown, html }) => {
    const data = new DataTransfer()
    data.setData('text/plain', markdown)
    data.setData('text/html', html)
    document.activeElement!.dispatchEvent(new ClipboardEvent('paste', {
      bubbles: true, cancelable: true, clipboardData: data,
    }))
  }, clipboard)
  await expect(page.locator('.tiptap h1')).toHaveText('Heading')
  await expect(page.locator('.tiptap strong')).toHaveText('bold')
  await expect(page.locator('.tiptap pre')).toHaveAttribute('data-code-language', 'js')
  await expect(page.locator('.tiptap pre code')).toHaveText('const n = 1\n\n  n;', { useInnerText: true })
  await expect(page.locator('.tiptap table')).toHaveCount(1)
})

test('旧格式快捷键不改变正文，原生菜单仍可执行格式命令', async ({ page }) => {
  await loadMarkdown(page, 'Text')
  await placeCaret(page.locator('.tiptap > p'), 4)

  for (const chord of ['Meta+b', 'Meta+i', 'Meta+u', 'Meta+e', 'Meta+Shift+8', 'Meta+Shift+9']) {
    await page.keyboard.press(chord)
  }
  await page.keyboard.insertText(' more')
  await expect.poll(() => page.evaluate(() => window.__taroEditor.getMarkdown())).toBe('Text more')

  await page.keyboard.press('Meta+a')
  await page.evaluate(() => window.__taroEditor.execCommand('bold'))
  await expect.poll(() => page.evaluate(() => window.__taroEditor.getMarkdown())).toBe('**Text more**')
})

test('右方向键离开行内代码和链接，保持 Markdown 原样', async ({ page }) => {
  await loadMarkdown(page, '`sd` tail\n\n`sd`\n\nNext\n\nA [link](https://example.com)')
  const paragraphs = page.locator('.tiptap > p')
  const code = paragraphs.nth(0).locator('code')
  await placeCaret(code, 1)
  await page.keyboard.press('ArrowRight')
  await page.keyboard.press('ArrowRight')
  await page.keyboard.insertText('X')
  await expect(code).toHaveText('sd')
  await expect(paragraphs.nth(0)).toHaveText('sd Xtail')

  const finalCode = paragraphs.nth(2).locator('code')
  await placeCaret(finalCode, 1)
  await page.keyboard.press('ArrowRight')
  await page.keyboard.press('ArrowRight')
  await expect.poll(() => finalCode.evaluate(node => {
    const { anchorNode, anchorOffset } = document.getSelection()!
    return anchorNode === node.parentNode && anchorNode?.childNodes[anchorOffset - 1] === node
  })).toBe(true)
  await page.keyboard.press('ArrowRight')
  await expect.poll(() => selectionIn(page, '.tiptap > p:nth-child(4)')).toBe(true)

  await placeCaret(finalCode, 1)
  await page.keyboard.press('ArrowRight')
  await page.keyboard.press('ArrowRight')
  await page.keyboard.insertText('Y')
  await expect(finalCode).toHaveText('sd')
  await expect(paragraphs.nth(2)).toHaveText('sdY')

  const before = await page.evaluate(() => window.__taroEditor.getMarkdown())
  const link = paragraphs.last().locator('a')
  await placeCaret(link, 3)
  await page.keyboard.press('ArrowRight')
  await page.keyboard.press('ArrowRight')
  expect(await page.evaluate(() => window.__taroEditor.getMarkdown())).toBe(before)
  await page.keyboard.insertText('!')
  await expect(link).toHaveText('link')
  await expect(paragraphs.last()).toHaveText('A link!')
})

for (const rule of ['***** ', '*** ', '---- ', '___ ']) {
  test(`键入 ${rule.trim()} 和空格可生成分割线`, async ({ page }) => {
    await loadMarkdown(page, '')
    await page.locator('.tiptap p').click()
    await page.keyboard.type(rule)
    await expect(page.locator('.tiptap > hr')).toHaveCount(1)
  })
}

test('三个短横线按 Enter 仍可生成分割线', async ({ page }) => {
  await loadMarkdown(page, '')
  await page.locator('.tiptap p').click()
  await page.keyboard.type('---')
  await page.keyboard.press('Enter')
  await expect(page.locator('.tiptap > hr')).toHaveCount(1)
})

test('英语和中文强调输入规则保留相邻文字，Markdown 保留普通符号', async ({ page }) => {
  const plain = '/* 2*3 snake_case a ***** b'
  await loadMarkdown(page, plain)
  await placeCaret(page.locator('.tiptap p'), plain.length)
  for (const syntax of ['**bold**', '**中文**', '文字**加粗**', '*斜体*']) {
    await page.keyboard.press('Enter')
    await page.keyboard.type(syntax)
  }
  await expect(page.locator('.tiptap strong')).toHaveText(['bold', '中文', '加粗'])
  await expect(page.locator('.tiptap em')).toHaveText('斜体')
  const output = await page.evaluate(() => window.__taroEditor.getMarkdown())
  expect(output).toBe(`${plain.replace('2*3', '2\\*3')}\n**bold**\n**中文**\n文字**加粗**\n*斜体*`)
  await loadMarkdown(page, output)
  await expect(page.locator('.tiptap strong')).toHaveText(['bold', '中文', '加粗'])
  await expect(page.locator('.tiptap em')).toHaveText('斜体')
})

test('原生 heading level 0 命令将标题转换为正文', async ({ page }) => {
  await loadMarkdown(page, '## 标题')
  await page.locator('.tiptap h2').click()
  expect(await page.evaluate(() => window.__taroEditor.execCommand('heading', { level: 0 }))).toBe(true)
  await expect(page.locator('.tiptap > p')).toHaveText('标题')
  expect(await page.evaluate(() => window.__taroEditor.getMarkdown())).toBe('标题')
})

test('代码块首空行退格保留光标、围栏和语言', async ({ page }) => {
  await loadMarkdown(page, '~~~~txt\n\n\nx\n~~~~')
  const code = page.locator('pre code')
  await code.evaluate(node => {
    node.closest<HTMLElement>('.tiptap')!.focus()
    document.getSelection()!.collapse(node.firstChild, 0)
  })
  const bookmark = () => page.evaluate(() => window.__taroEditor.captureSelectionBookmark())
  await expect.poll(bookmark).toMatchObject({ from: 1, to: 1 })
  for (const text of ['\nx', 'x', 'x']) {
    await page.keyboard.press('Backspace')
    expect(await code.textContent()).toBe(text)
    await expect.poll(bookmark).toMatchObject({ from: 1, to: 1 })
  }
  await expect(page.locator('pre')).toHaveAttribute('data-code-language', 'txt')
  await page.keyboard.press('Meta+z')
  expect(await code.textContent()).toBe('\nx')
  await page.keyboard.press('Meta+Shift+z')
  expect(await code.textContent()).toBe('x')
  expect(await page.evaluate(() => window.__taroEditor.getMarkdown())).toBe('~~~~txt\nx\n~~~~')
  await page.keyboard.press('Meta+z')
  await code.evaluate(node => document.getSelection()!.collapse(node.firstChild, 1))
  await expect.poll(bookmark).toMatchObject({ from: 2, to: 2 })
  await page.keyboard.press('Backspace')
  expect(await code.textContent()).toBe('x')
  await expect.poll(bookmark).toMatchObject({ from: 1, to: 1 })
})

test('逐字、批量和输入法提交使用相同的 Markdown 定界规则', async ({ page }) => {
  const markdown = 's**df** *df* *?*'
  const editor = page.locator('.tiptap')
  for (const method of ['key', 'insert', 'composition']) {
    await loadMarkdown(page, '')
    await editor.locator('p').click()
    if (method === 'key') await page.keyboard.type(markdown)
    else if (method === 'insert') await page.keyboard.insertText(markdown)
    else {
      await editor.evaluate((node, text) => {
        const paragraph = node.querySelector('p')!
        node.dispatchEvent(new CompositionEvent('compositionstart', { bubbles: true }))
        paragraph.textContent = text
        document.getSelection()!.collapse(paragraph.firstChild, text.length)
        node.dispatchEvent(new CompositionEvent('compositionend', { bubbles: true, data: text }))
      }, markdown)
    }
    await expect(editor.locator('strong')).toHaveText('df')
    await expect(editor.locator('em')).toHaveText(['df', '?'])
    await expect.poll(() => page.evaluate(() => window.__taroEditor.getState().isComposing)).toBe(false)
    await page.evaluate(() => window.__taroEditor.setMode('source'))
    await expect(page.locator('textarea')).toHaveValue(markdown)
  }
})

test('逐字任务语法和显式反斜杠保留 Markdown 源码', async ({ page }) => {
  await loadMarkdown(page, '')
  const editor = page.locator('.tiptap')
  await editor.locator('p').click()
  await page.keyboard.type('- [ ] task')
  await page.keyboard.press('Enter')
  await page.keyboard.press('Enter')
  await page.keyboard.type('s**df** *df* \\*?\\*')
  await expect(editor.locator('input[type=checkbox]')).toHaveCount(1)
  await expect(editor.locator('p').last()).toHaveText('sdf df *?*')
  await expect(editor.locator('em')).toHaveText(['df'])
  await page.evaluate(() => window.__taroEditor.setMode('source'))
  await expect(page.locator('textarea')).toHaveValue('- [ ] task\n\ns**df** *df* \\*?\\*')
})

for (const kind of ['hardBreak', 'softBreak']) {
  test(`${kind} 的空行光标与正文字框对齐，跨段选择恢复合成层`, async ({ page }) => {
    await page.emulateMedia({ reducedMotion: 'reduce' })
    const markdown = kind === 'softBreak'
      ? 'Normal text\n\n> URL: [example.com](https://example.com)\n> x\n\nFollowing paragraph'
      : 'Normal text\n\nURL: [example.com](https://example.com)\n\nFollowing paragraph'
    await loadMarkdown(page, markdown)
    const paragraph = kind === 'softBreak'
      ? page.locator('.tiptap > blockquote > p').first()
      : page.locator('.tiptap > p').nth(2)
    const link = paragraph.locator('a')
    if (kind === 'softBreak') {
      await placeCaret(paragraph, 'URL: example.comx'.length)
      await page.keyboard.press('Backspace')
    } else {
      await placeCaret(link, 'example.com'.length)
      await page.keyboard.press('Shift+Enter')
    }

    const anchor = paragraph.locator('.taro-break-caret')
    await expect(anchor).toHaveCount(1)
    await expect(paragraph).toHaveCSS('caret-color', 'rgba(0, 0, 0, 0)')
    await expect(paragraph).toHaveCSS('transform', 'none')
    const geometry = await anchor.evaluate(anchor => {
      const paragraph = anchor.closest('p')!
      const text = document.createRange()
      text.selectNodeContents(paragraph.querySelector('a')!)
      const reference = text.getBoundingClientRect()
      const line = Array.from(anchor.getClientRects()).at(-1)!
      return {
        offset: line.top - reference.top,
        lineHeight: parseFloat(getComputedStyle(paragraph).lineHeight),
        height: line.height,
        textHeight: reference.height,
        width: parseFloat(getComputedStyle(anchor, '::after').borderInlineStartWidth),
      }
    })
    expect(geometry.height).toBeCloseTo(geometry.textHeight, 0)
    expect(geometry.offset).toBeCloseTo(geometry.lineHeight, 0)
    expect(geometry.width).toBeGreaterThan(0)

    await page.keyboard.press('Meta+a')
    await expect(anchor).toHaveCount(0)
    await expect(paragraph).not.toHaveCSS('transform', 'none')
    expect(await page.evaluate(() => getSelection()?.toString())).toContain('Following paragraph')
  })
}

test('换行后输入围栏可直接写代码，撤回保留换行和后续代码块', async ({ page }) => {
  const markdown = 'URL: [example](https://example.com)\n\n~~~js\nkept\n~~~'
  await loadMarkdown(page, markdown)
  await placeCaret(page.locator('.tiptap a'), 7)
  await page.keyboard.press('Shift+Enter')
  await page.keyboard.type('```python')
  await page.keyboard.press('Enter')
  const blocks = page.locator('.tiptap pre')
  await expect(blocks).toHaveCount(2)
  await expect(blocks.first()).toHaveAttribute('data-code-language', 'python')
  await expect(blocks.last().locator('code')).toHaveText('kept')
  await page.keyboard.press('Meta+z')
  await expect(blocks).toHaveCount(1)
  await expect(page.locator('.tiptap > p')).toHaveText('URL: example```python')
  await expect(page.locator('.tiptap > p > br')).toHaveCount(1)
})

test('在粗体标题前输入井号切换级别，退格还原', async ({ page }) => {
  await loadMarkdown(page, '### **Title**')
  await placeCaret(page.locator('.tiptap h3 strong'), 0)
  await page.keyboard.type('## ')
  await expect(page.locator('.tiptap h2 strong')).toHaveText('Title')
  await page.keyboard.press('Backspace')
  await expect(page.locator('.tiptap h3')).toHaveText('## Title')
})

test('反向多行选区逐行缩进、退格和撤销，末行行首排除在外', async ({ page }) => {
  const text = 'alpha\nbeta\ngamma'
  const once = '    alpha\n    beta\ngamma'
  const twice = '        alpha\n        beta\ngamma'
  await loadMarkdown(page, text, 'source')
  const source = page.locator('#source')
  await source.focus()
  await source.evaluate((field: HTMLTextAreaElement) => field.setSelectionRange(0, 0))
  await page.keyboard.type('prev')
  await source.evaluate((field: HTMLTextAreaElement) => field.setSelectionRange(0, 15))
  await page.keyboard.press('Tab')
  await page.keyboard.press('Meta+z')
  await expect(source).toHaveValue('prev' + text)
  await page.keyboard.press('Meta+z')
  await expect(source).toHaveValue(text)
  await source.evaluate((field: HTMLTextAreaElement) => field.setSelectionRange(0, 11, 'backward'))
  await page.keyboard.press('Tab')
  await expect(source).toHaveValue(once)
  expect(await source.evaluate((field: HTMLTextAreaElement) => field.selectionDirection)).toBe('backward')
  await page.keyboard.press('Tab')
  await expect(source).toHaveValue(twice)
  await page.keyboard.press('Shift+Tab')
  await expect(source).toHaveValue(once)
  await page.keyboard.press('Meta+z')
  await expect(source).toHaveValue(twice)

  await loadMarkdown(page, '~~~txt\n' + text + '\n~~~')
  const code = page.locator('pre code')
  await code.click()
  await code.evaluate(node => document.getSelection()!.setBaseAndExtent(node.firstChild!, 11, node.firstChild!, 0))
  await page.keyboard.press('Tab')
  expect(await code.textContent()).toBe(once)
  await page.keyboard.press('Tab')
  expect(await code.textContent()).toBe(twice)
  await page.keyboard.press('Shift+Tab')
  expect(await code.textContent()).toBe(once)
  await page.evaluate(() => window.__taroEditor.execCommand('undo'))
  expect(await code.textContent()).toBe(twice)

  const paragraphs = 'one\n\ntwo\n\nthree'
  await loadMarkdown(page, paragraphs)
  await page.locator('p').first().click()
  await page.keyboard.press('Meta+a')
  await page.keyboard.press('Tab')
  expect(await page.evaluate(() => window.__taroEditor.getMarkdown())).toBe(paragraphs)
})

for (const mode of ['wysiwyg', 'readonly'] as const) {
  test(`正文按源码换行数排版 ${mode}`, async ({ page, browserName }) => {
    const text = Array.from({ length: 11 }, (_, i) => '\n'.repeat(i) + 'A').join('')
    await loadMarkdown(page, text, mode)
    for (const [size, height] of [[16, 1.5], [20, 1.8]] as const) {
      const result = await page.locator('.tiptap').evaluate((root, { size, height }) => {
        root.style.fontSize = size + 'px'
        root.style.lineHeight = String(height)
        const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT)
        const tops: number[] = []
        for (let node = walker.nextNode(); node; node = walker.nextNode()) {
          if (node.textContent !== 'A') continue
          const range = document.createRange()
          range.selectNodeContents(node)
          tops.push(range.getBoundingClientRect().top)
        }
        return tops.slice(1).map((top, i) => top - tops[i]!)
      }, { size, height })
      expect(result).toHaveLength(10)
      result.forEach((gap, i) => expect(Math.abs(gap - (i + 1) * size * height)).toBeLessThan(1))
    }
    await mkdir(snapshotDir, { recursive: true })
    await loadMarkdown(page, '111\n22\n\nsdfdsf', mode)
    await page.setViewportSize({ width: 360, height: 220 })
    for (const colorScheme of ['light', 'dark'] as const) {
      await page.evaluate(theme => window.__taroEditor.setTheme(theme), colorScheme)
      await expect(page.locator('html')).toHaveAttribute('data-mdp-color-scheme', colorScheme)
      await page.screenshot({ path: resolve(snapshotDir, `lines-${mode}-${colorScheme}-${browserName}.png`) })
    }
  })
}

test('正文回车逐行移动，切换源码、重开、退格后保持行数', async ({ page }) => {
  await loadMarkdown(page, '111')
  const paragraphs = page.locator('.tiptap > p')
  await placeCaret(paragraphs.first(), 3)
  const markdown = () => page.evaluate(() => window.__taroEditor.getMarkdown())
  const first = (await paragraphs.first().boundingBox())!
  for (let i = 1; i <= 4; i++) {
    await page.keyboard.press('Enter')
    expect(await markdown()).toBe('111' + '\n'.repeat(i))
    const last = (await paragraphs.last().boundingBox())!
    expect(Math.abs(last.y - first.y - i * first.height)).toBeLessThan(1)
  }
  await page.keyboard.insertText('22')
  const saved = await markdown()
  expect(saved).toBe('111\n\n\n\n22')
  await page.evaluate(() => window.__taroEditor.setMode('source'))
  await expect(page.locator('#source')).toHaveValue(saved)
  await loadMarkdown(page, saved)
  await placeCaret(paragraphs.last(), 0)
  for (let i = 3; i >= 0; i--) {
    await page.keyboard.press('Backspace')
    expect(await markdown()).toBe('111' + '\n'.repeat(i) + '22')
  }
  await page.keyboard.press('Shift+Enter')
  expect(await markdown()).toBe('111  \n22')
})

test('正文空行支持上下方向键逐行停靠、点击进入与直接编辑', async ({ page }) => {
  await loadMarkdown(page, '111\n22\n\nsdfdsfs')
  const paragraphs = page.locator('.tiptap > p')
  await expect(paragraphs).toHaveCount(4)
  await placeCaret(paragraphs.nth(3), 0)
  await page.keyboard.press('ArrowUp')
  await expect.poll(() => paragraphs.nth(2).evaluate(el => {
    const sel = window.getSelection()
    return sel?.isCollapsed && el.contains(sel.anchorNode)
  })).toBe(true)
  await page.keyboard.press('ArrowUp')
  await expect.poll(() => paragraphs.nth(1).evaluate(el => {
    const sel = window.getSelection()
    return sel?.isCollapsed && el.contains(sel.anchorNode)
  })).toBe(true)
  await paragraphs.nth(2).click()
  await page.keyboard.insertText('mid')
  expect(await page.evaluate(() => window.__taroEditor.getMarkdown())).toBe('111\n22\nmid\nsdfdsfs')
})

for (const [label, markdown, targetText] of [
  ['hardBreak', '111  \n22\n\nsdfdsf', '22'],
  ['crossLineBold', '**111\n22**\n\nsdfdsf', '22'],
] as const) {
  test(`段内换行后行首、行中和行尾的光标与文字等高 ${label}`, async ({ page }) => {
    await page.emulateMedia({ reducedMotion: 'reduce' })
    await loadMarkdown(page, markdown)
    const root = page.locator('.tiptap')
    const first = root.locator('> p').first()
    for (const zoom of [1, 1.5]) {
      await page.evaluate(zoom => window.__taroEditor.setZoom(zoom), zoom)
      await first.evaluate((el, text) => {
        const walker = document.createTreeWalker(el, NodeFilter.SHOW_TEXT)
        while (walker.nextNode()) {
          if (walker.currentNode.textContent === text) {
            getSelection()?.collapse(walker.currentNode, 0)
            return
          }
        }
      }, targetText)
      const anchor = first.locator('.taro-break-caret')
      await expect(anchor).toHaveCount(1)
      const start = await anchor.evaluate((node, text) => {
        const rect = Array.from(node.getClientRects()).at(-1)!
        const walker = document.createTreeWalker(node.parentElement!, NodeFilter.SHOW_TEXT)
        let target: Node | null = null
        while (walker.nextNode()) {
          if (walker.currentNode.textContent === text) { target = walker.currentNode; break }
        }
        const range = document.createRange()
        range.selectNodeContents(target!)
        const box = range.getBoundingClientRect()
        return [rect.top - box.top, rect.height - box.height]
      }, targetText)
      for (const delta of start) expect(Math.abs(delta)).toBeLessThan(1)
      for (let offset = 1; offset <= 2; offset++) {
        await page.keyboard.press('ArrowRight')
        await expect.poll(() => root.evaluate((root, { zoom, offset }) => {
          const selection = getSelection()!
          if (selection.anchorOffset !== offset || !root.classList.contains('has-line-caret')) return Infinity
          const text = selection.getRangeAt(0).getBoundingClientRect()
          const box = root.getBoundingClientRect()
          const style = getComputedStyle(root, '::after')
          return Math.max(Math.abs(parseFloat(style.left) * zoom + box.left - text.left),
            Math.abs(parseFloat(style.top) * zoom + box.top - text.top),
            Math.abs(parseFloat(style.height) * zoom - text.height))
        }, { zoom, offset })).toBeLessThan(1)
      }
      await page.keyboard.press('Shift+ArrowLeft')
      await expect(root).not.toHaveClass(/has-line-caret/)
      expect(await page.evaluate(() => getSelection()?.toString())).toBe('2')
    }
    await page.keyboard.press('ArrowLeft')
    await page.keyboard.insertText('字')
    const afterMid = label === 'crossLineBold' ? '**111**\n**2字2**\n\nsdfdsf' : markdown.replace('22', '2字2')
    expect(await page.evaluate(() => window.__taroEditor.getMarkdown())).toBe(afterMid)
    await expect(root).toHaveClass(/has-line-caret/)
    await first.evaluate(el => {
      const walker = document.createTreeWalker(el, NodeFilter.SHOW_TEXT)
      while (walker.nextNode()) {
        if (walker.currentNode.textContent === '2字2') {
          getSelection()?.collapse(walker.currentNode, 0)
          return
        }
      }
    })
    await expect(first.locator('.taro-break-caret')).toHaveCount(1)
    await page.keyboard.insertText('中')
    const afterStart = label === 'crossLineBold' ? '**111**\n中**2字2**\n\nsdfdsf' : markdown.replace('22', '中2字2')
    expect(await page.evaluate(() => window.__taroEditor.getMarkdown())).toBe(afterStart)
    await expect(first.locator('.taro-break-caret')).toHaveCount(0)
    await expect(root).toHaveClass(/has-line-caret/)
    await page.evaluate(() => window.__taroEditor.setMode('readonly'))
    await expect(root).not.toHaveClass(/has-line-caret/)
  })
}

test('无选区剪切源码行后一次撤销恢复全文', async ({ page }) => {
  const text = 'alpha\nbeta\ngamma'
  await loadMarkdown(page, text, 'source')
  const source = page.locator('#source')
  await source.focus()
  await source.evaluate((field: HTMLTextAreaElement) => field.setSelectionRange(7, 7))
  await page.keyboard.press('Meta+x')
  await expect(source).toHaveValue('alpha\ngamma', { timeout: 1200 })
  await page.keyboard.press('Meta+z')
  await expect(source).toHaveValue(text)
})

test('无选区剪切嵌套任务项后一次撤销恢复结构', async ({ page }) => {
  const text = '- [x] parent\n  - [ ] child\n- [ ] sibling'
  await loadMarkdown(page, text)
  await placeCaret(page.locator('.tiptap li p').first(), 2)
  await page.keyboard.press('Meta+x')
  await expect(page.locator('.tiptap li p')).toHaveText(['sibling'])
  await page.keyboard.press('Meta+z')
  await expect.poll(() => page.evaluate(() => window.__taroEditor.getMarkdown())).toBe(text)
})

test('无选区复制保留标题标记且不修改正文', async ({ page }) => {
  const text = '# Title\n\nBody'
  await loadMarkdown(page, text)
  await placeCaret(page.locator('.tiptap h1'), 2)
  await page.evaluate(() => {
    const setData = DataTransfer.prototype.setData
    DataTransfer.prototype.setData = function (type, value) {
      if (type === 'text/plain') document.title = value
      setData.call(this, type, value)
    }
  })
  await page.keyboard.press('Meta+c')
  await expect(page).toHaveTitle('# Title')
  expect(await page.evaluate(() => window.__taroEditor.getMarkdown())).toBe(text)
})
