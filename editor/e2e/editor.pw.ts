import { mkdir, readFile } from 'node:fs/promises'
import { resolve } from 'node:path'
import { fileURLToPath, pathToFileURL } from 'node:url'
import { expect, test, type Locator, type Page } from '@playwright/test'

const editorRoot = fileURLToPath(new URL('../', import.meta.url))
const snapshotDir = resolve(
  process.env.TARO_EDITOR_SNAPSHOT_DIR ?? resolve(editorRoot, '../build/editor-snapshots'),
)

async function openEditor(page: Page) {
  const baseURL = process.env.TARO_EDITOR_BASE_URL
  if (!baseURL) throw new Error('Vite preview URL is unavailable')
  await page.goto(baseURL)
  await page.waitForFunction(() => window.__taroEditor?.getOutline().items.length >= 5)
}

test('丰富样例在浅色与深色主题下清晰渲染并输出截图', async ({ page }) => {
  const distributionHTML = await readFile(resolve(editorRoot, 'dist/index.html'), 'utf8')
  expect(distributionHTML).not.toContain('type="module"')
  expect(distributionHTML).not.toContain('crossorigin')
  expect(distributionHTML).toContain('<script defer src="./assets/')
  expect(distributionHTML).toContain('id="mdp-theme-overrides"')
  expect(distributionHTML).toContain('id="mdp-reader-layout"')

  await openEditor(page)
  await expect(page.locator('.chrome, .statusbar')).toHaveCount(0)
  expect(await page.evaluate(() => Array.from(document.head.children).slice(-2).map(element => element.id))).toEqual([
    'mdp-theme-overrides',
    'mdp-reader-layout',
  ])
  const editor = page.getByRole('textbox', { name: 'Markdown editor' })
  await expect(editor.getByRole('heading', { name: 'Taro 编辑器内核', level: 1 })).toBeVisible()
  await expect(editor.locator('table')).toBeVisible()
  await expect(editor.locator('input[type="checkbox"]')).toHaveCount(4)
  await expect(editor.locator('img:not(.ProseMirror-separator)')).toBeVisible()
  await expect(editor.locator('.hljs-keyword').first()).toBeVisible()
  await expect(editor.locator('.mermaid-preview > svg')).toBeVisible()
  await page.evaluate(() => document.fonts.ready.then(() => undefined))

  const result = await page.evaluate(() => window.__taroEditor.find('编辑器内核'))
  expect(result.total).toBeGreaterThan(0)
  await expect(editor.locator('.taro-find-active')).toBeVisible()
  await mkdir(snapshotDir, { recursive: true })

  for (const theme of ['light', 'dark'] as const) {
    await page.evaluate(theme => window.__taroEditor.setTheme(theme), theme)
    await expect(page.locator('html')).toHaveAttribute('data-mdp-color-scheme', theme)
    await expect(page.locator('html')).toHaveCSS(
      'background-color',
      theme === 'light' ? 'rgb(255, 255, 255)' : 'rgb(28, 28, 28)',
    )
    await page.screenshot({
      path: resolve(snapshotDir, `editor-${theme}.png`),
      fullPage: true,
      animations: 'disabled',
    })
  }
})

test('离线 file URL 可直接加载 classic IIFE bundle', async ({ page }) => {
  const errors: string[] = []
  page.on('pageerror', error => errors.push(error.message))
  await page.goto(pathToFileURL(resolve(editorRoot, 'dist/index.html')).href)
  await page.waitForFunction(() => window.__taroEditor?.getOutline().items.length >= 5)
  await expect(page.getByRole('heading', { name: 'Taro 编辑器内核', level: 1 })).toBeVisible()
  expect(errors).toEqual([])
})

