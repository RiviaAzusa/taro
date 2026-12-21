import { readFileSync } from 'node:fs'
import { mkdir } from 'node:fs/promises'
import { resolve } from 'node:path'
import { fileURLToPath } from 'node:url'
import { expect, test, type Locator, type Page } from '@playwright/test'
import type { NativeEvent } from '../src/bridge/protocol.ts'

const snapshotDir = resolve(process.env.TARO_EDITOR_SNAPSHOT_DIR ??
  fileURLToPath(new URL('../../build/editor-snapshots', import.meta.url)))
const taskSample = readFileSync(new URL('../tests/fixtures/issue-69.md', import.meta.url), 'utf8')
const namedCode = 'const example = "' + 'long code '.repeat(24) + '"\n\n  next()'
const plainCode = 'plain text '.repeat(24) + '\nsecond line  '
const codeSample = '# 代码块复制\n\n```js\n' + namedCode + '\n```\n\n```\n' + plainCode + '\n```'

async function openEditor(page: Page, markdown: string) {
  const url = process.env.TARO_EDITOR_BASE_URL
  if (!url) throw new Error('Vite preview URL is unavailable')
  await page.goto(url)
  await page.waitForFunction(() => window.__taroEditor)
  await page.evaluate(markdown => {
    window.__taroEditor.loadDocument({ markdown, docVersion: 69, mode: 'wysiwyg' })
  }, markdown)
}

async function bounds(locator: Locator) {
  const box = await locator.boundingBox()
  if (!box) throw new Error('Expected an element with a bounding box')
  return box
}

async function expectClean(page: Page, markdown: string) {
  expect(await page.evaluate(() => window.__taroEditor.getState().dirty)).toBe(false)
  expect(await page.evaluate(() => window.__taroEditor.getMarkdown())).toBe(markdown)
}

