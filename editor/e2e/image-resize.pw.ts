import { expect, test, type Page } from '@playwright/test'
import type { NativeEvent } from '../src/bridge/protocol.ts'

const source = '![Mountain|120x80](./sample-image.svg)'

declare global {
  interface Window {
    imageResizeEvents: NativeEvent[]
  }
}

async function openImage(page: Page, zoom = 1) {
  const url = process.env.TARO_EDITOR_BASE_URL
  if (!url) throw new Error('Vite preview URL is unavailable')
  await page.addInitScript(() => {
    window.imageResizeEvents = []
    window.webkit = { messageHandlers: { taroEditor: { postMessage: event => window.imageResizeEvents.push(event) } } }
  })
  await page.goto(url)
  await page.waitForFunction(() => Boolean(window.__taroEditor))
  await page.evaluate(({ source, zoom }) => {
    window.__taroEditor.loadDocument({ markdown: source, mode: 'wysiwyg', docVersion: 7 })
    window.__taroEditor.setZoom(zoom)
    window.imageResizeEvents.length = 0
  }, { source, zoom })
  const image = page.getByRole('img', { name: 'Mountain' })
  await expect.poll(() => image.evaluate((element: HTMLImageElement) => element.naturalWidth)).toBeGreaterThan(0)
  return image
}

async function changes(page: Page) {
  return page.evaluate(() => window.imageResizeEvents.filter(event => event.type === 'contentChanged'))
}

for (const [zoom, corner, delta] of [[1, 'se', 101], [1.5, 'nw', -60]] as const) {
  test(`drag ${corner} at zoom ${zoom} commits once and undoes with one shortcut`, async ({ page }) => {
    const image = await openImage(page, zoom)
    const block = page.locator('.image-block')
    const before = (await image.boundingBox())!
    await page.mouse.click(before.x - zoom, before.y + before.height / 2)
    await expect(block).not.toHaveClass(/ProseMirror-selectednode/)
    expect(await page.evaluate(() => {
      const image = document.querySelector('.image-block > img')!.getBoundingClientRect()
      const selection = document.getSelection()!
      return selection.isCollapsed && selection.getRangeAt(0).getBoundingClientRect().right <= image.left
    })).toBe(true)

    await image.click()
    await expect(block).toHaveClass(/ProseMirror-selectednode/)
    await expect(block.locator('.image-resize-handle:visible')).toHaveCount(4)
    const handle = (await block.locator(`[data-corner="${corner}"]`).boundingBox())!
    const x = handle.x + handle.width / 2
    const y = handle.y + handle.height / 2
    await page.mouse.move(x, y)
    await page.mouse.down()
    await page.mouse.move(x + delta, y, { steps: 4 })
    const width = Math.round(120 + Math.abs(delta) / zoom)
    const hint = block.locator('.image-resize-size')
    await expect(hint).toHaveAttribute('data-width', `${width} px`)
    const preview = (await image.boundingBox())!
    const naturalAspect = await image.evaluate((element: HTMLImageElement) => element.naturalWidth / element.naturalHeight)
    expect(preview.width).toBeCloseTo(width * zoom)
    expect(preview.width / preview.height).toBeCloseTo(naturalAspect)
    expect(await changes(page)).toHaveLength(0)
    await page.mouse.up()
    await expect(hint).not.toHaveAttribute('data-width', /./)
    expect(await changes(page)).toHaveLength(1)
    expect(await page.evaluate(() => window.__taroEditor.getMarkdown())).toBe(`![Mountain|${width}](./sample-image.svg)`)

    await page.keyboard.press(process.platform === 'darwin' ? 'Meta+z' : 'Control+z')
    expect(await page.evaluate(() => window.__taroEditor.getMarkdown())).toBe(source)
    expect((await image.boundingBox())!.height).toBeCloseTo(80 * zoom)
  })
}

test('Escape cancels the preview and read mode hides handles and ignores double-click', async ({ page }) => {
  const image = await openImage(page)
  await image.click()
  const handle = (await page.locator('[data-corner="ne"]').boundingBox())!
  await page.mouse.move(handle.x + 4, handle.y + 4)
  await page.mouse.down()
  await page.mouse.move(handle.x + 54, handle.y + 4)
  await expect(image).toHaveCSS('width', '170px')
  await page.keyboard.press('Escape')
  await page.mouse.up()
  await expect(image).toHaveCSS('width', '120px')
  await expect(image).toHaveCSS('height', '80px')
  expect(await changes(page)).toHaveLength(0)

  await image.dblclick()
  const event = await page.evaluate(() => window.imageResizeEvents.find(event => event.type === 'imageSizeClicked'))
  expect(event?.payload).toMatchObject({ docVersion: 7, target: { docVersion: 7, pos: 1, kind: 'image' }, width: 120, naturalWidth: expect.any(Number) })
  if (event?.type !== 'imageSizeClicked') throw new Error('Image size event is missing')
  expect(event.payload.rect.width).toBe(120)
  expect(event.payload.rect.height).toBe(80)

  await page.evaluate(() => {
    window.__taroEditor.setMode('readonly')
    window.imageResizeEvents.length = 0
  })
  await image.dblclick()
  await expect(page.locator('.image-resize-handle:visible')).toHaveCount(0)
  expect(await page.evaluate(() => window.imageResizeEvents.some(event => event.type === 'imageSizeClicked'))).toBe(false)
})