test('宿主嵌入态使用透明画布且没有 Web 控件', async ({ page }) => {
  await page.addInitScript(() => {
    window.webkit = { messageHandlers: { taroEditor: { postMessage() {} } } }
  })
  const baseURL = process.env.TARO_EDITOR_BASE_URL
  if (!baseURL) throw new Error('Vite preview URL is unavailable')
  await page.goto(baseURL)
  await page.waitForFunction(() => window.__taroEditor)
  await expect(page.locator('.chrome, .statusbar, button')).toHaveCount(0)
  await expect(page.locator('html')).toHaveCSS('background-color', 'rgba(0, 0, 0, 0)')
  await expect(page.locator('body')).toHaveCSS('background-color', 'rgba(0, 0, 0, 0)')
})

test('读取大纲后的浏览器 DOM 观察周期保持标题节点和 Markdown 原样', async ({ page }) => {
  await openEditor(page)
  const markdown = '# One\n\n**a `code` b**\n\n## Two\n'
  const result = await page.evaluate(async markdown => {
    const editEvents: string[] = []
    window.webkit = {
      messageHandlers: {
        taroEditor: {
          postMessage(message) {
            if ((message.type === 'dirtyChanged' || message.type === 'contentChanged') && message.payload.docVersion === 29) {
              editEvents.push(message.type)
            }
          },
        },
      },
    }
    const bridge = window.__taroEditor
    const headingNodes = () => [...document.querySelectorAll('.tiptap :is(h1, h2)')]
    bridge.loadDocument({ markdown, docVersion: 29 })
    const headings = headingNodes()
    const outlineLength = bridge.getOutline().items.length
    const jumped = bridge.scrollToHeading(1)
    await new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)))
    const currentHeadings = headingNodes()
    return {
      editEvents, outlineLength, jumped,
      sameHeadings: headings.length === 2 && currentHeadings.length === headings.length
        && currentHeadings.every((heading, index) => heading === headings[index]),
      dirty: bridge.getState().dirty,
      markdown: bridge.getMarkdown(),
    }
  }, markdown)

  expect(result).toEqual({ editEvents: [], outlineLength: 2, jumped: true, sameHeadings: true, dirty: false, markdown })
})

test('宿主重载在组合和草稿期间保留画面，Undo 后接纳最新版本', async ({ page }) => {
  await openEditor(page)
  await page.evaluate(() => window.__taroEditor.loadDocument({ markdown: '# Original', docVersion: 30, mode: 'wysiwyg' }))
  const heading = page.getByRole('heading', { name: 'Original' })
  const editor = page.locator('.tiptap')
  await heading.click()
  const reload = (markdown: string) => page.evaluate(markdown => window.__taroEditor.applyExternalReload({
    markdown, expectedDocVersion: 30, docVersion: 31,
  }), markdown)

  await editor.dispatchEvent('compositionstart')
  expect(await reload('# External')).toEqual({ applied: false, reason: 'composing' })
  await expect(heading).toBeVisible()
  await editor.dispatchEvent('compositionend')
  await page.waitForFunction(() => !window.__taroEditor.getState().isComposing)
  await page.keyboard.type(' draft')
  expect(await reload('# External again')).toEqual({ applied: false, reason: 'dirty' })
  await expect(editor).toContainText('draft')
  await mkdir(snapshotDir, { recursive: true })
  await page.screenshot({ path: resolve(snapshotDir, 'hot-reload-draft.png') })

  expect(await page.evaluate(() => window.__taroEditor.execCommand('undo'))).toBe(true)
  await expect(heading).toBeVisible()
  expect(await reload('# Latest external')).toEqual({ applied: true })
  await expect(page.getByRole('heading', { name: 'Latest external' })).toBeVisible()
  await page.screenshot({ path: resolve(snapshotDir, 'hot-reload-applied.png') })
})