test('编辑与只读模式的代码复制保留选区、长行滚动和语言标签布局', async ({ page }) => {
  await openEditor(page, codeSample)
  await page.evaluate(() => {
    const events: NativeEvent[] = []
    Object.assign(window, { copyEvents: events })
    window.webkit = { messageHandlers: { taroEditor: { postMessage: event => events.push(event) } } }
    window.__taroEditor.setLanguage('zh-CN')
  })

  const blocks = page.locator('.tiptap pre')
  const named = blocks.nth(0)
  const plain = blocks.nth(1)
  const namedActions = named.locator('.block-actions')
  const plainActions = plain.locator('.block-actions')
  const namedCopy = named.locator('.code-copy')
  const plainCopy = plain.locator('.code-copy')
  await expect(namedActions).toHaveCSS('opacity', '0')
  await expect(plainActions).toHaveCSS('opacity', '0')
  await namedCopy.focus()
  await expect(namedActions).toHaveCSS('opacity', '1')
  await namedCopy.blur()
  await expect(namedActions).toHaveCSS('opacity', '0')

  await named.locator('code').click({ position: { x: 55, y: 6 } })
  await page.mouse.move(0, 0)
  await expect(namedActions).toHaveCSS('opacity', '0')
  await page.keyboard.press('Shift+ArrowRight')
  const selection = await page.evaluate(() => window.getSelection()?.toString())
  expect(selection).toHaveLength(1)

  for (const mode of ['wysiwyg', 'readonly'] as const) {
    await page.evaluate(mode => window.__taroEditor.setMode(mode), mode)
    if (mode === 'readonly') await page.evaluate(() => window.__taroEditor.setTheme('dark'))
    for (const [block, copy, text] of [[named, namedCopy, namedCode], [plain, plainCopy, plainCode]] as const) {
      await block.hover()
      await expect(block.locator('.block-actions')).toHaveCSS('opacity', '1')
      await expect(copy).toHaveAttribute('aria-label', '复制代码')
      await expect(copy).toHaveAttribute('title', '复制代码')
      const label = block.locator('.code-language')
      if (mode === 'readonly' && block === plain) {
        await expect(label).toBeHidden()
      } else {
        const language = await bounds(label)
        const button = await bounds(copy)
        expect(button.x - (language.x + language.width)).toBeGreaterThanOrEqual(4)
      }

      const code = block.locator('code')
      const codeBox = await bounds(code)
      const button = await bounds(copy)
      const blockBox = await bounds(block)
      expect(blockBox.x + blockBox.width - (button.x + button.width)).toBeCloseTo(10, 0)
      expect(button.y + button.height).toBeLessThanOrEqual(codeBox.y)
      await code.evaluate(node => { node.scrollLeft = node.scrollWidth })
      expect(await code.evaluate(node => node.scrollLeft)).toBeGreaterThan(0)
      expect((await bounds(copy)).x).toBeCloseTo(button.x, 1)

      await copy.click()
      await expect(copy).toHaveAttribute('aria-label', '已复制')
      await expect(copy).toHaveAttribute('title', '已复制')
      const copied = await page.evaluate(() => {
        const events = (window as Window & { copyEvents?: NativeEvent[] }).copyEvents
        return events?.filter(event => event.type === 'copyCode').at(-1)
      })
      expect(copied).toEqual({ type: 'copyCode', payload: { docVersion: 69, text } })
      if (mode === 'wysiwyg' && block === named) {
        expect(await page.evaluate(() => window.getSelection()?.toString())).toBe(selection)
      }
      await code.evaluate(node => { node.scrollLeft = 0 })
      if (block === plain) {
        const filename = mode === 'readonly' ? 'issue-69-code-copy-readonly-dark.png' : 'issue-69-code-copy.png'
        await mkdir(snapshotDir, { recursive: true })
        await page.locator('.tiptap').screenshot({ path: resolve(snapshotDir, filename) })
      }
      await expect(copy).toHaveAttribute('aria-label', '复制代码')
      const wrap = block.getByRole('button', { name: '自动换行' })
      await wrap.click()
      await expect(wrap).toHaveAttribute('aria-pressed', 'true')
      await expect(code).toHaveCSS('white-space', 'pre-wrap')
      await expect(code).toHaveCSS('overflow-wrap', 'anywhere')
      expect(await code.evaluate(node => node.scrollWidth)).toBe(await code.evaluate(node => node.clientWidth))
      await wrap.click()
      await expect(wrap).toHaveAttribute('aria-pressed', 'false')
      await expect(code).toHaveCSS('white-space', 'pre')
    }
    await expectClean(page, codeSample)
  }
})

test('浏览器没有原生宿主时使用剪贴板 API，并在拒绝写入后回退到 copy 事件', async ({ page }) => {
  await openEditor(page, codeSample)
  await page.evaluate(() => {
    const writes: string[] = []
    Object.assign(window, { clipboardWrites: writes })
    Object.defineProperty(navigator, 'clipboard', {
      value: { writeText: async (text: string) => { writes.push(text) } },
      configurable: true,
    })
  })

  const block = page.locator('.tiptap pre').first()
  const button = block.locator('.code-copy')
  await block.hover()
  await button.click()
  await expect(button).toHaveAttribute('aria-label', 'Copied')
  expect(await page.evaluate(() => (window as Window & { clipboardWrites?: string[] }).clipboardWrites))
    .toEqual([namedCode])

  await expect(button).toHaveAttribute('aria-label', 'Copy code')
  await page.evaluate(() => {
    Object.defineProperty(navigator, 'clipboard', {
      value: { writeText: async () => { throw new DOMException('Denied', 'NotAllowedError') } },
    })
    const setData = DataTransfer.prototype.setData
    DataTransfer.prototype.setData = function (type, text) {
      if (type === 'text/plain') Object.assign(window, { copiedLegacyText: text })
      return setData.call(this, type, text)
    }
    window.__taroEditor.setMode('readonly')
  })
  await button.click()
  await expect(button).toHaveAttribute('aria-label', 'Copied')
  expect(await page.evaluate(() => (window as Window & { copiedLegacyText?: string }).copiedLegacyText))
    .toBe(namedCode)
  await expectClean(page, codeSample)
})

