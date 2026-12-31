import { mkdir } from 'node:fs/promises'
import { join } from 'node:path'
import { expect, test, type Page } from '@playwright/test'

const longLine = 'The approach follows the river through a stretch of old cedar trees before climbing steadily to the exposed ridge. The last section is rocky and loose, but the views open up as soon as you pass the final switchback.'
const notes = [
  '# Ridge trail notes',
  '',
  longLine,
  '',
  '## Route',
  '- Start at the south trailhead.',
  '- Refill water at the creek crossing.',
  '- Follow the cairns above the tree line.',
  '',
].join('\n')
const mod = process.platform === 'darwin' ? 'Meta' : 'Control'

async function openSource(page: Page, markdown: string, showSourceLineNumbers?: boolean) {
  await page.goto(process.env.TARO_EDITOR_BASE_URL!)
  await page.evaluate(({ markdown, showSourceLineNumbers }) => window.__taroEditor.loadDocument({
    markdown, docVersion: 10, mode: 'source', showSourceLineNumbers,
  }), { markdown, showSourceLineNumbers })
  const source = page.locator('.source-editor')
  await source.focus()
  return source
}

async function measureLines(page: Page) {
  return page.evaluate(() => {
    const source = document.querySelector<HTMLTextAreaElement>('#source')!
    const measure = source.cloneNode() as HTMLTextAreaElement
    // Measure each prefix in a textarea with the same typography and wrap width.
    Object.assign(measure.style, {
      position: 'absolute', visibility: 'hidden', height: '0', minHeight: '0', padding: '0',
      width: getComputedStyle(source).width,
    })
    source.after(measure)
    const first = source.getBoundingClientRect()
    const scale = first.width / Number.parseFloat(getComputedStyle(source).width)
    const lineHeight = Number.parseFloat(getComputedStyle(source).lineHeight)
    const lines = source.value.split('\n')
    const rows = Array.from(document.querySelectorAll<HTMLElement>('.source-gutter > span'), number => {
      const index = Number(number.textContent) - 1
      measure.value = lines.slice(0, index).concat('X').join('\n')
      return {
        number: index + 1,
        actual: (number.getBoundingClientRect().top - first.top) / scale,
        expected: measure.scrollHeight - lineHeight - source.scrollTop,
      }
    })
    measure.remove()
    return rows
  })
}

async function expectAlignment(page: Page) {
  await expect.poll(async () => {
    const rows = await measureLines(page)
    if (!rows.length) return Infinity
    return Math.max(...rows.map(row => Math.abs(row.actual - row.expected)))
  }).toBeLessThan(1)
}

test('logical line numbers track wrapping, resizing, zoom, theme and editing', async ({ page }) => {
  await page.setViewportSize({ width: 950, height: 420 })
  const source = await openSource(page, notes)
  const numbers = page.locator('.source-gutter > span')
  const active = page.locator('.source-gutter > .is-active')
  await source.evaluate((element: HTMLTextAreaElement) => {
    const head = element.value.indexOf('last section')
    element.setSelectionRange(head, head)
  })
  await expect(active).toHaveText('3')
  await expect(numbers).toHaveText(['1', '2', '3', '4', '5', '6', '7', '8', '9'])
  await expectAlignment(page)
  const rows = await measureLines(page)
  expect(rows[3]!.actual - rows[2]!.actual).toBeGreaterThan(24)
  expect(await active.evaluate(element => getComputedStyle(element).color))
    .not.toBe(await numbers.first().evaluate(element => getComputedStyle(element).color))

  const screenshotDir = process.env.TARO_D2_SCREENSHOTS
  for (const theme of ['light', 'dark'] as const) {
    await page.evaluate(theme => window.__taroEditor.setTheme(theme), theme)
    await expectAlignment(page)
    if (screenshotDir) {
      await mkdir(screenshotDir, { recursive: true })
      await page.screenshot({
        path: join(screenshotDir, `track-d2-source-${theme}.png`),
        animations: 'disabled',
      })
    }
  }

  await page.setViewportSize({ width: 650, height: 700 })
  await expectAlignment(page)
  await page.evaluate(() => {
    document.getElementById('mdp-reader-layout')!.textContent = '.workspace { max-width: none; }'
    window.__taroEditor.setZoom(1.25)
  })
  await page.setViewportSize({ width: 1350, height: 800 })
  await expectAlignment(page)

  await page.keyboard.press('Enter')
  await expect(active).toHaveText('4')
  await expect(numbers).toHaveCount(10)
  await expectAlignment(page)
  await page.keyboard.press('Backspace')
  await expect(source).toHaveValue(notes)
  await expect(numbers).toHaveCount(9)
  await source.evaluate((element: HTMLTextAreaElement) => {
    const end = element.value.indexOf('## Route')
    element.setSelectionRange(0, end, 'backward')
  })
  await expect(active).toHaveText('1')
  await page.keyboard.press(`${mod}+c`)
  await source.evaluate((element: HTMLTextAreaElement) => {
    element.setSelectionRange(element.value.length, element.value.length)
  })
  await page.keyboard.press(`${mod}+v`)
  await expect(numbers).toHaveCount(13)
  await expect(active).toHaveText('13')
  await expectAlignment(page)
  await page.keyboard.insertText('林间小径\n🏔️ Ridge\n')
  await expect(active).toHaveText('15')
  await expectAlignment(page)
})

