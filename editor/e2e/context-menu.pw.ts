import { expect, test } from '@playwright/test'
import type { EditorMenuContext } from '../src/bridge/protocol.ts'

declare global {
  interface Window { menuSnapshots: EditorMenuContext[] }
}

test('right click captures the target before WebKit changes selection', async ({ page }) => {
  await page.goto(process.env.TARO_EDITOR_BASE_URL!)
  await page.waitForFunction(() => window.__taroEditor)
  await page.evaluate(() => {
    window.menuSnapshots = []
    window.webkit = { messageHandlers: { taroEditor: { postMessage(event) {
      if (event.type === 'contextMenu') window.menuSnapshots.push(event.payload)
    } } } }
    window.__taroEditor.loadDocument({
      markdown: '**selected**\n\n[notes](notes.md)\n\n| A | B |\n| --- | --- |\n| one | two |',
      mode: 'wysiwyg', docVersion: 98,
    })
  })
  const text = page.locator('.tiptap strong')
  await text.selectText()
  await text.click({ button: 'right' })
  expect(await page.evaluate(() => window.menuSnapshots)).toMatchObject([
    { selectionText: 'selected', markdown: '**selected**', mode: 'wysiwyg', docVersion: 98 },
  ])
  await page.locator('.tiptap a').click({ button: 'right' })
  expect(await page.evaluate(() => window.menuSnapshots.at(-1))).toMatchObject({ hit: 'link', href: 'notes.md' })
  await page.locator('.tiptap td').last().click({ button: 'right' })
  const result = await page.evaluate(() => {
    const menu = window.menuSnapshots.at(-1)!
    const applied = window.__taroEditor.applyAtBookmark(menu.bookmark, { type: 'command', command: 'deleteColumn' })
    return { hit: menu.hit, applied, count: window.menuSnapshots.length }
  })
  expect(result).toEqual({ hit: 'table', applied: true, count: 3 })
  await expect(page.locator('.tiptap td')).toHaveText('one')
})