test('长语言名省略显示，原生复制失败后仍可重试', async ({ page }) => {
  const language = 'long-language-'.repeat(24)
  const markdown = '```' + language + '\nexample\n```'
  await openEditor(page, markdown)
  const errors: Error[] = []
  page.on('pageerror', error => errors.push(error))
  await page.evaluate(() => {
    let attempts = 0
    window.webkit = {
      messageHandlers: {
        taroEditor: {
          postMessage(event) {
            if (event.type === 'copyCode' && ++attempts === 1) throw new Error('Clipboard unavailable')
          },
        },
      },
    }
  })
  const block = page.locator('.tiptap pre')
  const label = block.locator('.code-language')
  const button = block.locator('.code-copy')
  await block.hover()
  await expect(label).toHaveText(language)
  await expect(label).toHaveCSS('white-space', 'nowrap')
  await expect(label).toHaveCSS('text-overflow', 'ellipsis')
  expect(await label.evaluate(node => node.scrollWidth > node.clientWidth)).toBe(true)
  const labelBox = await bounds(label)
  expect((await bounds(button)).x - (labelBox.x + labelBox.width)).toBeGreaterThanOrEqual(4)

  await button.click()
  await expect(button).toHaveAttribute('aria-label', 'Copy code')
  await button.click()
  await expect(button).toHaveAttribute('aria-label', 'Copied')
  expect(errors).toEqual([])
  await expectClean(page, markdown)
})

test('空行分隔的任务项与相邻任务列表保持相同间距', async ({ page }) => {
  await openEditor(page, taskSample)
  const lists = page.locator('.tiptap > ul[data-type="taskList"]')
  await expect(lists).toHaveCount(2)
  const items = lists.first().locator(':scope > li')
  await expect(items).toHaveCount(3)
  const [first, second, third] = await Promise.all([bounds(items.nth(0)), bounds(items.nth(1)), bounds(items.nth(2))])
  const gap = second.y - (first.y + first.height)
  expect(gap).toBeCloseTo(3, 0)
  expect(Math.abs(third.y - (second.y + second.height) - gap)).toBeLessThan(1)
  await expect(page.locator('.tiptap pre code')).toContainText('key: value')
  await expect(page.locator('.tiptap table')).toContainText('需要缩进对齐')
  await expectClean(page, taskSample)
  await mkdir(snapshotDir, { recursive: true })
  await page.locator('.tiptap').screenshot({ path: resolve(snapshotDir, 'issue-69-task-list-spacing.png') })

  const adjacent = '- [x] A\n- [ ] B\n* [ ] C'
  await page.evaluate(markdown => {
    window.__taroEditor.loadDocument({ markdown, docVersion: 70, mode: 'wysiwyg' })
  }, adjacent)
  await expect(lists).toHaveCount(2)
  const lastInFirstList = await bounds(lists.first().locator('li').last())
  const firstInSecondList = await bounds(lists.last().locator('li').first())
  expect(Math.abs(firstInSecondList.y - (lastInFirstList.y + lastInFirstList.height) - gap)).toBeLessThan(1)
  await expectClean(page, adjacent)
})

test('混合列表正文对齐，复选框位于标记栏', async ({ page }) => {
  await openEditor(page, '1. xx xx\n- [ ] xcxxxx\n- xxxxx')
  const rows = page.locator('.tiptap li p')
  await expect(rows).toHaveCount(3)
  const [first, task, last] = await Promise.all([bounds(rows.nth(0)), bounds(rows.nth(1)), bounds(rows.nth(2))])
  expect(task.x).toBeCloseTo(first.x, 1)
  expect(last.x).toBeCloseTo(first.x, 1)
  expect(task.y - first.y - first.height).toBeCloseTo(3, 0)
  expect(last.y - task.y - task.height).toBeCloseTo(3, 0)
  const checkbox = page.locator('.tiptap input[type=checkbox]')
  const box = await bounds(checkbox)
  expect(box.x + box.width).toBeLessThan(task.x)
  await checkbox.click()
  await expect(checkbox).toBeChecked()
})
