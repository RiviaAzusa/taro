import { expect, test, type Page } from '@playwright/test'
import type { EditorMode } from '../src/bridge/protocol.ts'

const lastLine = 'The last line.'
const markdown = [
  '# First',
  ...Array.from({ length: 36 }, (_, index) => `Paragraph ${index + 1}.`),
  '## Last section',
  lastLine,
].join('\n\n')

async function load(page: Page, text: string, mode: EditorMode, zoom: number) {
  await page.evaluate(({ markdown, mode, zoom }) => {
    const bridge = window.__taroEditor
    bridge.setZoom(zoom)
    bridge.loadDocument({ markdown, mode, docVersion: 93 })
  }, { markdown: text, mode, zoom })
}

function expectCentered(top: number, height: number, viewport: number) {
  expect(Math.abs(top + height / 2 - viewport / 2)).toBeLessThan(4)
}

for (const zoom of [0.8, 1, 1.5]) {
  test(`滚到底部时三种模式的末行均居中（缩放 ${zoom}）`, async ({ page }) => {
    const viewport = 700
    await page.setViewportSize({ width: 1000, height: viewport })
    await page.goto(process.env.TARO_EDITOR_BASE_URL!)
    await load(page, markdown, 'wysiwyg', zoom)
    const editor = page.locator('.tiptap')
    const last = editor.getByText(lastLine, { exact: true })
    const activeHeading = () => page.evaluate(() => window.__taroEditor.getActiveHeading())
    const scrollToBottom = () => page.evaluate(() => {
      window.scrollTo(0, document.scrollingElement!.scrollHeight)
      return window.scrollY
    })

    const bottom = await scrollToBottom()
    expect(bottom).toBeGreaterThan(0)
    expect(await activeHeading()).toBe(1)
    const line = (await last.boundingBox())!
    expectCentered(line.y, line.height, viewport)
    await page.mouse.click(line.x + line.width / 2, viewport * 0.8)
    await expect(editor).toBeFocused()
    expect(await last.evaluate(element => {
      const selection = document.getSelection()!
      return selection.isCollapsed && selection.anchorNode === element.firstChild
        && selection.anchorOffset === element.textContent!.length
    })).toBe(true)
    expect(await page.evaluate(() => window.scrollY)).toBe(bottom)

    await page.evaluate(() => window.__taroEditor.setMode('source'))
    const source = page.locator('#source')
    await expect(source).toBeFocused()
    expect(await source.evaluate((element: HTMLTextAreaElement) => element.selectionStart)).toBe(markdown.length)
    const sourceLastNumber = page.locator('.source-gutter > .is-active', {
      hasText: new RegExp(`^${markdown.split('\n').length}$`),
    })
    const checkSourceLine = async () => {
      await expect.poll(async () => {
        const number = await sourceLastNumber.boundingBox()
        return number ? Math.abs(number.y + number.height / 2 - viewport / 2) : Infinity
      }).toBeLessThan(4)
      expect(await page.evaluate(() => window.scrollY)).toBe(0)
      expect(await activeHeading()).toBe(1)
    }
    await checkSourceLine()
    await source.evaluate(element => { element.scrollTop = element.scrollHeight })
    await checkSourceLine()

    await page.evaluate(() => window.__taroEditor.setMode('readonly'))
    const readLine = (await last.boundingBox())!
    expectCentered(readLine.y, readLine.height, viewport)
    expect(await scrollToBottom()).toBe(bottom)
    expect(await activeHeading()).toBe(1)
    await page.mouse.click(readLine.x + readLine.width / 2, viewport * 0.8)
    await expect(editor).not.toBeFocused()
    expect(await page.evaluate(() => window.__taroEditor.getMarkdown())).toBe(markdown)
  })
}

test('滚到底部后点击留白，表格后的虚拟光标也停在中线', async ({ page }) => {
  const viewport = 700
  const table = '| A | B |\n| --- | --- |\n| 1 | 2 |'
  await page.setViewportSize({ width: 1000, height: viewport })
  await page.goto(process.env.TARO_EDITOR_BASE_URL!)
  await load(page, `${markdown}\n\n${table}`, 'wysiwyg', 1.5)
  await page.evaluate(() => window.scrollTo(0, document.scrollingElement!.scrollHeight))
  const { x, width } = (await page.locator('.tiptap table').boundingBox())!
  await page.mouse.click(x + width / 2, viewport * 0.8)
  const caret = page.locator('.tiptap > .taro-end-caret')
  await expect(caret).toBeVisible()
  const bounds = (await caret.boundingBox())!
  expectCentered(bounds.y, bounds.height, viewport)
  await page.keyboard.insertText('New paragraph')
  await expect(caret).toHaveCount(0)
  const line = (await page.getByText('New paragraph', { exact: true }).boundingBox())!
  expectCentered(line.y, line.height, viewport)
})

test('三种模式的短文档不产生滚动距离，调整视口后重新计算留白', async ({ page }) => {
  const short = '# First\n\nShort paragraph'
  await page.setViewportSize({ width: 1000, height: 400 })
  await page.goto(process.env.TARO_EDITOR_BASE_URL!)
  for (const zoom of [0.8, 1, 1.5]) {
    for (const mode of ['wysiwyg', 'readonly', 'source'] as const) {
      await load(page, short, mode, zoom)
      const ranges = await page.evaluate(() => {
        const root = document.scrollingElement!
        const source = document.querySelector<HTMLTextAreaElement>('#source')!
        return [root.scrollHeight - root.clientHeight, source.scrollHeight - source.clientHeight]
      })
      expect(ranges, `${mode} at ${zoom}`).toEqual([0, 0])
    }
  }
  await load(page, markdown, 'wysiwyg', 1.5)
  for (const height of [400, 820]) {
    await page.setViewportSize({ width: 1000, height })
    await page.evaluate(() => window.scrollTo(0, document.scrollingElement!.scrollHeight))
    const line = (await page.getByText(lastLine, { exact: true }).boundingBox())!
    expectCentered(line.y, line.height, height)
  }
})
