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
    .filter(event => event.type === 'linkClicked'))).toHaveLength(1)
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

test('标题标仅在富文本顶层标题悬停或插入点所在行显示，按节点改级', async ({ page }) => {
  await openEditor(page)
  await page.evaluate(() => window.__taroEditor.loadDocument({
    markdown: 'Introduction\n\n## Notes\n\n> ### Nested\n\n- Item\n\n###### Details',
    docVersion: 110, mode: 'wysiwyg',
  }))
  const heading = page.locator('.tiptap > h2')
  const body = page.locator('.tiptap > p').first()
  const top = (await body.boundingBox())!.y
  const marker = () => heading.evaluate(h => {
    const style = getComputedStyle(h, '::before')
    return [style.content, style.opacity]
  })
  await body.click()
  await expect.poll(marker).toEqual(['"H2"', '0'])
  await heading.click()
  await page.mouse.move(0, 0)
  await expect.poll(marker).toEqual(['"H2"', '1'])
  await body.click()
  await expect.poll(marker).toEqual(['"H2"', '0'])
  await heading.hover()
  await expect.poll(marker).toEqual(['"H2"', '1'])
  const box = (await heading.boundingBox())!
  await page.mouse.move(box.x - 16, box.y + 10)
  await expect.poll(marker).toEqual(['"H2"', '1'])
  for (const selector of ['blockquote h3', 'li', 'p']) {
    expect(await page.locator('.tiptap ' + selector).first().evaluate(el => getComputedStyle(el, '::before').content)).not.toMatch(/H[1-6]/)
  }
  await mkdir(snapshotDir, { recursive: true })
  for (const theme of ['light', 'dark'] as const) {
    await page.evaluate(theme => window.__taroEditor.setTheme(theme), theme)
    await page.screenshot({ path: resolve(snapshotDir, 'heading-' + theme + '.png'), clip: {
      x: box.x - 44, y: 0, width: 360, height: 260,
    } })
  }
  const before = await page.evaluate(() => window.__taroEditor.captureSelectionBookmark())
  await page.mouse.click(box.x - 16, box.y + 10)
  expect(await page.evaluate(() => window.__taroEditor.captureSelectionBookmark())).toEqual(before)
  const payload = await page.evaluate(() => {
    const event = (window as unknown as EventWindow).__issue56Events.find(e => e.type === 'headingClicked')
    return event?.type === 'headingClicked' ? event.payload : null
  })
  expect(payload).toMatchObject({ level: 2, docVersion: 110, target: { pos: 14, kind: 'heading' } })
  expect(payload!.rect.x + payload!.rect.width).toBeCloseTo(box.x)
  await page.setViewportSize({ width: 460, height: 600 })
  await expect.poll(async () => (await marker())[0]).toBe('none')
  await page.setViewportSize({ width: 1200, height: 900 })
  for (const mode of ['readonly', 'source', 'wysiwyg'] as const) {
    await page.evaluate(mode => window.__taroEditor.setMode(mode), mode)
    if (mode !== 'wysiwyg') expect((await marker())[0]).toBe('none')
    const canvas = mode === 'source' ? page.locator('textarea').first() : body
    expect((await canvas.boundingBox())!.y).toBeCloseTo(top)
  }
  const change = (level: number) => page.evaluate(({ target, level }) =>
    window.__taroEditor.applyAtNodeTarget(target, { kind: 'heading', level }), { target: payload!.target, level })
  expect(await change(5)).toBe(true)
  await expect(page.locator('.tiptap > h5')).toHaveText('Notes')
  expect(await change(1)).toBe(false)
})

test('链接书签返回可见选区和光标的视口位置', async ({ page }) => {
  await openEditor(page)
  await page.evaluate(() => window.__taroEditor.loadDocument({
    markdown: 'Paragraph\n\n[Example](note.md)', docVersion: 110, mode: 'wysiwyg',
  }))
  const body = page.locator('.tiptap p').first()
  await body.click()
  const caret = await page.evaluate(() => window.__taroEditor.captureLinkSelection())
  expect(caret?.rect?.height).toBeGreaterThan(0)
  await body.selectText()
  await expect.poll(() => page.evaluate(() => window.__taroEditor.captureLinkSelection()?.text)).toBe('Paragraph')
  const selection = await page.evaluate(() => window.__taroEditor.captureLinkSelection())
  expect(selection?.rect?.width).toBeGreaterThan(0)
  const link = await page.evaluate(() => window.__taroEditor.captureLinkSelection({
    ...window.__taroEditor.captureSelectionBookmark(), from: 15, to: 15,
  }))
  expect(link?.href).toBe('note.md')
  expect(link!.rect!.y).toBeGreaterThan(selection!.rect!.y)
})

