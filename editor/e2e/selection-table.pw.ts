import { mkdir } from 'node:fs/promises'
import { resolve } from 'node:path'
import { fileURLToPath } from 'node:url'
import { expect, test, type Locator, type Page } from '@playwright/test'

const editorRoot = fileURLToPath(new URL('../', import.meta.url))
const snapshotDir = resolve(
  process.env.TARO_EDITOR_SNAPSHOT_DIR ?? resolve(editorRoot, '../build/editor-snapshots'),
)

const selectionMarkdown = [
  '# 跨块选区',
  '',
  '## 1. 无序列表里套代码块',
  '',
  '- 第一项：普通文本',
  '- 第二项：包含代码块',
  '',
  '```python',
  'def hello(name):',
  '    print(f"Hello, {name}!")',
  '```',
  '',
  '代码块之后还可以继续写正文。',
].join('\n')

async function openEditor(page: Page) {
  const baseURL = process.env.TARO_EDITOR_BASE_URL
  if (!baseURL) throw new Error('Vite preview URL is unavailable')
  await page.goto(baseURL)
  await page.waitForFunction(() => window.__taroEditor)
}

async function loadMarkdown(page: Page, markdown: string, docVersion = 490) {
  await page.evaluate(({ markdown, docVersion }) => window.__taroEditor.loadDocument({
    markdown, docVersion, mode: 'wysiwyg',
  }), { markdown, docVersion })
  await page.evaluate(() => document.fonts.ready.then(() => undefined))
}

async function textPoint(locator: Locator, offset: number) {
  const point = await locator.evaluate((element, requestedOffset) => {
    const walker = document.createTreeWalker(element, NodeFilter.SHOW_TEXT)
    const nodes: Text[] = []
    for (let node = walker.nextNode(); node; node = walker.nextNode()) nodes.push(node as Text)
    const length = nodes.reduce((total, node) => total + node.data.length, 0)
    const offset = Math.max(0, Math.min(requestedOffset, length))
    const range = document.createRange()
    let remaining = offset
    let anchor = nodes[0]!
    let localOffset = 0
    for (const node of nodes) {
      if (remaining <= node.data.length) {
        anchor = node
        localOffset = remaining
        break
      }
      remaining -= node.data.length
    }
    const atEnd = offset === length && length > 0
    if (atEnd) {
      const last = nodes.at(-1)!
      anchor = last
      localOffset = last.data.length
    }
    if (atEnd) {
      range.setStart(anchor, Math.max(0, localOffset - 1))
      range.setEnd(anchor, localOffset)
    } else if (localOffset < anchor.data.length) {
      range.setStart(anchor, localOffset)
      range.setEnd(anchor, localOffset + 1)
    } else {
      range.setStart(anchor, localOffset)
      range.setEnd(anchor, localOffset)
    }
    const rect = range.getBoundingClientRect()
    return {
      x: atEnd ? rect.right - 1 : rect.left + 1,
      y: rect.top + rect.height / 2,
    }
  }, offset)
  if (!Number.isFinite(point.x) || !Number.isFinite(point.y)) {
    throw new Error(`Cannot resolve text offset ${offset}`)
  }
  return point
}

async function dragText(page: Page, from: Locator, fromOffset: number, to: Locator, toOffset: number) {
  const start = await textPoint(from, fromOffset)
  const end = await textPoint(to, toOffset)
  await page.mouse.move(start.x, start.y)
  await page.mouse.down()
  await page.mouse.move(end.x, end.y, { steps: 32 })
  await page.mouse.up()
  await page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))))
}

async function copiedText(page: Page) {
  type CopyWindow = Window & { __taroCopiedText?: string }
  await page.evaluate(() => {
    const copyWindow = window as CopyWindow
    copyWindow.__taroCopiedText = undefined
    document.addEventListener('copy', event => {
      copyWindow.__taroCopiedText = event.clipboardData?.getData('text/plain') ?? ''
    }, { once: true })
  })
  await page.keyboard.press('Meta+c')
  await page.waitForFunction(() => (window as CopyWindow).__taroCopiedText !== undefined)
  return page.evaluate(() => (window as CopyWindow).__taroCopiedText!)
}