test('跨目录改名会重新请求相对图片并保持 Markdown 原样', async ({ page }) => {
  const picture = Buffer.from('R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7', 'base64')
  await page.route('**/picture.gif', route => route.fulfill({ contentType: 'image/gif', body: picture }))
  await openEditor(page)
  await page.evaluate(() => window.__taroEditor.loadDocument({
    markdown: '![Relative picture](picture.gif)',
    docVersion: 45,
    baseUrl: new URL('/original/', window.location.href).href,
  }))
  const image = page.getByRole('img', { name: 'Relative picture' })
  const loadedPath = () => image.evaluate(node => {
    const picture = node as HTMLImageElement
    return picture.naturalWidth ? new URL(picture.currentSrc).pathname : ''
  })
  await expect.poll(loadedPath).toBe('/original/picture.gif')

  await page.evaluate(() => window.__taroEditor.setAssetBaseUrl(new URL('/moved/', window.location.href).href))
  await expect.poll(loadedPath).toBe('/moved/picture.gif')
  expect(await page.evaluate(() => window.__taroEditor.getMarkdown())).toBe('![Relative picture](picture.gif)')
  expect(await page.evaluate(() => window.__taroEditor.getState().docVersion)).toBe(45)
})

test('新建 2×2 表格紧凑呈现并支持高亮与完整键盘导航', async ({ page }) => {
  await openEditor(page)
  expect(await page.evaluate(() => {
    const editor = window.__taroEditor
    editor.loadDocument({ markdown: '', mode: 'wysiwyg', docVersion: 50 })
    return editor.execCommand('insertTable')
  })).toBe(true)

  const table = page.getByRole('table')
  const headers = table.getByRole('columnheader')
  const cells = table.getByRole('cell')
  await expect(headers).toHaveCount(2)
  await expect(cells).toHaveCount(2)
  await expect(headers).toHaveText(['Column 1', 'Column 2'])
  await expect(cells).toHaveText(['', ''])
  expect(await page.evaluate(() => window.__taroEditor.getMarkdown().trim()))
    .toBe('| Column 1 | Column 2 |\n| --- | --- |\n|  |  |')

  const tableBox = await table.boundingBox()
  if (!tableBox) throw new Error('Table has no layout box')
  expect(tableBox.width).toBeLessThan(400)
  const columnWidths = await headers.evaluateAll(columns => (
    columns.map(column => column.getBoundingClientRect().width)
  ))
  for (const width of columnWidths) expect(width).toBeGreaterThanOrEqual(80)
  const widthDifference = Math.max(...columnWidths) - Math.min(...columnWidths)
  expect(Math.round(widthDifference)).toBeLessThanOrEqual(2)
  await expect(table).toHaveCSS('margin-top', '0px')
  await expect(table.locator('..')).toHaveCSS('margin-top', '0px')
  await expect(cells.first()).toHaveClass(/is-active-cell/)
  const activeBackground = await cells.first().evaluate(cell => getComputedStyle(cell).backgroundColor)
  expect(activeBackground).not.toBe('transparent')
  expect(activeBackground).not.toBe('rgba(0, 0, 0, 0)')
  await mkdir(snapshotDir, { recursive: true })
  await page.screenshot({ path: resolve(snapshotDir, 'table-after.png'), fullPage: true, animations: 'disabled' })

  const clickColumn = async (row: Locator, column: number) => {
    const cell = row.nth(column)
    const cellBox = await cell.boundingBox()
    if (!cellBox) throw new Error('Table cell has no layout box')
    await page.mouse.click(
      cellBox.x + cellBox.width / 2,
      cellBox.y + cellBox.height / 2,
    )
    await expect(cell).toHaveClass(/is-active-cell/)
    await expect(page.locator('.is-active-cell')).toHaveCount(1)
  }
  for (const column of [0, 1]) await clickColumn(headers, column)
  for (const column of [0, 1]) await clickColumn(cells, column)

  await clickColumn(cells, 0)
  await page.keyboard.type('Tea')
  await page.keyboard.press('Tab')
  await expect(cells.nth(1)).toHaveClass(/is-active-cell/)
  await page.keyboard.type('2')
  await page.keyboard.press('Enter')
  await expect(table.getByRole('row')).toHaveCount(3)
  await expect(cells).toHaveCount(4)
  await expect(cells.nth(2)).toHaveClass(/is-active-cell/)

  await page.keyboard.press('Tab')
  await expect(cells.nth(3)).toHaveClass(/is-active-cell/)
  await page.keyboard.press('Shift+Tab')
  await expect(cells.nth(2)).toHaveClass(/is-active-cell/)
  await page.keyboard.press('Shift+Enter')
  await expect(cells.nth(2)).toHaveClass(/is-active-cell/)
  await expect(cells.nth(2).locator('br:not(.ProseMirror-trailingBreak)')).toHaveCount(1)
  await expect(headers).toHaveText(['Column 1', 'Column 2'])
  await expect(cells.nth(0)).toHaveText('Tea')
  await expect(cells.nth(1)).toHaveText('2')

  await page.evaluate(() => {
    if (document.activeElement instanceof HTMLElement) document.activeElement.blur()
  })
  await expect(page.locator('.is-active-cell')).toHaveCount(0)
  await clickColumn(cells, 3)
})

