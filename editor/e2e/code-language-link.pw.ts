import { mkdir } from 'node:fs/promises'
import { resolve } from 'node:path'
import { fileURLToPath } from 'node:url'
import { expect, test, type Page } from '@playwright/test'
import type { NativeEvent } from '../src/bridge/protocol.ts'

const editorRoot = fileURLToPath(new URL('../', import.meta.url))
const snapshotDir = resolve(
  process.env.TARO_EDITOR_SNAPSHOT_DIR ?? resolve(editorRoot, '../build/editor-snapshots'),
)

type EventWindow = Window & { __issue56Events: NativeEvent[] }

async function openEditor(page: Page) {
  const baseURL = process.env.TARO_EDITOR_BASE_URL
  if (!baseURL) throw new Error('Vite preview URL is unavailable')
  await page.goto(baseURL)
  await page.waitForFunction(() => window.__taroEditor)
  await page.evaluate(() => {
    const events: NativeEvent[] = []
    Object.assign(window, { __issue56Events: events })
    window.webkit = {
      messageHandlers: {
        taroEditor: {
          postMessage(message) {
            events.push(message)
          },
        },
      },
    }
  })
}

test('代码语言标签上报原生锚点并支持自定义语言、清除和撤销', async ({ page }) => {
  await openEditor(page)
  await page.evaluate(() => window.__taroEditor.loadDocument({
    markdown: '```python\nprint("hello")\n```\n\n```\nplain\n```',
    docVersion: 56,
    mode: 'wysiwyg',
  }))
  const blocks = page.locator('.tiptap pre')
  const python = blocks.nth(0).locator('[data-code-language-trigger]')
  const plain = blocks.nth(1).locator('[data-code-language-trigger]')
  await expect(python).toHaveText('python')
  await expect(python).toHaveAttribute('contenteditable', 'false')
  await expect(python).toHaveCSS('user-select', 'none')
  await expect(plain).toHaveText('Plain Text')
  await expect(plain).toHaveCSS('opacity', '0')

  await python.click()
  const clicked = await page.evaluate(() => {
    const events = (window as unknown as EventWindow).__issue56Events
    const event = events.filter(event => event.type === 'codeLanguageClicked').at(-1)
    if (event?.type !== 'codeLanguageClicked') throw new Error('Missing code language event')
    return event.payload
  })
  expect(clicked.docVersion).toBe(56)
  expect(clicked.target).toEqual({ docVersion: 56, contentRevision: 0, pos: 0, kind: 'codeBlock' })
  expect(clicked.language).toBe('python')
  expect(clicked.rect.width).toBeGreaterThan(0)
  expect(clicked.rect.height).toBeGreaterThan(0)
  expect(await page.evaluate(payload => window.__taroEditor.applyAtNodeTarget(payload.target, { kind: 'codeBlock', language: '  rust  ' }), clicked)).toBe(true)
  await expect(python).toHaveText('rust')
  expect(await page.evaluate(() => window.__taroEditor.getMarkdown()))
    .toBe('```rust\nprint("hello")\n```\n\n```\nplain\n```')
  expect(await page.evaluate(() => window.__taroEditor.execCommand('undo'))).toBe(true)
  await expect(python).toHaveText('python')

  await blocks.nth(1).hover()
  await expect(plain).toHaveCSS('opacity', '1')
  await plain.click()
  expect(await page.evaluate(() => {
    const event = (window as unknown as EventWindow).__issue56Events
      .filter(event => event.type === 'codeLanguageClicked').at(-1)
    if (event?.type !== 'codeLanguageClicked') throw new Error('Missing plain text event')
    return window.__taroEditor.applyAtNodeTarget(event.payload.target, { kind: 'codeBlock', language: 'custom-language' })
  })).toBe(true)
  await expect(plain).toHaveText('custom-language')
  await python.click()
  expect(await page.evaluate(() => {
    const event = (window as unknown as EventWindow).__issue56Events
      .filter(event => event.type === 'codeLanguageClicked').at(-1)
    if (event?.type !== 'codeLanguageClicked') throw new Error('Missing code language event')
    return window.__taroEditor.applyAtNodeTarget(event.payload.target, { kind: 'codeBlock', language: '' })
  })).toBe(true)
  await expect(python).toHaveText('Plain Text')

  const countBeforeReadonly = await page.evaluate(() => (
    (window as unknown as EventWindow).__issue56Events.filter(event => event.type === 'codeLanguageClicked').length
  ))
  await page.evaluate(() => window.__taroEditor.setMode('readonly'))
  await plain.dispatchEvent('click')
  expect(await page.evaluate(() => (
    (window as unknown as EventWindow).__issue56Events.filter(event => event.type === 'codeLanguageClicked').length
  ))).toBe(countBeforeReadonly)

  await page.evaluate(() => window.__taroEditor.setMode('wysiwyg'))
  await mkdir(snapshotDir, { recursive: true })
  for (const theme of ['light', 'dark'] as const) {
    await page.evaluate(theme => window.__taroEditor.setTheme(theme), theme)
    await page.screenshot({
      path: resolve(snapshotDir, `code-language-${theme}.png`),
      fullPage: true,
      animations: 'disabled',
    })
  }
})

test('文档链接普通点击与 Command 点击分别上报当前标签页和新标签页', async ({ page }) => {
  await openEditor(page)
  await page.evaluate(() => window.__taroEditor.loadDocument({
    markdown: '[Next](next.md#part)',
    baseUrl: new URL('/guide/', window.location.href).href,
    docVersion: 56,
    mode: 'wysiwyg',
  }))
  const anchor = page.locator('.tiptap a')
  await anchor.click()
  expect(await page.evaluate(() => (window as unknown as EventWindow).__issue56Events
    .filter(event => event.type === 'linkClicked'))).toHaveLength(0)
  await page.evaluate(() => window.__taroEditor.setMode('readonly'))
  await anchor.click()
  expect(await page.evaluate(() => {
    const event = (window as unknown as EventWindow).__issue56Events.filter(event => event.type === 'linkClicked').at(-1)
    return event?.type === 'linkClicked' ? event.payload : null
  })).toMatchObject({ href: 'next.md#part', openInNewTab: false })

  await anchor.click({ modifiers: ['Meta'] })
  expect(await page.evaluate(() => {
    const event = (window as unknown as EventWindow).__issue56Events.filter(event => event.type === 'linkClicked').at(-1)
    return event?.type === 'linkClicked' ? event.payload : null
  })).toMatchObject({ href: 'next.md#part', openInNewTab: true })
})
