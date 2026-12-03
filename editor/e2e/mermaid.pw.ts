import { expect, test, type Page } from '@playwright/test'
import { mkdir } from 'node:fs/promises'
import { resolve } from 'node:path'
import { fileURLToPath, pathToFileURL } from 'node:url'
import type { NativeEventPayloads } from '../src/bridge/protocol.ts'

const editorRoot = fileURLToPath(new URL('..', import.meta.url))
const snapshots = process.env.TARO_EDITOR_SNAPSHOT_DIR ?? resolve(editorRoot, '../build/editor-snapshots')
const flowchart = [
  'flowchart TD',
  '  A[Draft] --> B{Ready?}',
  '  B -->|Yes| C[Publish]',
  '  B -->|Review| D[Revise]',
].join('\n')
const sequence = [
  'sequenceDiagram',
  '  participant W as Writer',
  '  participant R as Reviewer',
  '  W->>R: Request review',
  '  R-->>W: Leave feedback',
].join('\n')
const fence = (source: string) => '```mermaid\n' + source + '\n```'

async function openEditor(page: Page) {
  await page.addInitScript(() => {
    window.webkit = { messageHandlers: { taroEditor: { postMessage() {} } } }
  })
  await page.goto(process.env.TARO_EDITOR_BASE_URL!)
  await page.waitForFunction(() => !!window.__taroEditor)
}

async function loadMarkdown(page: Page, markdown: string, mode: 'wysiwyg' | 'readonly' | 'source' = 'wysiwyg') {
  await page.evaluate(({ markdown, mode }) => window.__taroEditor.loadDocument({
    markdown, mode, docVersion: 1, baseUrl: 'md-asset://document-assets/',
  }), { markdown, mode })
}

async function expectClean(page: Page, markdown: string) {
  expect(await page.evaluate(() => ({
    markdown: window.__taroEditor.getMarkdown(),
    dirty: window.__taroEditor.getState().dirty,
  }))).toEqual({ markdown, dirty: false })
}

test('beautified flowchart and official sequence diagram use live theme colors', async ({ page }) => {
  const requests: string[] = []
  const base = new URL(process.env.TARO_EDITOR_BASE_URL!)
  page.on('request', request => requests.push(request.url()))
  await openEditor(page)
  await loadMarkdown(page, '```math\n2 + 2\n```')
  await expect(page.locator('.raw-source-block')).toBeVisible()
  expect(requests.filter(url => url.endsWith('/mermaid.js'))).toEqual([])

  const markdown = ['# Review workflow', fence(flowchart), fence(sequence)].join('\n\n')
  await loadMarkdown(page, markdown, 'source')
  await expect(page.locator('#source')).toHaveValue(markdown)
  expect(requests.filter(url => url.endsWith('/mermaid.js'))).toEqual([])
  await page.evaluate(() => window.__taroEditor.setMode('wysiwyg'))

  const diagrams = page.locator('.mermaid-preview svg')
  const flow = diagrams.nth(0)
  const seq = diagrams.nth(1)
  await expect(diagrams).toHaveCount(2)
  await expect(flow.locator('.beautified-decision > rect.label-container')).toBeVisible()
  await expect(flow.locator('.edgeLabel rect.background').first()).toHaveCSS('rx', '8px')
  await expect(flow.locator('marker[id$="-pointEnd"] path').first()).toHaveCSS('fill', 'none')
  await expect(seq.locator('.actor').first()).toBeVisible()
  await expect(seq.locator('.beautified-decision')).toHaveCount(0)

  await page.evaluate(() => { document.documentElement.dataset.browserPreview = 'true' })
  await mkdir(snapshots, { recursive: true })
  for (const [theme, fill] of [
    ['light', 'rgb(249, 249, 249)'],
    ['dark', 'rgb(38, 38, 38)'],
  ] as const) {
    await page.evaluate(theme => window.__taroEditor.setTheme(theme), theme)
    await expect(flow.locator('.node:not(.beautified-decision) > rect.label-container').first()).toHaveCSS('fill', fill)
    await expect(seq.locator('rect.actor').first()).toHaveCSS('fill', fill)
    const line = await seq.locator('.messageLine0').first().evaluate(node => getComputedStyle(node).stroke)
    const channel = Number(/^rgb\((\d+), \1, \1\)$/.exec(line)?.[1])
    expect(channel).toBeGreaterThan(theme === 'light' ? 80 : 130)
    expect(channel).toBeLessThan(theme === 'light' ? 110 : 180)
    await expectClean(page, markdown)
    await page.screenshot({ path: resolve(snapshots, `issue-67-mermaid-${theme}.png`), fullPage: true })
  }

  const oldSVG = await flow.elementHandle()
  await page.evaluate(() => {
    document.querySelector('#mdp-theme-overrides')!.textContent =
      ':root[data-mdp-color-scheme="dark"] { --code-bg: #433d31; --text: #f4e7cd; --mdp-page-bg: #302d28; }'
  })
  await expect(flow.locator('.node:not(.beautified-decision) > rect.label-container').first()).toHaveCSS('fill', 'rgb(67, 61, 49)')
  await expect(seq.locator('rect.actor').first()).toHaveCSS('fill', 'rgb(67, 61, 49)')
  expect(await oldSVG?.evaluate(node => node.isConnected)).toBe(false)
  await expectClean(page, markdown)

  await page.evaluate(() => window.__taroEditor.setMode('readonly'))
  await expect(flow).toBeVisible()
  await expect(page.locator('.mermaid-edit').first()).toBeHidden()
  await flow.dblclick()
  await expect(page.getByRole('textbox', { name: 'Mermaid source' })).toHaveCount(0)
  expect(requests.filter(url => url.endsWith('/mermaid.js'))).toHaveLength(1)
  expect(requests.filter(url => new URL(url).origin !== base.origin)).toEqual([])
})