function assertCompleteSelection(text: string) {
  for (const expected of [
    '跨块选区',
    '1. 无序列表里套代码块',
    '第一项：普通文本',
    '第二项：包含代码块',
    'def hello(name):',
    'print(f"Hello, {name}!")',
    '代码块之后还可以继续写正文。',
  ]) expect(text).toContain(expected)
  expect(text).toContain('```python\ndef hello(name):\n    print(f"Hello, {name}!")\n```')
}

test('跨标题、列表与代码块拖选只着色文本并完整复制', async ({ page }) => {
  await openEditor(page)
  await mkdir(snapshotDir, { recursive: true })

  for (const theme of ['light', 'dark'] as const) {
    await page.evaluate(theme => window.__taroEditor.setTheme(theme), theme)
    await loadMarkdown(page, selectionMarkdown)
    await dragText(page, page.locator('.tiptap h1'), 0, page.locator('.tiptap > p').last(), 14)

    const styles = await page.evaluate(() => {
      const background = (selector: string) => getComputedStyle(
        document.querySelector(selector)!, '::selection',
      ).backgroundColor
      return {
        root: background('.tiptap'),
        heading: background('.tiptap h1'),
        list: background('.tiptap ul'),
        pre: background('.tiptap pre'),
        code: background('.tiptap pre code'),
        languageUserSelect: getComputedStyle(
          document.querySelector('.tiptap pre [data-code-language-trigger]')!,
        ).userSelect,
        preUserSelect: getComputedStyle(document.querySelector('.tiptap pre')!).userSelect,
        codeUserSelect: getComputedStyle(document.querySelector('.tiptap pre code')!).userSelect,
        headingOverflow: getComputedStyle(document.querySelector('.tiptap h1')!).overflow,
        headingTransform: getComputedStyle(document.querySelector('.tiptap h1')!).transform,
        codeTransform: getComputedStyle(document.querySelector('.tiptap pre code')!).transform,
        editorWidth: document.querySelector('.tiptap')!.getBoundingClientRect().width,
        headingWidth: document.querySelector('.tiptap h1')!.getBoundingClientRect().width,
        preWidth: document.querySelector('.tiptap pre')!.getBoundingClientRect().width,
        codeWidth: document.querySelector('.tiptap pre code')!.getBoundingClientRect().width,
      }
    })
    await page.screenshot({
      path: resolve(snapshotDir, `issue-49-selection-${theme}.png`),
      fullPage: true,
      animations: 'disabled',
    })

    expect(styles.root).toBe('rgba(0, 0, 0, 0)')
    expect(styles.list).toBe('rgba(0, 0, 0, 0)')
    expect(styles.pre).toBe('rgba(0, 0, 0, 0)')
    expect(styles.heading).not.toBe('rgba(0, 0, 0, 0)')
    expect(styles.heading).toBe(styles.code)
    expect(styles.languageUserSelect).toBe('none')
    expect(styles.preUserSelect).not.toBe('none')
    expect(styles.codeUserSelect).toBe('text')
    expect(styles.headingOverflow).toBe('visible')
    expect(styles.headingTransform).not.toBe('none')
    expect(styles.codeTransform).toBe('none')
    expect(styles.headingWidth).toBe(styles.editorWidth)
    expect(styles.codeWidth).toBeLessThan(styles.preWidth)
    expect(styles.codeWidth).toBeGreaterThan(styles.preWidth * 0.95)
    assertCompleteSelection(await copiedText(page))
  }

  await loadMarkdown(page, selectionMarkdown, 491)
  await dragText(page, page.locator('.tiptap > p').last(), 14, page.locator('.tiptap h1'), 0)
  assertCompleteSelection(await copiedText(page))
})