test('十列表格在表格外盒横向滚动且不撑破页面', async ({ page }) => {
  await openEditor(page)
  expect(await page.evaluate(() => {
    const editor = window.__taroEditor
    editor.loadDocument({ markdown: '', mode: 'wysiwyg', docVersion: 50 })
    return editor.execCommand('insertTable', { rows: 2, columns: 10 })
  })).toBe(true)

  const table = page.getByRole('table')
  const headers = table.getByRole('columnheader')
  const cells = table.getByRole('cell')
  await expect(headers).toHaveCount(10)
  await expect(cells).toHaveCount(10)
  await expect(headers.last()).toHaveText('Column 10')
  const overflow = await table.evaluate(element => {
    const wrapper = element.parentElement!
    return {
      overflowX: getComputedStyle(wrapper).overflowX,
      clientWidth: wrapper.clientWidth,
      scrollWidth: wrapper.scrollWidth,
      tableWidth: element.getBoundingClientRect().width,
      documentWidth: document.documentElement.scrollWidth,
      viewportWidth: window.innerWidth,
    }
  })
  expect(overflow.overflowX).toBe('auto')
  expect(overflow.scrollWidth).toBeGreaterThan(overflow.clientWidth)
  expect(overflow.tableWidth).toBeGreaterThan(overflow.clientWidth)
  expect(overflow.documentWidth).toBeLessThanOrEqual(overflow.viewportWidth)

  await cells.last().click()
  await expect(cells.last()).toHaveClass(/is-active-cell/)
  await page.keyboard.type('Tail')
  await expect(cells.last()).toHaveText('Tail')
  expect(await page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth)).toBe(true)
})

test('任务复选框在不同字号与行距下对齐首行文字', async ({ page }) => {
  await openEditor(page)
  const markdown = [
    '- [ ] 中英文 mixed alignment：复选框应与第一行文字垂直居中，长内容折行后仍然对齐第一行。Adding enough English text makes this task wrap onto another line.',
    '- [x] 已完成任务',
    '',
    '  后续段落保持自然间距。',
  ].join('\n')
  await page.evaluate(markdown => window.__taroEditor.loadDocument({
    markdown, docVersion: 51, mode: 'wysiwyg',
  }), markdown)
  const items = page.locator('.tiptap li[data-checked]')
  await expect(items).toHaveCount(2)

  for (const fontSize of [13, 15, 20]) {
    for (const lineHeight of [1, 1.6, 2]) {
      const metrics = await page.evaluate(({ fontSize, lineHeight }) => {
        document.body.style.fontSize = `${fontSize}px`
        document.documentElement.style.setProperty('--mdp-line-height', String(lineHeight))
        return [...document.querySelectorAll<HTMLLIElement>('.tiptap li[data-checked]')].map(item => {
          const input = item.querySelector<HTMLInputElement>(':scope > label > input')!
          const label = item.querySelector<HTMLLabelElement>(':scope > label')!
          const paragraph = item.querySelector<HTMLParagraphElement>(':scope > div > p:first-child')!
          const text = paragraph.firstChild!
          const range = document.createRange()
          range.setStart(text, 0)
          range.setEnd(text, 1)
          const inputRect = input.getBoundingClientRect()
          const textRect = range.getBoundingClientRect()
          return {
            delta: inputRect.top + inputRect.height / 2 - textRect.top - textRect.height / 2,
            labelHeight: label.getBoundingClientRect().height,
            lineHeight: parseFloat(getComputedStyle(paragraph).lineHeight),
            paragraphHeight: paragraph.getBoundingClientRect().height,
            firstMarginTop: getComputedStyle(paragraph).marginTop,
            laterMarginTop: getComputedStyle(item.querySelector(':scope > div > p:nth-child(2)') ?? paragraph).marginTop,
          }
        })
      }, { fontSize, lineHeight })

      for (const [index, metric] of metrics.entries()) {
        expect(Math.abs(metric.delta), `${fontSize}px / ${lineHeight} / task ${index}`).toBeLessThanOrEqual(0.75)
        expect(Math.abs(metric.labelHeight - metric.lineHeight)).toBeLessThanOrEqual(0.1)
        expect(metric.firstMarginTop).toBe('0px')
      }
      expect(metrics[0]!.paragraphHeight).toBeGreaterThan(metrics[0]!.lineHeight * 1.5)
      expect(metrics[1]!.laterMarginTop).toBe('12px')
    }
  }
})

