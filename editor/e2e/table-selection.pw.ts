import { mkdir } from 'node:fs/promises'
import { join } from 'node:path'
import { expect, test, type Page } from '@playwright/test'

const markdown = '# Heading\n\nIntro\n\n| Alpha | Beta |\n| --- | --- |\n| Gamma | Delta |\n| | Epsilon |\n\nAfter'
const mod = process.platform === 'darwin' ? 'Meta' : 'Control'

async function open(page: Page, mode: 'readonly' | 'wysiwyg' = 'wysiwyg') {
  await page.goto(process.env.TARO_EDITOR_BASE_URL!)
  await page.evaluate(({ markdown, mode }) => window.__taroEditor.loadDocument({ markdown, mode, docVersion: 17 }), { markdown, mode })
}

async function point(page: Page, selector: string, offset: number) {
  return page.locator(selector).evaluate((element, offset) => {
    const range = document.createRange()
    range.setStart(element.firstChild ?? element, offset)
    range.collapse(true)
    const rect = range.getBoundingClientRect()
    return { x: rect.x, y: rect.y + rect.height / 2 }
  }, offset)
}

async function move(page: Page, selector: string, offset: number) {
  const target = await point(page, selector, offset)
  await page.mouse.move(target.x, target.y)
}

async function copied(page: Page, cut = false) {
  await page.evaluate(cut => {
    document.addEventListener(cut ? 'cut' : 'copy', event => {
      document.body.dataset.clipboard = event.clipboardData?.getData('text/plain') ?? ''
    }, { once: true })
  }, cut)
  await page.keyboard.press(`${mod}+${cut ? 'x' : 'c'}`)
  return page.locator('body').getAttribute('data-clipboard')
}

for (const mode of ['readonly', 'wysiwyg'] as const) {
  test(`${mode}: dragging from heading through cell starts never collapses`, async ({ page }) => {
    await open(page, mode)
    await move(page, '.tiptap h1', 0)
    await page.mouse.down()
    for (const [selector, prefix] of [
      ['th:first-child p', 'Heading Intro'],
      ['tr:nth-child(2) td:first-child p', 'Heading Intro Alpha Beta'],
      ['tr:nth-child(3) td:last-child p', 'Heading Intro Alpha Beta Gamma Delta'],
    ]) {
      for (const offset of [0, 1, 0, 2]) {
        await move(page, selector!, offset)
        await expect.poll(() => page.evaluate(() => window.__taroEditor.getState().selectionText.trim())).toContain(prefix!)
        expect(await page.evaluate(() => window.__taroEditor.captureSelectionBookmark().from)).toBe(1)
        await expect(page.locator('.selectedCell')).toHaveCount(0)
      }
    }
    await move(page, 'tr:nth-child(2) td:first-child p', 0)
    await page.mouse.up()
    await expect.poll(() => page.evaluate(() => window.__taroEditor.getState().selectionText.trim())).toBe('Heading Intro Alpha Beta')
    await expect(page.locator('.taro-selected-cell')).toHaveCount(2)
    const screenshotDir = process.env.TARO_SELECTION_SCREENSHOTS
    if (screenshotDir) {
      await mkdir(screenshotDir, { recursive: true })
      await page.screenshot({ path: join(screenshotDir, `${mode}-table-selection.png`) })
    }
    expect(await copied(page)).toContain('Alpha')
    expect(await page.evaluate(() => window.__taroEditor.getMarkdown())).toBe(markdown)
    if (mode === 'readonly') {
      await page.keyboard.press('Delete')
      expect(await page.evaluate(() => window.__taroEditor.getMarkdown())).toBe(markdown)
    }
  })
}

for (const backwards of [false, true]) {
  test(`ordinary drag across cells is continuous ${backwards ? 'backwards' : 'forwards'}`, async ({ page }) => {
    await open(page)
    const a = await point(page, 'tr:nth-child(2) td:first-child p', 2)
    const b = await point(page, 'tr:nth-child(2) td:last-child p', 2)
    const [start, end] = backwards ? [b, a] : [a, b]
    await page.mouse.move(start.x, start.y)
    await page.mouse.down()
    await page.mouse.move(end.x, end.y, { steps: 12 })
    await page.mouse.up()
    await expect.poll(() => page.evaluate(() => window.__taroEditor.getState().selectionText)).toBe('mma De')
    await expect(page.locator('.selectedCell, .taro-selected-cell')).toHaveCount(0)
    const text = await copied(page, backwards)
    expect(text).toContain('mma')
    expect(text).toContain('De')
    expect(text).not.toContain('Gamma')
    expect(text).not.toContain('Delta')
    if (!backwards) await page.keyboard.press('Backspace')
    await expect(page.locator('.tiptap')).toHaveText('HeadingIntroAlphaBetaGaltaEpsilonAfter')
    await page.keyboard.press(`${mod}+z`)
    await expect.poll(() => page.evaluate(() => window.__taroEditor.getMarkdown())).toBe(markdown)
  })
}

