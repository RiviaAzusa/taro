import { mkdir, readFile } from 'node:fs/promises'
import { resolve } from 'node:path'
import { fileURLToPath, pathToFileURL } from 'node:url'
import { expect, test, type Page } from '@playwright/test'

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
  const editor = page.getByLabel('Markdown 编辑器')
  await expect(editor.getByRole('heading', { name: 'Taro 编辑器内核', level: 1 })).toBeVisible()
  await expect(editor.locator('table')).toBeVisible()
  await expect(editor.locator('input[type="checkbox"]')).toHaveCount(4)
  await expect(editor.locator('img:not(.ProseMirror-separator)')).toBeVisible()
  await expect(editor.locator('.hljs-keyword').first()).toBeVisible()
  await expect(editor.locator('[data-raw-kind="mermaidOrMathFence"]')).toBeVisible()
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
  await page.evaluate(() => window.__taroEditor.loadDocument({ markdown: '# Original', docVersion: 30 }))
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

test('新建表格可点击输入并用 Tab 切换单元格', async ({ page }) => {
  await openEditor(page)
  expect(await page.evaluate(() => {
    const editor = window.__taroEditor
    editor.loadDocument({ markdown: '', mode: 'wysiwyg', docVersion: 50 })
    return editor.execCommand('insertTable', { rows: 2, columns: 2 })
  })).toBe(true)

  const table = page.getByRole('table')
  await expect(table.locator('[data-code-language="mermaid / math"]')).toHaveCount(0)
  const headers = table.getByRole('columnheader')
  const cells = table.getByRole('cell')
  await expect(headers).toHaveCount(2)
  await expect(cells).toHaveCount(2)

  await headers.nth(0).click()
  await page.keyboard.type('Key')
  await page.keyboard.press('Tab')
  await page.keyboard.type('Qty')
  await cells.nth(0).click()
  await page.keyboard.type('Tea')
  await page.keyboard.press('Tab')
  await page.keyboard.type('2')

  await expect(headers).toHaveText(['Key', 'Qty'])
  await expect(cells).toHaveText(['Tea', '2'])
  expect(await page.evaluate(() => window.__taroEditor.getMarkdown().trim()))
    .toBe('| Key | Qty |\n| --- | --- |\n| Tea | 2   |')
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
  const source = page.getByLabel('Markdown 源码')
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
