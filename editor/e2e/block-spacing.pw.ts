import { expect, test, type Page } from '@playwright/test'

const image = '![Mountain|120](./sample-image.svg)'
const wideImage = '![Mountain|600](./sample-image.svg)'
const table = '| A | B |\n| --- | --- |\n| 1 | 2 |'
const quote = '> Quote'
const code = '```js\nlet a = 1\n```'

async function openMarkdown(page: Page, markdown: string, mode: 'wysiwyg' | 'readonly') {
  await page.goto(process.env.TARO_EDITOR_BASE_URL!)
  await page.waitForFunction(() => Boolean(window.__taroEditor))
  await page.evaluate(({ markdown, mode }) => {
    window.__taroEditor.loadDocument({ markdown, mode, docVersion: 1 })
  }, { markdown, mode })
  await expect.poll(() => page.locator('.image-block > img').evaluateAll(images =>
    images.every(image => (image as HTMLImageElement).naturalWidth > 0))).toBe(true)
}

for (const mode of ['wysiwyg', 'readonly'] as const) {
  test(`${mode}: 表格、图片、引用与代码块上下间距一致`, async ({ page }) => {
    const gaps = () => page.locator('.tiptap').evaluate(root => {
      const boxes = Array.from(root.children, block =>
        (block.querySelector(':scope > .image-block > img') ?? block).getBoundingClientRect())
      return boxes.slice(1).map((box, index) => Math.round(box.top - boxes[index]!.bottom))
    })

    await openMarkdown(page, ['Text', table, 'Text', image, 'Text', quote, 'Text', code, 'Text'].join('\n\n'), mode)
    expect(await gaps()).toEqual(Array(8).fill(12))

    await openMarkdown(page, [table, image, quote, image, table].join('\n\n'), mode)
    expect(await gaps()).toEqual(Array(4).fill(12))

    for (const block of [table, image, quote, code]) {
      await openMarkdown(page, `## Heading\n\n${block}`, mode)
      expect(await gaps()).toEqual([16])
    }
  })

  test(`${mode}: 多图段落与上下文字各隔一个空行`, async ({ page }) => {
    await openMarkdown(page, `Text\n\n${image} ${image}\n\nText`, mode)
    const gaps = await page.locator('.tiptap').evaluate(root => {
      const [above, blank, row, , below] = Array.from(root.children)
      const picture = row!.querySelector('.image-block > img')!.getBoundingClientRect()
      return {
        line: blank!.getBoundingClientRect().height,
        above: picture.top - above!.getBoundingClientRect().bottom,
        below: below!.getBoundingClientRect().top - picture.bottom,
      }
    })
    expect(gaps.above).toBeCloseTo(gaps.line, 0)
    expect(gaps.below).toBeCloseTo(gaps.line, 0)
  })

  test(`${mode}: 含图片的段落使用 pre-wrap，保证图片后的空格参与排版`, async ({ page }) => {
    await openMarkdown(page, `Text\n${image} \n\n| A |\n| --- |\n| ${image} |`, mode)
    for (const paragraph of await page.locator('.tiptap p:has(.image-block)').all()) {
      await expect(paragraph).toHaveCSS('white-space', 'pre-wrap')
    }
  })

  test(`${mode}: 单元格图片上下留白相等，同段多图与图文混排保留行距`, async ({ page }) => {
    await openMarkdown(page, '| A |\n| --- |\n| ![Mountain](./sample-image.svg) |', mode)
    const cell = await page.locator('.tiptap td').evaluate(cell => {
      const image = cell.querySelector('.image-block > img')!.getBoundingClientRect()
      const box = cell.getBoundingClientRect()
      const style = getComputedStyle(cell)
      return {
        above: image.top - box.top - parseFloat(style.borderTopWidth),
        below: box.bottom - image.bottom - parseFloat(style.borderBottomWidth),
      }
    })
    expect(cell.above).toBeCloseTo(cell.below, 0)

    await openMarkdown(page, `${wideImage} ${wideImage}`, mode)
    const [first, second] = await page.locator('.image-block > img').evaluateAll(images =>
      images.map(image => image.getBoundingClientRect().toJSON() as DOMRect))
    expect(second!.top - first!.bottom).toBeCloseTo(12, 0)

    for (const markdown of [`Text ${image}`, `${image} text`]) {
      await openMarkdown(page, markdown, mode)
      await expect(page.locator('.image-block')).toHaveCSS('margin-top', '12px')
    }
  })
}