test('引用、嵌套、有序与任务列表共享相对定位且布局不变', async ({ page }) => {
  await openEditor(page)
  const markdown = [
    '> - 引用第一项',
    '> - 引用第二项',
    '',
    '1. 有序第一项',
    '2. 有序第二项',
    '',
    '- 父项',
    '  - 嵌套第一项',
    '  - 嵌套第二项',
    '',
    '- [ ] 任务项',
  ].join('\n')
  await page.evaluate(markdown => window.__taroEditor.loadDocument({
    markdown, docVersion: 52, mode: 'wysiwyg',
  }), markdown)

  const lists = page.locator('.tiptap ul, .tiptap ol')
  await expect(lists).toHaveCount(5)
  expect(await lists.evaluateAll(elements => (
    elements.every(element => getComputedStyle(element).position === 'relative')
  ))).toBe(true)
  await expect(page.locator('.tiptap blockquote ul > li')).toHaveCount(2)
  await expect(page.locator('.tiptap ol > li')).toHaveCount(2)
  await expect(page.locator('.tiptap li[data-checked]')).toHaveCount(1)

  const nested = page.locator('.tiptap ul:not([data-type]) ul')
  await expect(nested.locator(':scope > li')).toHaveCount(2)
  const indentation = await nested.evaluate(list => ({
    nested: list.querySelector(':scope > li > p')!.getBoundingClientRect().left,
    parent: list.parentElement!.querySelector(':scope > p')!.getBoundingClientRect().left,
    padding: getComputedStyle(list).paddingInlineStart,
  }))
  expect(indentation.nested).toBeGreaterThan(indentation.parent)
  expect(indentation.padding).toBe('31.5px')
  expect(await page.evaluate(() => window.__taroEditor.getMarkdown())).toBe(markdown)
})

test('readonly、source 与 find 高亮遵循桥接状态', async ({ page }) => {
  await openEditor(page)
  const initial = await page.evaluate(() => window.__taroEditor.getMarkdown())
  const findResult = await page.evaluate(() => window.__taroEditor.find('Frontmatter'))
  expect(findResult.total).toBeGreaterThan(0)
  await expect(page.locator('.taro-find-match').first()).toBeVisible()

  await page.evaluate(() => window.__taroEditor.setMode('readonly'))
  await expect(page.locator('.tiptap')).toHaveAttribute('contenteditable', 'false')
  await expect(page.locator('.taro-find-match').first()).toBeVisible()

  await page.evaluate(() => window.__taroEditor.setMode('source'))
  const source = page.getByRole('textbox', { name: 'Markdown source' })
  await expect(source).toBeVisible()
  await expect(source).toHaveValue(initial)
  expect(await page.evaluate(() => window.__taroEditor.getState().dirty)).toBe(false)

  await page.evaluate(() => window.__taroEditor.setMode('wysiwyg'))
  await expect(page.locator('.tiptap')).toHaveAttribute('contenteditable', 'true')
  expect(await page.evaluate(() => window.__taroEditor.getMarkdown())).toBe(initial)
})

