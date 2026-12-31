import { expect, test, type Page } from '@playwright/test'
import type { EditorMenuContext } from '../src/bridge/protocol.ts'

declare global {
  interface Window { menuSnapshots: EditorMenuContext[] }
}

const sizes: Record<string, [number, number]> = { wide: [1600, 1000], tall: [900, 1200], tiny: [80, 40] }
const wide = '![Wide](wide.svg)'
const tall = '![Tall](tall.svg)'
const tiny = '![Tiny](tiny.svg)'
const mod = process.platform === 'darwin' ? 'Meta' : 'Control'

async function openMarkdown(page: Page, markdown: string, mode: 'wysiwyg' | 'readonly' = 'wysiwyg', zoom = 1) {
  await page.setViewportSize({ width: 1300, height: 2600 })
  await page.route(/\/(wide|tall|tiny)\.svg$/, route => {
    const [width, height] = sizes[/(\w+)\.svg$/.exec(route.request().url())![1]!]!
    return route.fulfill({
      contentType: 'image/svg+xml',
      body: `<svg xmlns="http://www.w3.org/2000/svg" width="${width}" height="${height}"><rect width="100%" height="100%" fill="#7fb2e5"/></svg>`,
    })
  })
  await page.goto(process.env.TARO_EDITOR_BASE_URL!)
  await page.waitForFunction(() => Boolean(window.__taroEditor))
  await page.evaluate(({ markdown, mode, zoom }) => {
    window.menuSnapshots = []
    window.webkit = { messageHandlers: { taroEditor: { postMessage(event) {
      if (event.type === 'contextMenu') window.menuSnapshots.push(event.payload)
    } } } }
    window.__taroEditor.loadDocument({ markdown, mode, docVersion: 1 })
    window.__taroEditor.setZoom(zoom)
  }, { markdown, mode, zoom })
  await expect.poll(() => page.locator('.image-block > img').evaluateAll(images =>
    images.every(image => (image as HTMLImageElement).naturalWidth > 0))).toBe(true)
}

async function dragSelect(page: Page, from: string, to: string) {
  const start = (await page.getByText(from, { exact: true }).boundingBox())!
  const end = (await page.getByText(to, { exact: true }).boundingBox())!
  await page.mouse.move(start.x + 2, start.y + start.height / 2)
  await page.mouse.down()
  await page.mouse.move(end.x + 20, end.y + end.height / 2, { steps: 8 })
  await page.mouse.up()
}

async function openMenu(page: Page, image = 0) {
  await page.locator('.image-block > img').nth(image).click({ button: 'right' })
  return page.evaluate(() => window.menuSnapshots.at(-1)!)
}

function arrange(page: Page) {
  return page.evaluate(() =>
    window.__taroEditor.applyAtBookmark(window.menuSnapshots.at(-1)!.bookmark, { type: 'arrangeImages' }))
}

const getMarkdown = (page: Page) => page.evaluate(() => window.__taroEditor.getMarkdown())

async function geometry(page: Page) {
  return page.locator('.tiptap').evaluate(root => ({
    prose: root.querySelector(':scope > p')!.getBoundingClientRect().toJSON() as DOMRect,
    images: Array.from(root.querySelectorAll('.image-block > img'), image =>
      image.getBoundingClientRect().toJSON() as DOMRect),
  }))
}

for (const zoom of [1, 1.5]) {
  test(`缩放 ${zoom} 时把选中的图片合并为等高的一行，写入宽度，一次撤销还原`, async ({ page }) => {
    const markdown = `Above\n\n${wide}\n\n${tall}\n\nBelow`
    await openMarkdown(page, markdown, 'wysiwyg', zoom)
    await dragSelect(page, 'Above', 'Below')
    expect(await openMenu(page)).toMatchObject({ hit: 'image', arrangeableImages: true })
    expect(await arrange(page)).toBe(true)
    const arranged = await getMarkdown(page)
    expect(arranged).toMatch(/^Above\n\n!\[Wide\|\d+\]\(wide\.svg\) !\[Tall\|\d+\]\(tall\.svg\)\n\nBelow$/)

    const { prose, images: [first, second] } = await geometry(page)
    expect(Math.abs(second!.bottom - first!.bottom)).toBeLessThanOrEqual(1)
    expect(Math.abs(second!.height - first!.height)).toBeLessThanOrEqual(2 * zoom)
    expect(second!.left).toBeGreaterThan(first!.right)
    expect(first!.left - prose.left).toBeLessThanOrEqual(3 * zoom)
    expect(prose.right - second!.right).toBeLessThanOrEqual(6 * zoom)

    expect(await openMenu(page)).toMatchObject({ arrangeableImages: true })
    expect(await arrange(page)).toBe(true)
    expect(await getMarkdown(page)).toBe(arranged)
    await page.keyboard.press(`${mod}+z`)
    expect(await getMarkdown(page)).toBe(markdown)
  })
}