test('source gutter collapses and preserves selection, scroll, outline and find', async ({ page }) => {
  const markdown = Array.from({ length: 25 }, (_, index) =>
    `# Section ${index + 1}\n\n${longLine}\n\nMarker ${index + 1} is here.\n`).join('\n')
  const source = await openSource(page, markdown, false)
  const gutter = page.locator('.source-gutter')
  const active = gutter.locator('.is-active')
  await expect(gutter).toBeHidden()
  const width = await source.evaluate(element => element.getBoundingClientRect().width)
  const state = () => source.evaluate((element: HTMLTextAreaElement) => ({
    top: element.scrollTop,
    start: element.selectionStart,
    end: element.selectionEnd,
    direction: element.selectionDirection,
    focused: document.activeElement === element,
    dirty: window.__taroEditor.getState().dirty,
  }))

  expect(await page.evaluate(() => window.__taroEditor.scrollToHeading(8))).toBe(true)
  expect(await page.evaluate(() => window.__taroEditor.getActiveHeading())).toBe(8)
  const match = await page.evaluate(() => window.__taroEditor.find('Marker 10 is here.'))
  expect(match).toEqual({ activeIndex: 0, total: 1 })
  const before = await state()
  expect(before.top).toBeGreaterThan(0)
  expect(before.end - before.start).toBe('Marker 10 is here.'.length)
  await page.evaluate(() => window.__taroEditor.setSourceLineNumbers(true))
  await expect(gutter).toBeVisible()
  expect(await source.evaluate(element => element.getBoundingClientRect().width)).toBeLessThan(width)
  expect(await state()).toEqual(before)
  await expect(active).toHaveText('59')
  await expectAlignment(page)

  expect(await page.evaluate(() => window.__taroEditor.scrollToHeading(12))).toBe(true)
  await expect(active).toHaveText('73')
  expect(await page.evaluate(() => window.__taroEditor.getActiveHeading())).toBe(12)
  await expectAlignment(page)
  const enabled = await state()
  await page.evaluate(() => window.__taroEditor.setSourceLineNumbers(false))
  await expect(gutter).toBeHidden()
  expect(await source.evaluate(element => element.getBoundingClientRect().width)).toBe(width)
  expect(await state()).toEqual(enabled)

  await page.evaluate(() => {
    window.__taroEditor.setMode('wysiwyg')
    window.__taroEditor.setMode('source')
  })
  await expect(gutter).toBeHidden()
  expect(await page.evaluate(() => window.__taroEditor.getState().dirty)).toBe(false)

  await page.setViewportSize({ width: 820, height: 900 })
  const wrappingMarkdown = Array.from({ length: 25 }, (_, index) =>
    `# Heading ${index + 1}\n\n${'x'.repeat(77)}\n`).join('\n')
  await page.evaluate(markdown => {
    const bridge = window.__taroEditor
    bridge.loadDocument({ markdown, docVersion: 11, mode: 'source' })
    bridge.scrollToHeading(10)
  }, wrappingMarkdown)
  const beforeWrap = await state()
  await page.evaluate(() => window.__taroEditor.setSourceLineNumbers(true))
  const afterWrap = await state()
  expect(afterWrap.top).toBeGreaterThan(beforeWrap.top)
  await expect(active).toHaveText('41')
  await page.evaluate(() => window.__taroEditor.scrollToHeading(10))
  expect(await state()).toEqual(afterWrap)
})

test('420-wide source preserves text space at large zoom and restores preferred numbering', async ({ page }) => {
  await page.setViewportSize({ width: 420, height: 800 })
  await page.goto(process.env.TARO_EDITOR_BASE_URL!)
  await page.waitForFunction(() => window.__taroEditor)
  await page.evaluate(line => {
    window.__taroEditor.loadDocument({ docVersion: 109, mode: 'source', markdown: '# 中文' + line })
    window.__taroEditor.setSourceLineNumbers(true)
  }, longLine)
  for (const zoom of [2, 3]) {
    await page.evaluate(zoom => window.__taroEditor.setZoom(zoom), zoom)
    await expect(page.locator('.source-gutter')).toBeHidden()
    expect(await page.locator('#source').evaluate(el => el.getBoundingClientRect().width)).toBeGreaterThan(360)
  }
  await page.evaluate(() => window.__taroEditor.setZoom(1))
  await expect(page.locator('.source-gutter')).toBeVisible()
})