test('长文档滚动准确上报当前章节，点击平滑跳转不高亮中间章节', async ({ page }) => {
  type ActiveHeadingEvent = { docVersion: number; index: number }
  type EventWindow = Window & { __activeHeadingEvents: ActiveHeadingEvent[] }
  await openEditor(page)
  await page.evaluate(() => {
    const events: ActiveHeadingEvent[] = []
    Object.assign(window, { __activeHeadingEvents: events })
    window.webkit = {
      messageHandlers: {
        taroEditor: {
          postMessage(message) {
            if (message.type === 'activeHeadingChanged') events.push(message.payload)
          },
        },
      },
    }
  })
  const markdown = Array.from({ length: 24 }, (_, section) => [
    `# Section ${section}`,
    ...Array.from({ length: 12 }, (__, paragraph) => (
      `Section ${section}, paragraph ${paragraph}. Scrolling through this long document keeps its outline in sync.`
    )),
  ].join('\n\n')).join('\n\n')
  await page.evaluate(markdown => window.__taroEditor.loadDocument({
    markdown, docVersion: 60, mode: 'wysiwyg',
  }), markdown)
  await page.waitForFunction(() => window.__taroEditor.getOutline().items.length === 24)

  const activeIndex = () => page.evaluate(() => window.__taroEditor.getActiveHeading())
  const activeEvents = () => page.evaluate(() => (window as unknown as EventWindow).__activeHeadingEvents)
  const scrollPastHeading = (index: number) => page.evaluate(index => {
    const row = document.querySelectorAll<HTMLElement>('.tiptap :is(h1, h2, h3, h4, h5, h6)')[index]!
    window.scrollTo({ top: row.getBoundingClientRect().top + window.scrollY + 120, behavior: 'instant' })
  }, index)

  await expect.poll(activeIndex).toBe(0)
  await scrollPastHeading(8)
  await expect.poll(activeIndex).toBe(8)
  await expect.poll(async () => (await activeEvents()).at(-1)).toEqual({ docVersion: 60, index: 8 })

  await page.evaluate(() => window.__taroEditor.setMode('readonly'))
  await scrollPastHeading(12)
  await expect.poll(activeIndex).toBe(12)
  await page.evaluate(() => window.scrollTo({ top: document.documentElement.scrollHeight, behavior: 'instant' }))
  await expect.poll(activeIndex).toBe(23)
  await expect.poll(async () => (await activeEvents()).at(-1)).toEqual({ docVersion: 60, index: 23 })

  const eventCount = (await activeEvents()).length
  expect(await page.evaluate(() => window.__taroEditor.scrollToHeading(0))).toBe(true)
  await expect.poll(activeIndex).toBe(0)
  await page.waitForFunction(() => window.scrollY <= 1)
  await page.waitForTimeout(1250)
  expect((await activeEvents()).slice(eventCount).map(event => event.index)).toEqual([0])
})

for (const mode of ['wysiwyg', 'source'] as const) {
  test(`图片批量回插在 ${mode} 中保持顺序并可一次撤销`, async ({ page }) => {
    await openEditor(page)
    const images = ['assets/A%20%29.png', 'assets/B.gif']
    await page.evaluate(mode => {
      window.__taroEditor.loadDocument({ markdown: 'before selection after', docVersion: 73, mode })
      if (mode === 'source') {
        document.querySelector<HTMLTextAreaElement>('#source')!.setSelectionRange(7, 16)
      } else {
        document.querySelector<HTMLElement>('.tiptap')!.focus()
        const text = document.querySelector('.tiptap p')!.firstChild!
        window.getSelection()!.setBaseAndExtent(text, 7, text, 16)
      }
    }, mode)
    if (mode === 'wysiwyg') {
      await page.waitForFunction(() => window.__taroEditor.getState().selectionText === 'selection')
    }
    const result = await page.evaluate(({ mode, images }) => {
      const editor = window.__taroEditor
      const bookmark = editor.captureSelectionBookmark()
      const action = { type: 'insertImage' as const, src: images[0]!, additionalSources: images.slice(1), alt: '' }
      const before = editor.getMarkdown()
      const inserted = editor.applyAtBookmark(bookmark, action)
      const stale = editor.applyAtBookmark(bookmark, action)
      const rendered = Array.from(document.querySelectorAll('.tiptap img[src]'), node => node.getAttribute('src'))
      const dirty = editor.getState().dirty
      const edited = editor.getMarkdown()
      if (mode === 'wysiwyg') editor.execCommand('undo')
      else document.execCommand('undo')
      return { before, inserted, stale, rendered, dirty, edited, undone: editor.getMarkdown() }
    }, { mode, images })
    expect(result.inserted).toBe(true)
    expect(result.stale).toBe(false)
    expect(result.dirty).toBe(true)
    expect(result.edited.trimEnd()).toBe(`before ![](${images[0]}) ![](${images[1]}) after`)
    expect(result.undone).toBe(result.before)
    if (mode === 'wysiwyg') expect(result.rendered).toEqual(images)
  })
}