test('代码块局部拖选、外壳点击聚焦与长行横向滚动保持可用', async ({ page }) => {
  await openEditor(page)
  await loadMarkdown(page, selectionMarkdown)
  const pre = page.locator('.tiptap pre')
  const code = pre.locator('code')

  await dragText(page, code, 4, code, 15)
  expect(await copiedText(page)).toBe('hello(name)')

  const preBox = await pre.boundingBox()
  if (!preBox) throw new Error('Code block has no layout box')
  const firstLine = await textPoint(code, 0)
  await page.mouse.click(preBox.x + preBox.width - 24, firstLine.y)
  expect(await page.evaluate(() => {
    const selection = window.getSelection()
    const anchor = selection?.anchorNode
    return selection !== null && anchor instanceof Text && anchor.data[selection.anchorOffset] === '\n'
  })).toBe(true)

  for (const y of [preBox.y + 8, preBox.y + preBox.height - 4]) {
    await page.mouse.click(preBox.x + preBox.width - 90, y)
    await expect(page.locator('.tiptap')).toHaveClass(/ProseMirror-focused/)
    expect(await page.evaluate(() => {
      const anchor = window.getSelection()?.anchorNode
      return Boolean(anchor && (anchor.nodeType === Node.ELEMENT_NODE ? anchor : anchor.parentElement)
        && (anchor.nodeType === Node.ELEMENT_NODE ? anchor as Element : anchor.parentElement)!.closest('pre'))
    })).toBe(true)
  }

  const longLine = `const message = "${'long-code-'.repeat(30)}"`
  await loadMarkdown(page, `\`\`\`typescript\n${longLine}\n\`\`\``, 492)
  const longCode = page.locator('.tiptap pre code')
  expect(await longCode.evaluate(element => {
    element.scrollLeft = 160
    return element.scrollWidth > element.clientWidth && element.scrollLeft > 0
  })).toBe(true)
})

test('短标题与段落右侧空白仍定位到各自行尾', async ({ page }) => {
  await openEditor(page)
  await loadMarkdown(page, '# Short\n\nShort paragraph\n\nNext paragraph', 493)

  for (const selector of ['.tiptap h1', '.tiptap > p:first-of-type']) {
    const block = page.locator(selector)
    const box = await block.boundingBox()
    if (!box) throw new Error('Text block has no layout box')
    const textLength = await block.evaluate(element => element.textContent!.length)
    const lineEnd = await textPoint(block, textLength)
    const clickX = lineEnd.x + 200
    expect(clickX).toBeLessThan(box.x + box.width)
    await page.mouse.click(clickX, lineEnd.y)
    expect(await block.evaluate(element => {
      const selection = window.getSelection()
      const anchor = selection?.anchorNode
      return selection !== null && anchor === element.firstChild && selection.anchorOffset === element.textContent!.length
    })).toBe(true)
  }
})

test('全局居中、右对齐与两端对齐保留完整块宽和实际文本位置', async ({ page }) => {
  await openEditor(page)
  await mkdir(snapshotDir, { recursive: true })
  const alignmentCSS = (alignment: string) => `
    .tiptap :is(p, li, dt, dd, h1, h2, h3, h4, h5, h6):not(
      center *, [align], [align] *, [style*="text-align" i], [style*="text-align" i] *, table *, pre *
    ) { text-align: ${alignment}; text-align-last: auto; }
  `

  for (const alignment of ['center', 'right'] as const) {
    await loadMarkdown(page, '# Short\n\nShort paragraph\n\n- Item', 494)
    const style = await page.addStyleTag({ content: alignmentCSS(alignment) })
    const metrics = await page.evaluate(() => {
      const measure = (selector: string) => {
        const element = document.querySelector(selector)!
        const range = document.createRange()
        range.selectNodeContents(element)
        const text = range.getBoundingClientRect()
        const box = element.getBoundingClientRect()
        return {
          align: getComputedStyle(element).textAlign,
          boxLeft: box.left, boxRight: box.right,
          textLeft: text.left, textRight: text.right,
        }
      }
      return {
        editorWidth: document.querySelector('.tiptap')!.getBoundingClientRect().width,
        heading: measure('.tiptap h1'),
        paragraph: measure('.tiptap > p'),
      }
    })
    for (const block of [metrics.heading, metrics.paragraph]) {
      expect(block.align).toBe(alignment)
      expect(block.boxRight - block.boxLeft).toBe(metrics.editorWidth)
      if (alignment === 'center') {
        expect((block.textLeft + block.textRight) / 2).toBeCloseTo((block.boxLeft + block.boxRight) / 2, 0)
      } else {
        expect(block.textRight).toBeCloseTo(block.boxRight, 0)
      }
    }
    await page.screenshot({
      path: resolve(snapshotDir, `issue-49-align-${alignment}.png`),
      fullPage: true,
      animations: 'disabled',
    })
    await style.evaluate(element => element.parentNode?.removeChild(element))
  }

  const justified = 'Justified text keeps every wrapped line aligned to both edges of the reading column while the final line remains natural. '
    .repeat(8).trim()
  await loadMarkdown(page, justified, 495)
  await page.addStyleTag({ content: alignmentCSS('justify') })
  const result = await page.evaluate(() => {
    const paragraph = document.querySelector('.tiptap > p')!
    const text = paragraph.firstChild as Text
    const range = document.createRange()
    let firstTop = 0
    let end = 0
    for (let index = 1; index <= text.data.length; index += 1) {
      range.setStart(text, index - 1)
      range.setEnd(text, index)
      const rect = range.getBoundingClientRect()
      if (index === 1) firstTop = rect.top
      if (Math.abs(rect.top - firstTop) > 1) break
      end = index
    }
    range.setStart(text, 0)
    range.setEnd(text, end)
    const firstLine = range.getBoundingClientRect()
    const box = paragraph.getBoundingClientRect()
    return {
      align: getComputedStyle(paragraph).textAlign,
      width: box.width,
      editorWidth: document.querySelector('.tiptap')!.getBoundingClientRect().width,
      firstLineRight: firstLine.right,
      boxRight: box.right,
      wrapped: end < text.data.length,
    }
  })
  expect(result.align).toBe('justify')
  expect(result.width).toBe(result.editorWidth)
  expect(result.wrapped).toBe(true)
  expect(result.firstLineRight).toBeCloseTo(result.boxRight, 0)
  await page.screenshot({
    path: resolve(snapshotDir, 'issue-49-align-justify.png'),
    fullPage: true,
    animations: 'disabled',
  })
})