test('diagram editing routes all entries to the bridge, commits once and retains the last valid preview', async ({ page }) => {
  await openEditor(page)
  type EditRequest = NativeEventPayloads['mermaidEditClicked']
  const requests: EditRequest[] = []
  await page.exposeFunction('recordMermaidEdit', (event: EditRequest) => requests.push(event))
  await page.evaluate(() => {
    delete window.webkit
    window.addEventListener('mermaidEditClicked', event => {
      void (window as Window & { recordMermaidEdit?: (payload: EditRequest) => Promise<number> })
        .recordMermaidEdit?.((event as CustomEvent<EditRequest>).detail)
    })
  })
  const markdown = 'Before\r\n\r\n' + fence(flowchart).replaceAll('\n', '\r\n') + '\r\n\r\n```js\r\n1\r\n```\r\n'
  await loadMarkdown(page, markdown)

  const block = page.locator('.mermaid-block')
  const svg = block.locator('.mermaid-preview svg')
  const edit = block.getByRole('button', { name: 'Edit' })
  const copy = page.locator('.code-copy')
  await expect(svg.getByText('Draft')).toBeVisible()
  await expect(edit).toHaveCSS('opacity', '0')
  await expect(edit).toHaveText('')
  await expect(edit.locator('svg')).toHaveAttribute('aria-hidden', 'true')
  await expect(edit).toHaveAttribute('title', 'Edit')
  const style = (button: typeof edit) => button.evaluate(node => {
    const { width, height, borderRadius, borderColor, backgroundColor, color } = getComputedStyle(node)
    return { width, height, borderRadius, borderColor, backgroundColor, color }
  })
  expect(await style(edit)).toEqual(await style(copy))
  await copy.locator('xpath=ancestor::pre').hover()
  await copy.hover()
  const hoveredCopy = await style(copy)
  await block.hover()
  await expect(edit).toHaveCSS('opacity', '1')
  await edit.hover()
  expect(await style(edit)).toEqual(hoveredCopy)
  await page.mouse.move(0, 0)
  await expect(edit).toHaveCSS('opacity', '0')
  await page.evaluate(() => window.__taroEditor.setLanguage('zh-Hans'))
  await expect(block.getByRole('button', { name: '编辑' })).toHaveAttribute('title', '编辑')
  await page.evaluate(() => window.__taroEditor.setLanguage('en'))

  await edit.focus()
  await expect(edit).toHaveCSS('opacity', '1')
  await edit.click()
  await expect.poll(() => requests.length).toBe(1)
  const request = requests[0]!
  expect(request).toEqual({ docVersion: 1, pos: expect.any(Number), source: flowchart })
  const apply = (source: string) => page.evaluate(({ docVersion, pos, source }) =>
    window.__taroEditor.setMermaidSource(docVersion, pos, source), { ...request, source })
  expect(await apply(flowchart)).toBe(true)
  await expectClean(page, markdown)
  await expect(block.locator('.mermaid-source, textarea')).toHaveCount(0)
  expect(await apply(flowchart.replace('Draft', 'Prepare'))).toBe(true)
  await expect(svg.getByText('Prepare')).toBeVisible()
  expect(await page.evaluate(() => window.__taroEditor.getMarkdown())).toBe(markdown.replace('Draft', 'Prepare'))
  await page.keyboard.press('Meta+z')
  await expect(svg.getByText('Draft')).toBeVisible()
  await expectClean(page, markdown)

  await svg.dblclick()
  await expect.poll(() => requests.length).toBe(2)
  expect(requests[1]).toEqual(request)
  const invalid = 'flowchart LR\n  A --> ['
  const previousId = await svg.getAttribute('id')
  expect(await apply(invalid)).toBe(true)
  await expect(block.getByRole('status')).toContainText(/line \d+/i)
  await expect(svg).toHaveAttribute('id', previousId!)
  await expect(svg.getByText('Draft')).toBeVisible()
  await expect(block.locator('pre')).toBeHidden()
  expect(await page.evaluate(() => window.__taroEditor.getState().dirty)).toBe(true)

  await svg.click()
  await expect(block).toHaveClass(/ProseMirror-selectednode/)
  await page.mouse.move(0, 0)
  await expect(edit).toHaveCSS('opacity', '1')
  await page.keyboard.press('Meta+Enter')
  await expect.poll(() => requests.length).toBe(3)
  expect(requests[2]).toEqual({ ...request, source: invalid })
  await page.evaluate(() => window.__taroEditor.setMode('readonly'))
  await expect(edit).toBeHidden()
  await svg.dblclick()
  expect(await apply(flowchart)).toBe(false)
  expect(requests).toHaveLength(3)
})