test('drag from a cell out of the table and back preserves its anchor', async ({ page }) => {
  await open(page)
  await move(page, 'tr:nth-child(2) td:first-child p', 2)
  await page.mouse.down()
  for (const [selector, offset, expected] of [
    ['.tiptap > p:last-child', 2, 'mma Delta  Epsilon Af'],
    ['.tiptap h1', 0, 'Heading Intro Alpha Beta Ga'],
    ['tr:nth-child(2) td:last-child p', 2, 'mma De'],
  ] as const) {
    await move(page, selector, offset)
    await expect.poll(() => page.evaluate(() => window.__taroEditor.getState().selectionText)).toBe(expected)
  }
  await page.mouse.up()
  await expect(page.locator('.selectedCell')).toHaveCount(0)
})

test('Option-drag explicitly selects rectangular cells', async ({ page }) => {
  await open(page)
  await page.keyboard.down('Alt')
  await move(page, 'th:first-child p', 1)
  await page.mouse.down()
  const target = await point(page, 'tr:nth-child(2) td:last-child p', 2)
  await page.mouse.move(target.x, target.y, { steps: 12 })
  await page.mouse.up()
  await page.keyboard.up('Alt')
  await expect(page.locator('.selectedCell')).toHaveCount(4)
  const text = await copied(page)
  for (const value of ['Alpha', 'Beta', 'Gamma', 'Delta']) expect(text).toContain(value)
})

for (const backwards of [false, true]) {
  test(`whole table between paragraphs copies, deletes and undoes ${backwards ? 'upward' : 'downward'}`, async ({ page }) => {
    await open(page)
    const a = await point(page, '.tiptap h1', 2)
    const b = await point(page, '.tiptap > p:last-child', 2)
    const [start, end] = backwards ? [b, a] : [a, b]
    await page.mouse.move(start.x, start.y)
    await page.mouse.down()
    await page.mouse.move(end.x, end.y, { steps: 30 })
    await page.mouse.up()
    await expect(page.locator('.taro-selected-cell')).toHaveCount(6)
    expect(await copied(page)).toBe('# ading\n\nIntro\n\n| Alpha | Beta    |\n| ----- | ------- |\n| Gamma | Delta   |\n|       | Epsilon |\n\nAf')
    await page.keyboard.press(backwards ? 'Delete' : 'Backspace')
    await expect(page.locator('.tiptap table')).toHaveCount(0)
    await expect(page.locator('.tiptap')).toHaveText('Heter')
    await page.keyboard.press(`${mod}+z`)
    await expect.poll(() => page.evaluate(() => window.__taroEditor.getMarkdown())).toBe(markdown)
  })
}

test('drag across an empty cell while scrolling keeps the document anchor', async ({ page }) => {
  await page.setViewportSize({ width: 900, height: 300 })
  await open(page)
  await move(page, '.tiptap h1', 0)
  await page.mouse.down()
  const bottom = await point(page, 'tr:nth-child(3) td:last-child p', 2)
  await page.mouse.move(bottom.x, 280, { steps: 12 })
  await page.mouse.wheel(0, 180)
  await expect.poll(() => page.evaluate(() => window.scrollY)).toBeGreaterThan(0)
  await move(page, 'tr:nth-child(3) td:last-child p', 2)
  await expect.poll(() => page.evaluate(() => window.__taroEditor.getState().selectionText)).toBe('Heading Intro Alpha Beta Gamma Delta  Ep')
  expect(await page.evaluate(() => window.__taroEditor.captureSelectionBookmark().from)).toBe(1)
  await page.mouse.up()
  await expect(page.locator('.taro-selected-cell')).toHaveCount(5)
  expect(await copied(page)).toContain('Ep')
  expect(await page.evaluate(() => window.__taroEditor.getMarkdown())).toBe(markdown)
})

test('Shift+ArrowRight extends text across a cell boundary', async ({ page }) => {
  await open(page)
  const start = await point(page, 'tr:nth-child(2) td:first-child p', 3)
  await page.mouse.click(start.x, start.y)
  for (let i = 0; i < 5; i++) await page.keyboard.press('Shift+ArrowRight')
  await expect.poll(() => page.evaluate(() => window.__taroEditor.getState().selectionText)).toBe('ma De')
  await expect(page.locator('.selectedCell')).toHaveCount(0)
})