test('合并图片时保留前后的换行，保存后继续编辑不改动图片', async ({ page }) => {
  await openMarkdown(page, tiny)
  const row = '![Tiny|80](tiny.svg) ![Tiny|80](tiny.svg)'
  const separate = `${tiny}\n\n${tiny}`
  const lines = `${tiny}\n${tiny}`
  const cases = [
    [`Above\n\n${separate}\n\nBelow`, `Above\n\n${row}\n\nBelow`],
    [`Above\n\n\n${separate}\n\n\nBelow`, `Above\n\n\n${row}\n\n\nBelow`],
    [`Above\n\n${lines}\n\nBelow`, `Above\n\n${row}\n\nBelow`],
    [`# Title\n\n${lines}\n\nBelow`, `# Title\n\n${row}\n\nBelow`],
    [`Above\n\n${lines}\n\n# Title\n\nBelow`, `Above\n\n${row}\n\n# Title\n\nBelow`],
    [`Above\n\n${separate}\n\n- item\n\nBelow`, `Above\n\n${row}\n\n- item\n\nBelow`],
    [`Below\n\n${separate}\n`, `Below\n\n${row}\n`],
    [`Above\r\n\r\n${tiny}\r\n\r\n${tiny}\r\n\r\nBelow`, `Above\r\n\r\n${row}\r\n\r\nBelow`],
  ]
  for (const [index, [markdown, expected]] of cases.entries()) {
    const docVersion = index + 2
    await page.evaluate(({ markdown, docVersion }) =>
      window.__taroEditor.loadDocument({ markdown, mode: 'wysiwyg', docVersion }), { markdown: markdown!, docVersion })
    await expect.poll(() => page.locator('.image-block > img').evaluateAll(images =>
      images.length === 2 && images.every(image => (image as HTMLImageElement).naturalWidth > 0))).toBe(true)
    expect(await page.evaluate(() => {
      const editor = window.__taroEditor
      const bookmark = { ...editor.captureSelectionBookmark(), from: 0, to: Number.MAX_SAFE_INTEGER }
      return editor.applyAtBookmark(bookmark, { type: 'arrangeImages' })
    })).toBe(true)
    expect(await getMarkdown(page)).toBe(expected)

    await page.evaluate(({ expected, docVersion }) =>
      window.__taroEditor.markSaved(expected, docVersion), { expected: expected!, docVersion })
    await page.getByText('Below', { exact: true }).click()
    await page.keyboard.press('End')
    await page.keyboard.insertText('!')
    expect(await getMarkdown(page)).toBe(expected!.replace('Below', 'Below!'))
  }
})

test('同一行的图片右键即可排版，小图保持原始尺寸', async ({ page }) => {
  await openMarkdown(page, `${tiny} ${tiny}`)
  expect(await openMenu(page, 1)).toMatchObject({ arrangeableImages: true })
  expect(await arrange(page)).toBe(true)
  expect(await getMarkdown(page)).toBe('![Tiny|80](tiny.svg) ![Tiny|80](tiny.svg)')
})

test('单图、夹有文字、表格内和只读模式不提供自动排版', async ({ page }) => {
  for (const markdown of [`Above\n\n${tiny}\n\nBelow`, `Above\n\n${tiny}\n\nText\n\n${tiny}\n\nBelow`]) {
    await openMarkdown(page, markdown)
    await dragSelect(page, 'Above', 'Below')
    expect((await openMenu(page)).arrangeableImages).toBeUndefined()
    expect(await arrange(page)).toBe(false)
    expect(await getMarkdown(page)).toBe(markdown)
  }
  await openMarkdown(page, `| A |\n| --- |\n| ${tiny} ${tiny} |`)
  expect((await openMenu(page)).arrangeableImages).toBeUndefined()
  await openMarkdown(page, `${tiny} ${tiny}`, 'readonly')
  expect((await openMenu(page)).arrangeableImages).toBeUndefined()
  expect(await arrange(page)).toBe(false)
})

test('源码模式拒绝自动排版并保留选中的文字', async ({ page }) => {
  const markdown = `${tiny}\n\n${tiny}`
  await openMarkdown(page, markdown)
  const applied = await page.evaluate(() => {
    const editor = window.__taroEditor
    editor.setMode('source')
    const bookmark = { ...editor.captureSelectionBookmark(), from: 0, to: 10 }
    return editor.applyAtBookmark(bookmark, { type: 'arrangeImages' })
  })
  expect(applied).toBe(false)
  expect(await getMarkdown(page)).toBe(markdown)
})