test('file URL renders offline, allows horizontal scrolling and shows initial errors as source', async ({ page }) => {
  const requests: string[] = []
  page.on('request', request => requests.push(request.url()))
  const links: unknown[] = []
  await page.exposeFunction('recordMermaidLink', (event: unknown) => links.push(event))
  await page.addInitScript(() => {
    window.webkit = {
      messageHandlers: {
        taroEditor: {
          postMessage(event) {
            if (event.type === 'linkClicked') void (window as Window & {
              recordMermaidLink?: (value: unknown) => Promise<void>
            }).recordMermaidLink?.(event)
          },
        },
      },
    }
  })
  await page.goto(pathToFileURL(resolve(editorRoot, 'dist/index.html')).href)
  await page.waitForFunction(() => !!window.__taroEditor)
  const wide = 'graph LR\n' + Array.from({ length: 17 }, (_, i) => `N${i}[Document step ${i}]`).join(' --> ')
    + '\nclick N0 href "https://example.invalid/"\nN17@{ img: "https://example.invalid/image.png", label: "Offline asset" }'
  const invalid = fence('flowchart LR\n  A --> [')
  const markdown = [fence(wide), invalid].join('\n\n')
  await loadMarkdown(page, markdown)

  const preview = page.locator('.mermaid-preview').first()
  await expect(preview.locator('svg')).toBeVisible()
  await expect(preview.getByText('Offline asset')).toBeVisible()
  await expect(preview.locator('image')).toHaveCount(0)
  await expect.poll(() => preview.evaluate(element => element.scrollWidth - element.clientWidth)).toBeGreaterThan(300)
  expect(await preview.evaluate(element => {
    element.scrollLeft = 200
    return element.scrollLeft
  })).toBeGreaterThan(0)

  const link = preview.locator('a').first()
  expect(await link.evaluate(anchor => anchor.dispatchEvent(new MouseEvent('click', {
    bubbles: true, cancelable: true,
  })))).toBe(false)
  expect(links).toEqual([])
  const errorBlock = page.locator('.mermaid-block').nth(1)
  await expect(errorBlock.getByRole('status')).toContainText(/line \d+/i)
  await expect(errorBlock.locator('pre')).toHaveText(invalid)
  await expectClean(page, markdown)
  expect(requests.filter(url => !url.startsWith('file:'))).toEqual([])
})

test('class, ER, state, Gantt and pie retain their official renderers', async ({ page }) => {
  await openEditor(page)
  const markdown = [
    '%%{init: {"layout":"beautified-flowchart"}}%%\nclassDiagram\nAnimal <|-- Bird',
    'erDiagram\nWriter ||--o{ Draft : writes\nDraft {\n  string title\n}',
    'stateDiagram-v2\n[*] --> Draft\nDraft --> Published',
    'gantt\n  dateFormat YYYY-MM-DD\n  section Review\n  Draft :2026-12-01, 2d',
    'pie\n  "Drafts": 2\n  "Reviewed": 3\n  "Published": 1',
  ].map(fence).join('\n\n')
  await loadMarkdown(page, markdown, 'readonly')
  await expect(page.locator('.mermaid-preview > svg')).toHaveCount(5)
  await expect(page.locator('.mermaid-preview .beautified-decision')).toHaveCount(0)
  await expect(page.locator('.mermaid-preview svg').first()).toContainText('Bird')
  await expect(page.locator('.mermaid-preview svg').last()).toContainText('Reviewed')
  await expectClean(page, markdown)
})