for (const mode of ['wysiwyg', 'readonly'] as const) {
  test(`file link gestures in ${mode}`, async ({ page }) => {
    await openEditor(page)
    await page.evaluate(mode => window.__taroEditor.loadDocument({
      markdown: '[Reference guide](guide.md)', docVersion: 1, mode,
    }), mode)
    const link = page.locator('.tiptap a')
    await expect(link).toHaveAttribute('data-link-kind', 'local-doc')
    await link.click()
    await link.click({ modifiers: ['Meta'] })
    const box = (await link.boundingBox())!
    await page.mouse.move(box.x + 24, box.y + 8)
    await page.mouse.down()
    await page.mouse.move(box.x + box.width - 8, box.y + 8, { steps: 8 })
    await page.mouse.up()
    expect(await page.evaluate(() => (window as unknown as EventWindow).__issue56Events
      .filter(event => event.type === 'linkClicked').map(event => event.payload.openInNewTab))).toEqual([false, true])
  })
}

for (const mode of ['wysiwyg', 'source'] as const) {
  test(`file reference completion in ${mode}`, async ({ page }) => {
    await openEditor(page)
    await page.evaluate(mode => window.__taroEditor.loadDocument({ markdown: '', docVersion: 1, mode }), mode)
    await page.locator(mode === 'source' ? 'textarea:visible' : '.tiptap').click()
    await page.keyboard.type('[Notes](')
    await expect.poll(() => page.evaluate(() => (window as unknown as EventWindow).__issue56Events
      .some(event => event.type === 'fileReference' && event.payload.label === 'Notes'))).toBe(true)
    expect(await page.evaluate(() => {
      const event = (window as unknown as EventWindow).__issue56Events.filter(e => e.type === 'fileReference').at(-1)
      return event?.payload.bookmark && window.__taroEditor.applyAtBookmark(event.payload.bookmark,
        { type: 'insertLink', text: 'Notes', href: 'notes.md#intro' })
    })).toBe(true)
    expect((await page.evaluate(() => window.__taroEditor.getMarkdown())).trim()).toBe('[Notes](notes.md#intro)')
  })
}

test('empty labels, missing references and URL dismissal', async ({ page }) => {
  await openEditor(page)
  await page.evaluate(() => window.__taroEditor.loadDocument({
    markdown: '[Broken](gone.md) [Section](guide.md#part) [PDF](map.pdf) [Site](https://example.org)',
    docVersion: 42, mode: 'readonly',
  }))
  await page.evaluate(() => window.__taroEditor.setMissingLinks(42, ['gone.md']))
  expect(await page.locator('.tiptap a').evaluateAll(links => links.map(link => link.getAttribute('data-link-kind'))))
    .toEqual(['missing', 'local-anchor', 'local-file', 'external'])
  await page.evaluate(() => window.__taroEditor.loadDocument({ markdown: '', mode: 'source', docVersion: 43 }))
  await page.locator('textarea:visible').click()
  await page.keyboard.type('[]()')
  const bookmark = await page.evaluate(() => (window as unknown as EventWindow).__issue56Events
    .filter(e => e.type === 'fileReference').at(-1)?.payload.bookmark)
  expect(bookmark).toMatchObject({ from: 0, to: 4 })
  await page.evaluate(bookmark => window.__taroEditor.applyAtBookmark(bookmark!,
    { type: 'insertLink', text: 'Guide', href: 'guide.md' }), bookmark)
  await page.keyboard.type(' [Web](')
  await page.keyboard.press('Escape')
  await page.keyboard.type('https://example.org)')
  expect(await page.evaluate(() => window.__taroEditor.getMarkdown())).toBe('[Guide](guide.md) [Web](https://example.org)')
})

test('horizontal navigation yields to a scrollable code block', async ({ page }) => {
  await openEditor(page)
  await page.evaluate(() => window.__taroEditor.loadDocument({
    markdown: '```\n' + 'wide '.repeat(120) + '\n```', mode: 'readonly', docVersion: 1,
  }))
  const pre = page.locator('.tiptap pre')
  await pre.evaluate(element => {
    element.style.overflowX = 'auto'
    element.style.width = '60px'
    element.firstElementChild!.setAttribute('style', 'display:block;width:900px')
  })
  await pre.dispatchEvent('wheel', { deltaX: 140 })
  const count = () => page.evaluate(() => (window as unknown as EventWindow).__issue56Events
    .filter(event => event.type === 'navigateHistory').length)
  expect(await count()).toBe(0)
  await expect.poll(async () => {
    await page.locator('body').dispatchEvent('wheel', { deltaX: -140 })
    return count()
  }, { intervals: [350] }).toBe(1)
})

test('inline tags preserve Markdown and report clicks only in prose', async ({ page }) => {
  await openEditor(page)
  const markdown = '# 标题 #heading\n\n需求评审 #产品/需求 #work/prd\n\n`#not-a-tag` · #1c1c1c · [#link](https://example.org) · [会议纪要](notes.md)\n\n~~~\n#code\n~~~\n'
  await page.evaluate(markdown => window.__taroEditor.loadDocument({
    markdown, docVersion: 74, mode: 'readonly',
  }), markdown)
  const tags = page.locator('.tiptap [data-inline-tag]')
  await expect(tags).toHaveText(['#产品/需求', '#work/prd'])
  await tags.first().click()
  expect(await page.evaluate(() => (window as unknown as EventWindow).__issue56Events
    .filter(event => event.type === 'tagClicked').map(event => event.payload)))
    .toEqual([{ docVersion: 74, tag: '产品/需求' }])
  expect(await page.evaluate(() => window.__taroEditor.getMarkdown())).toBe(markdown)
})