test('上标、斜体与行内代码保持可见溢出且不被正文盒裁切', async ({ page }) => {
  await openEditor(page)
  await loadMarkdown(page, 'Palatino *fg* `code` 与脚注[^1] 共存。', 496)
  await page.evaluate(() => {
    document.documentElement.style.setProperty('--mdp-doc-font', '"Palatino", "Palatino Linotype", ui-serif, Georgia, serif')
    document.documentElement.style.setProperty('--mdp-line-height', '1')
  })
  const paragraph = page.locator('.tiptap p')
  await expect(paragraph.locator('em')).toHaveText('fg')
  await expect(paragraph.locator('code')).toHaveText('code')
  await expect(paragraph.locator('sup.raw-source-inline')).toBeVisible()
  await expect(paragraph).toHaveCSS('overflow', 'visible')
  await expect(paragraph.locator('code')).toHaveCSS('border-top-style', 'solid')
  await mkdir(snapshotDir, { recursive: true })
  await page.screenshot({
    path: resolve(snapshotDir, 'issue-49-inline-overflow-light.png'),
    fullPage: true,
    animations: 'disabled',
  })
})

test('中英混排与行内格式共享稳定行高且保留正文排版比例', async ({ page }) => {
  await openEditor(page)
  await loadMarkdown(page, '首先我输入**有**一段 English 文本，接着是中文。')
  const paragraph = page.locator('.tiptap p')
  const strong = paragraph.locator('strong')

  for (const font of [
    '-apple-system, BlinkMacSystemFont, "SF Pro Text", system-ui, sans-serif',
    'ui-serif, "New York", "Iowan Old Style", Georgia, serif',
    '"Avenir Next", Avenir, -apple-system, system-ui, sans-serif',
  ]) {
    const metrics = await page.evaluate(font => {
      document.documentElement.style.setProperty('--mdp-doc-font', font)
      const paragraph = document.querySelector('.tiptap p')!
      const strong = paragraph.querySelector('strong')!
      return {
        body: getComputedStyle(document.body).lineHeight,
        editor: getComputedStyle(document.querySelector('.tiptap')!).lineHeight,
        paragraph: getComputedStyle(paragraph).lineHeight,
        inline: getComputedStyle(strong).lineHeight,
      }
    }, font)
    expect(metrics.editor).toBe(metrics.body)
    expect(metrics.paragraph).toBe(metrics.body)
    expect(metrics.inline).toBe(metrics.body)
  }

  const end = await textPoint(paragraph, 7)
  await page.mouse.click(end.x, end.y)
  await expect(page.locator('.tiptap')).toHaveClass(/ProseMirror-focused/)
  await mkdir(snapshotDir, { recursive: true })
  await page.screenshot({
    path: resolve(snapshotDir, 'issue-49-cjk-caret-light.png'),
    fullPage: true,
    animations: 'disabled',
  })
  await expect(strong).toHaveText('有')
})

