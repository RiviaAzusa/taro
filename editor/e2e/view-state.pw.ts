import { expect, test } from '@playwright/test'
import type { NativeEvent, TaroEditorBridge } from '../src/bridge/protocol.ts'

interface RecordingWindow extends Window {
  __taroEditor: TaroEditorBridge
  wrapUpdates: Extract<NativeEvent, { type: 'codeWrapChanged' }>['payload'][]
  scrollUpdates: { docVersion: number; scrollY: number }[]
}

test('read-only opens with non-editable Markdown and restores wrap choices', async ({ page }) => {
  await page.goto(process.env.TARO_EDITOR_BASE_URL!)
  await page.waitForFunction(() => window.__taroEditor)
  const markdown = '```js\n' + 'const longName = "some text"; '.repeat(32) + '\n```\n'
  await page.evaluate(markdown => {
    const host = window as unknown as RecordingWindow
    host.wrapUpdates = []
    window.webkit = { messageHandlers: { taroEditor: { postMessage(event) {
      if (event.type === 'codeWrapChanged') host.wrapUpdates.push(event.payload)
    } } } }
    window.__taroEditor.loadDocument({ markdown, docVersion: 51 })
  }, markdown)
  const editor = page.locator('.tiptap')
  const pre = editor.locator('pre')
  const button = pre.getByRole('button', { name: 'Wrap lines' })
  await expect(editor).toHaveAttribute('contenteditable', 'false')
  await pre.hover()
  await expect(button).toHaveAttribute('aria-pressed', 'false')
  await button.click()
  await expect(button).toHaveAttribute('aria-pressed', 'true')
  await expect(pre.locator('code')).toHaveCSS('white-space', 'pre-wrap')
  expect(await page.evaluate(() => window.__taroEditor.getMarkdown())).toBe(markdown)
  const overrides = await page.evaluate(() => {
    const update = (window as unknown as RecordingWindow).wrapUpdates.at(-1)!
    if (update.docVersion !== 51) throw new Error('Unexpected wrap update version')
    return update.overrides
  })
  expect(Object.values(overrides)).toEqual([true])

  await page.evaluate(markdown => {
    window.__taroEditor.applyExternalReload({ markdown, expectedDocVersion: 51, docVersion: 52 })
  }, '# Externally updated\n\n' + markdown)
  await expect(button).toHaveAttribute('aria-pressed', 'true')
  await page.evaluate(markdown => window.__taroEditor.loadDocument({ markdown, docVersion: 53 }), markdown)
  await expect(button).toHaveAttribute('aria-pressed', 'false')
  await page.evaluate(({ markdown, overrides }) => window.__taroEditor.loadDocument({
    markdown, docVersion: 54, codeWrapOverrides: overrides,
  }), { markdown, overrides })
  await expect(button).toHaveAttribute('aria-pressed', 'true')
  expect(await page.evaluate(() => window.__taroEditor.getState().dirty)).toBe(false)
})

test('scroll notifications use the visible editor and current document version', async ({ page }) => {
  await page.goto(process.env.TARO_EDITOR_BASE_URL!)
  await page.waitForFunction(() => window.__taroEditor)
  await page.evaluate(() => {
    const host = window as unknown as RecordingWindow
    host.scrollUpdates = []
    window.webkit = { messageHandlers: { taroScroll: { postMessage(update) {
      host.scrollUpdates.push(update)
    } } } }
    window.__taroEditor.loadDocument({ markdown: 'A paragraph\n\n'.repeat(150), docVersion: 61 })
    window.scrollTo({ top: 300, behavior: 'instant' })
  })
  const lastUpdate = () => page.evaluate(() => (window as unknown as RecordingWindow).scrollUpdates.at(-1))
  await expect.poll(lastUpdate).toMatchObject({ docVersion: 61, scrollY: 300 })
  await page.evaluate(() => {
    window.__taroEditor.loadDocument({ markdown: 'A line\n'.repeat(150), mode: 'source', docVersion: 62 })
    document.querySelector<HTMLTextAreaElement>('#source')!.scrollTop = 240
  })
  await expect.poll(lastUpdate).toMatchObject({ docVersion: 62, scrollY: 240 })
})

test('explicit jumps capture a paragraph across reflow and group consecutive finds', async ({ page }) => {
  await page.setViewportSize({ width: 680, height: 600 })
  await page.goto(process.env.TARO_EDITOR_BASE_URL!)
  await page.waitForFunction(() => window.__taroEditor)
  const origin = await page.evaluate(() => {
    const editor = window.__taroEditor
    const markdown = Array.from({ length: 35 }, (_, i) =>
      '# Chapter ' + i + '\n\n' + ('正文内容'.repeat(40) + '\n\n').repeat(3)).join('')
    editor.loadDocument({ markdown, docVersion: 65 })
    const target = document.querySelectorAll('.tiptap p')[58]!
    target.scrollIntoView({ block: 'start', behavior: 'instant' })
    const updates: import('../src/bridge/protocol.ts').ReadingPosition[] = []
    window.webkit = { messageHandlers: { taroScroll: { postMessage(update) {
      if (update.departure) updates.push(update.position)
    } } } }
    editor.scrollToHeading(29)
    editor.find('Chapter')
    editor.findNext()
    editor.find('Chapter 1')
    return updates
  })
  expect(origin).toHaveLength(2)
  expect(JSON.stringify(origin)).not.toContain('Chapter')
  await page.setViewportSize({ width: 420, height: 600 })
  await page.evaluate(position => window.__taroEditor.restoreReadingPosition(position, 0, null), origin[0]!)
  await expect.poll(() => page.locator('.tiptap p').nth(58).evaluate(p =>
    Math.abs(p.getBoundingClientRect().top))).toBeLessThan(2)
})