for (const mode of ['wysiwyg', 'source'] as const) {
  test(`删除唯一查找结果后同步原生计数（${mode}）`, async ({ page }) => {
    await openEditor(page)
    const updates: Array<import('../src/bridge/protocol.ts').NativeEventPayloads['findResultChanged']> = []
    await page.exposeFunction('recordFindUpdate', (result: typeof updates[number]) => updates.push(result))
    await page.evaluate(mode => {
      const record = (window as Window & { recordFindUpdate?: (payload: unknown) => void }).recordFindUpdate!
      window.webkit = {
        messageHandlers: { taroEditor: { postMessage(event) {
          if (event.type === 'findResultChanged') record(event.payload)
        } } },
      }
      window.__taroEditor.loadDocument({ markdown: 'needle', mode, docVersion: 83 })
      window.__taroEditor.find('needle', {}, 12)
    }, mode)
    await expect.poll(() => updates.at(-1)).toEqual({ docVersion: 83, queryId: 12, total: 1, activeIndex: 0 })

    const editor = page.locator(mode === 'source' ? '#source' : '.tiptap')
    await editor.press('Meta+a')
    await editor.press('Backspace')
    await expect.poll(() => updates.at(-1)).toEqual({ docVersion: 83, queryId: 12, total: 0, activeIndex: -1 })
    await expect(page.locator('.taro-find-match')).toHaveCount(0)
  })
}

test('默认主题引用首标题留白、竖线缩进与粗体字重保持一致', async ({ page }) => {
  await openEditor(page)
  const markdown = [
    '## 标题',
    '',
    '- 列表项',
    '',
    '```python',
    'print(1)',
    '```',
    '',
    '> ### 引用里的三级标题',
    '>',
    '> 支持 **粗体** 文本。',
  ].join('\n')
  await page.evaluate(markdown => window.__taroEditor.loadDocument({
    markdown, docVersion: 89, mode: 'wysiwyg',
  }), markdown)

  const metrics = await page.evaluate(() => {
    const quote = document.querySelector('.tiptap blockquote')!
    const quoteHeading = quote.querySelector('h3')!
    const strong = quote.querySelector('strong')!
    const code = document.querySelector('.tiptap pre > .code-toolbar + code')!
    const bar = getComputedStyle(quote, '::before')
    return {
      quoteHeadingMarginTop: getComputedStyle(quoteHeading).marginTop,
      barInset: Number.parseFloat(bar.insetInlineStart),
      barRadius: bar.borderRadius,
      strongWeight: getComputedStyle(strong).fontWeight,
      codeMarginTop: Number.parseFloat(getComputedStyle(code).marginTop),
    }
  })

  expect(metrics.quoteHeadingMarginTop).toBe('0px')
  expect(metrics.barInset).toBeGreaterThan(0)
  expect(metrics.barRadius).toBe('999px')
  expect(metrics.strongWeight).toBe('600')
  expect(metrics.codeMarginTop).toBeGreaterThan(0)
})