test('空表头与连续空行保持列界、点击区和活跃单元格清晰', async ({ page }) => {
  await openEditor(page)
  await mkdir(snapshotDir, { recursive: true })
  await loadMarkdown(page, '|  |  |\n| --- | --- |\n|  |  |\n|  |  |')

  const table = page.getByRole('table')
  const headers = table.getByRole('columnheader')
  const cells = table.getByRole('cell')
  await expect(headers).toHaveCount(2)
  await expect(cells).toHaveCount(4)
  await expect(table).toHaveCSS('width', /\d/)
  expect(await table.evaluate(element => getComputedStyle(element.parentElement!).width)).not.toBe('auto')

  for (const cell of [...await headers.all(), ...await cells.all()]) {
    const box = await cell.boundingBox()
    if (!box) throw new Error('Table cell has no layout box')
    expect(box.width).toBeGreaterThanOrEqual(80)
    expect(box.height).toBeGreaterThanOrEqual(38)
  }
  await expect(table).toHaveCSS('border-collapse', 'separate')
  await expect(table).toHaveCSS('border-spacing', '0px')
  await expect(headers.first()).toHaveCSS('border-top-width', '1px')
  await expect(headers.first()).toHaveCSS('border-bottom-width', '0px')
  await expect(headers.first()).toHaveCSS('border-inline-start-width', '0px')
  await expect(headers.last()).toHaveCSS('border-inline-end-width', '0px')
  await expect(cells.last()).toHaveCSS('border-bottom-width', '1px')
  const boundary = await headers.first().evaluate(cell => ({
    border: getComputedStyle(cell).borderInlineEndWidth,
    color: getComputedStyle(cell).borderInlineEndColor,
  }))
  await headers.first().click()
  await expect(headers.first()).toHaveClass(/is-active-cell/)
  await expect(page.locator('.is-active-cell')).toHaveCount(1)
  const active = await headers.first().evaluate(cell => ({
    background: getComputedStyle(cell).backgroundColor,
    outline: getComputedStyle(cell, '::after').borderTopWidth,
  }))
  for (const theme of ['light', 'dark'] as const) {
    await page.evaluate(theme => window.__taroEditor.setTheme(theme), theme)
    await page.screenshot({
      path: resolve(snapshotDir, `issue-49-empty-table-${theme}.png`),
      fullPage: true,
      animations: 'disabled',
    })
  }
  await page.evaluate(() => window.__taroEditor.setTheme('light'))
  expect(boundary.border).toBe('1px')
  expect(boundary.color).not.toBe('rgb(0, 0, 0)')
  expect(boundary.color).not.toBe('rgba(0, 0, 0, 0)')
  expect(active.background).toBe('rgba(0, 0, 0, 0)')
  expect(active.outline).toBe('1px')
})

test('拖动和点击宽表滚动条时保留单元格光标与页面位置', async ({ page }) => {
  await page.setViewportSize({ width: 740, height: 660 })
  await openEditor(page)
  // Reserve a track even when macOS hides overlay scrollbars.
  await page.addStyleTag({ content: `
    .tableWrapper::-webkit-scrollbar { height: 16px; background: silver; }
    .tableWrapper::-webkit-scrollbar-thumb { background: gray; }
  ` })
  const row = (text: string) => '|' + Array(10).fill(text).join('|') + '|'
  await loadMarkdown(page, [
    row('heading'), row('---'), ...Array.from({ length: 22 }, (_, i) => row('row' + i)),
  ].join('\n'))
  const wrapper = page.locator('.tableWrapper')
  const cell = page.locator('tr:nth-last-child(2) td').first()
  await cell.click()
  await expect(cell).toHaveClass(/is-active-cell/)
  const { x, y, top } = await wrapper.evaluate(element => {
    element.scrollIntoView({ block: 'end' })
    const rect = element.getBoundingClientRect()
    return { x: rect.left + 50, y: rect.bottom - 8, top: window.scrollY }
  })
  await page.mouse.move(x, y)
  await page.mouse.down()
  await page.mouse.move(x + 145, y, { steps: 12 })
  await page.mouse.up()
  const offset = () => wrapper.evaluate(element => element.scrollLeft)
  await expect.poll(offset).toBeGreaterThan(0)
  await expect(cell).toHaveClass(/is-active-cell/)
  expect(await page.evaluate(() => window.scrollY)).toBe(top)

  const left = await offset()
  await page.mouse.click(x, y)
  await expect.poll(offset).toBeLessThan(left)
  await expect(cell).toHaveClass(/is-active-cell/)
  expect(await page.evaluate(() => window.scrollY)).toBe(top)
})
