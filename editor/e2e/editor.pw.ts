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
