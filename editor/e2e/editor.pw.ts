import { mkdir } from 'node:fs/promises'
import { resolve } from 'node:path'
import { fileURLToPath } from 'node:url'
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
  await openEditor(page)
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
    await expect(page.locator('html')).toHaveAttribute('data-theme', theme)
    await page.screenshot({
      path: resolve(snapshotDir, `editor-${theme}.png`),
      fullPage: true,
      animations: 'disabled',
    })
  }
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
