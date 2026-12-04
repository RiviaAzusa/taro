import { mkdir } from 'node:fs/promises'
import { join } from 'node:path'
import { expect, test, type Locator, type Page } from '@playwright/test'

const imageMarkdown = '![Mountain|384x120](./sample-image.svg "Mountain view")'
const above = 'Before — The trail starts in the valley.'
const below = 'Below — The trail continues along the ridge.'
const markdown = `${above}\n\n${imageMarkdown}\n\n${below}`
const mod = process.platform === 'darwin' ? 'Meta' : 'Control'

async function openDocument(page: Page) {
  await page.setViewportSize({ width: 900, height: 390 })
  await page.goto(process.env.TARO_EDITOR_BASE_URL!)
  await page.evaluate(markdown => window.__taroEditor.loadDocument({
    markdown, docVersion: 6, mode: 'wysiwyg',
  }), markdown)
  const image = page.getByRole('img', { name: 'Mountain' })
  await expect.poll(() => image.evaluate((element: HTMLImageElement) => element.naturalWidth)).toBeGreaterThan(0)
  return page.locator('.image-block')
}

async function textPoint(paragraph: Locator, offset: number) {
  return paragraph.evaluate((element, offset) => {
    const range = document.createRange()
    range.setStart(element.firstChild!, offset)
    range.setEnd(element.firstChild!, offset)
    const rect = range.getBoundingClientRect()
    return { x: rect.x, y: rect.y + rect.height / 2 }
  }, offset)
}

async function clipboardShortcut(page: Page, operation: 'copy' | 'cut') {
  await page.evaluate(operation => {
    const result = document.createElement('output')
    result.hidden = true
    result.id = 'clipboard-result'
    document.body.append(result)
    document.addEventListener(operation, event => {
      result.textContent = event.clipboardData?.getData('text/plain') ?? ''
    }, { once: true })
  }, operation)
  await page.keyboard.press(`${mod}+${operation === 'copy' ? 'c' : 'x'}`)
  const result = page.locator('#clipboard-result')
  await expect(result).toHaveText(new RegExp('Mountain'))
  return result.textContent()
}

for (const backwards of [false, true]) {
  test(`drag selection across an image ${backwards ? 'upward' : 'downward'}`, async ({ page }) => {
    const image = await openDocument(page)
    const start = await textPoint(page.getByText(above, { exact: true }), 9)
    const end = await textPoint(page.getByText(below, { exact: true }), 29)
    const [from, to] = backwards ? [end, start] : [start, end]
    await page.mouse.move(from.x, from.y)
    await page.mouse.down()
    await page.mouse.move(to.x, to.y, { steps: 32 })
    await page.mouse.up()

    expect(await page.evaluate(() => {
      const { from, to } = window.__taroEditor.captureSelectionBookmark()
      return { from, to }
    })).toEqual({ from: 10, to: above.length + 6 + 29 })
    await expect(image).toHaveClass(/taro-selected-block/)
    await expect(image).not.toHaveClass(/ProseMirror-selectednode/)
    await expect(image.locator('.image-resize-handle:visible')).toHaveCount(0)
    await expect(image.locator('.image-resize-size')).not.toHaveAttribute('data-width')
    expect(await image.evaluate(element => getComputedStyle(element, '::after').content)).toBe('""')

    const screenshotDir = process.env.TARO_D2_SCREENSHOTS
    if (screenshotDir && !backwards) {
      await mkdir(screenshotDir, { recursive: true })
      await page.screenshot({ path: join(screenshotDir, 'track-d2-image-select.png') })
    }

    expect(await clipboardShortcut(page, backwards ? 'cut' : 'copy'))
      .toBe(`${above.slice(9)}\n\n${imageMarkdown}\n\n${below.slice(0, 29)}`)
    if (!backwards) await page.keyboard.press('Backspace')
    await expect(image).toHaveCount(0)
    expect(await page.evaluate(() => window.__taroEditor.getMarkdown()))
      .toBe(above.slice(0, 9) + below.slice(29))
  })
}

test('Shift+Down spans the image and Delete removes the range', async ({ page }) => {
  const image = await openDocument(page)
  const start = await textPoint(page.getByText(above, { exact: true }), 9)
  await page.mouse.click(start.x, start.y)
  await page.keyboard.press('Shift+ArrowDown')
  await page.keyboard.press('Shift+ArrowDown')
  await expect(image).toHaveClass(/taro-selected-block/)
  await expect(image.locator('.image-resize-handle:visible')).toHaveCount(0)
  await page.keyboard.press('Delete')
  await expect(image).toHaveCount(0)
  expect(await page.evaluate(() => window.__taroEditor.getMarkdown())).toBe(above.slice(0, 9))
})
