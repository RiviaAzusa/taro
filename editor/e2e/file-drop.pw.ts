import { expect, test } from '@playwright/test'

test('文件落点插入相对链接，图片批量撤销并拒绝过期落点', async ({ page }) => {
  await page.goto(process.env.TARO_EDITOR_BASE_URL!)
  await page.waitForFunction(() => window.__taroEditor)
  await page.evaluate(() => window.__taroEditor.loadDocument({ markdown: 'AB', docVersion: 72, mode: 'wysiwyg' }))
  const point = await page.locator('.tiptap p').evaluate(p => {
    const range = document.createRange()
    range.setStart(p.firstChild!, 0)
    range.setEnd(p.firstChild!, 1)
    const rect = range.getBoundingClientRect()
    return { x: rect.right, y: rect.top + rect.height / 2 }
  })
  const target = await page.evaluate(({ x, y }) => window.__taroEditor.dropTarget(x, y), point)
  expect(target?.bookmark).toMatchObject({ from: 2, to: 2, docVersion: 72 })
  expect(target?.height).toBeGreaterThan(0)
  const result = await page.evaluate(bookmark => {
    const editor = window.__taroEditor
    const link = editor.applyAtBookmark(bookmark, { type: 'insertLink', text: 'API Guide', href: '../docs/API%20Guide.md' })
    const stale = editor.applyAtBookmark(bookmark, { type: 'insertImage', src: 'assets/old.png' })
    return { link, stale, markdown: editor.getMarkdown() }
  }, target!.bookmark)
  expect(result).toEqual({ link: true, stale: false, markdown: 'A[API Guide](../docs/API%20Guide.md)B' })
  await page.evaluate(({ x, y }) => {
    const editor = window.__taroEditor
    const { bookmark } = editor.dropTarget(x, y)!
    editor.applyAtBookmark(bookmark, { type: 'insertImage', src: 'assets/a.png', additionalSources: ['assets/b.png'] })
  }, point)
  await expect(page.locator('.tiptap img')).toHaveCount(2)
  await page.evaluate(() => window.__taroEditor.execCommand('undo'))
  expect(await page.evaluate(() => window.__taroEditor.getMarkdown())).toBe(result.markdown)
  expect(await page.evaluate(({ x, y }) => {
    window.__taroEditor.setMode('readonly')
    return window.__taroEditor.dropTarget(x, y)
  }, point)).toBeNull()
})

test('源码落点按行列定位并保留 WebKit 撤销', async ({ page }) => {
  await page.goto(process.env.TARO_EDITOR_BASE_URL!)
  await page.waitForFunction(() => window.__taroEditor)
  await page.evaluate(() => window.__taroEditor.loadDocument({ markdown: 'ABC\nDEF', docVersion: 73, mode: 'source' }))
  const source = page.locator('#source')
  const target = await source.evaluate(element => {
    const rect = element.getBoundingClientRect()
    const style = getComputedStyle(element)
    return window.__taroEditor.dropTarget(rect.left + parseFloat(style.paddingLeft) + 1,
      rect.top + parseFloat(style.paddingTop) + parseFloat(style.lineHeight) * 1.5)
  })
  expect(target?.bookmark).toMatchObject({ from: 4, to: 4, mode: 'source' })
  await page.evaluate(bookmark => window.__taroEditor.applyAtBookmark(bookmark, {
    type: 'insertLink', text: 'Guide', href: 'Guide.md',
  }), target!.bookmark)
  await expect(source).toHaveValue('ABC\n[Guide](Guide.md)DEF')
  await page.keyboard.press('Meta+z')
  await expect(source).toHaveValue('ABC\nDEF')
})
