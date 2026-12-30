import { expect, it } from 'vitest'
import type { NativeEvent } from '../src/bridge/protocol.ts'
import { controllerFixture } from './helpers.ts'

function context(target: Element, events: NativeEvent[]) {
  target.dispatchEvent(new MouseEvent('mousedown', { bubbles: false, button: 2 }))
  target.dispatchEvent(new MouseEvent('contextmenu', { bubbles: true, button: 2 }))
  const event = events.at(-1)
  if (event?.type !== 'contextMenu') throw new Error('Missing menu context')
  return event.payload
}

it('targets a link without changing the active selection', () => {
  const { controller, editor, events } = controllerFixture('start [label](notes.md)')
  const menu = context(editor.querySelector('a')!, events)
  expect(menu).toMatchObject({ hit: 'link', href: 'notes.md', localMarkdown: true, bookmark: { from: 7, to: 12 } })
  expect(controller.applyAtBookmark(menu.bookmark, { type: 'command', command: 'link' })).toBe(true)
  expect(controller.getMarkdown()).toBe('start label')
})

it.each([
  ['![pic](a.png)', '.image-block img', 'image'],
  ['```ts\nconst a = 1\n```', 'code', 'codeBlock'],
  ['```mermaid\ngraph TD\nA-->B\n```', '.mermaid-block', 'mermaid'],
] as const)('captures and guards %s', (markdown, selector, kind) => {
  const { controller, editor, events } = controllerFixture('first\n\n' + markdown)
  const menu = context(editor.querySelector(selector)!, events)
  expect(menu).toMatchObject({ hit: kind, target: { kind, docVersion: 1 } })
  if (kind === 'image') expect(menu).toMatchObject({ src: 'a.png', localImage: true, sizedImage: false })
  if (kind === 'codeBlock') {
    expect(menu.language).toBe('ts')
    expect(controller.performNodeAction(menu.target!, 'wrap')).toBe(true)
    expect(context(editor.querySelector(selector)!, events).wrapping).toBe(true)
    expect(controller.getMarkdown()).toBe('first\n\n' + markdown)
  }
  expect(controller.performNodeAction(menu.target!, 'edit')).toBe(kind !== 'image')
  if (kind !== 'image') {
    expect(events.at(-1)?.type).toBe(kind === 'codeBlock' ? 'codeLanguageClicked' : 'mermaidEditClicked')
  }
  expect(controller.performNodeAction(menu.target!, 'delete')).toBe(true)
  expect(controller.getMarkdown()).not.toContain(markdown)
  expect(controller.performNodeAction(menu.target!, 'delete')).toBe(false)
})

it('distinguishes Markdown, literal paste and stale bookmarks', () => {
  const { controller, editor, events } = controllerFixture('**hello**')
  controller.editor.commands.setTextSelection({ from: 1, to: 6 })
  const menu = context(editor.querySelector('strong')!, events)
  expect(menu).toMatchObject({ selectionText: 'hello', markdown: '**hello**' })
  expect(controller.applyAtBookmark(menu.bookmark, { type: 'paste', text: '*x*', literal: true })).toBe(true)
  expect(controller.editor.getText()).toBe('*x*')
  expect(controller.applyAtBookmark(menu.bookmark, { type: 'cut' })).toBe(false)
})

it('protects read mode and restores a source selection', () => {
  const { controller, editor, source, events } = controllerFixture('hello', { mode: 'readonly' })
  controller.editor.commands.setTextSelection({ from: 1, to: 3 })
  const read = context(editor.querySelector('p')!, events)
  expect(read).toMatchObject({ mode: 'readonly', selectionText: 'he' })
  expect(controller.applyAtBookmark(read.bookmark, { type: 'cut' })).toBe(false)
  controller.setMode('source')
  source.setSelectionRange(1, 4)
  const menu = context(source, events)
  expect(menu).toMatchObject({ mode: 'source', selectionText: 'ell' })
  source.setSelectionRange(0, 0)
  expect(controller.applyAtBookmark(menu.bookmark, { type: 'cut' })).toBe(true)
  expect(source.value).toBe('ho')
})

const table = 'before\n\n| A | B |\n| --- | --- |\n| c | d |\n| e | f |\n\nafter'

it.each([
  ['addRowBefore', ['AB', '', 'cd', 'ef']],
  ['addRowAfter', ['AB', 'cd', '', 'ef']],
  ['addColumnBefore', ['AB', 'cd', 'ef']],
  ['addColumnAfter', ['AB', 'cd', 'ef']],
  ['deleteRow', ['AB', 'ef']],
  ['deleteColumn', ['A', 'c', 'e']],
  ['deleteTable', []],
] as const)('applies %s to the clicked cell and round trips', (command, expected) => {
  const { controller, editor, events } = controllerFixture(table)
  const menu = context(editor.querySelectorAll('td')[1]!, events)
  expect(menu.hit).toBe('table')
  expect(controller.applyAtBookmark(menu.bookmark, { type: 'command', command })).toBe(true)
  const markdown = controller.getMarkdown()
  expect(markdown).toContain('before')
  expect(markdown).toContain('after')
  const loaded = controllerFixture(markdown)
  const rows = (root: Element) => Array.from(root.querySelectorAll('tr'), row =>
    Array.from(row.querySelectorAll('td, th'), cell => cell.textContent))
  expect(rows(editor).map(row => row.join(''))).toEqual(expected)
  expect(rows(loaded.editor)).toEqual(rows(editor))
  if (command === 'addColumnBefore') expect(rows(editor)[1]).toEqual(['c', '', 'd'])
  if (command === 'addColumnAfter') expect(rows(editor)[1]).toEqual(['c', 'd', ''])
  expect(controller.execCommand('undo')).toBe(true)
  expect(controller.getMarkdown()).toBe(table)
})

it.each(['addRowBefore', 'deleteRow'] as const)('preserves one GFM header after %s on row zero', command => {
  const { controller, editor, events } = controllerFixture(table)
  const menu = context(editor.querySelector('th')!, events)
  expect(controller.applyAtBookmark(menu.bookmark, { type: 'command', command })).toBe(true)
  const restored = controllerFixture(controller.getMarkdown())
  for (const root of [editor, restored.editor]) {
    expect(root.querySelectorAll('th')).toHaveLength(2)
    expect(root.querySelector('tr')?.textContent).toBe(command === 'deleteRow' ? 'cd' : '')
    expect(root.querySelectorAll('tr')).toHaveLength(command === 'deleteRow' ? 2 : 4)
  }
})

it('cuts the clicked cell contents when there is no text selection', () => {
  const { controller, editor, events } = controllerFixture(table)
  const menu = context(editor.querySelectorAll('td')[1]!, events)
  expect(menu.markdown).toBe('d')
  expect(controller.applyAtBookmark(menu.cellBookmark!, { type: 'cut' })).toBe(true)
  expect(editor.querySelectorAll('td')[1]?.textContent).toBe('')
  expect(editor.querySelectorAll('td')[0]?.textContent).toBe('c')
})

it.each(['wysiwyg', 'readonly'] as const)('captures the whole table as text in %s mode', mode => {
  const { editor, events } = controllerFixture(table.replace('| c |', '| [c](doc.md) |'), { mode })
  const text = 'A  B\n-  -\nc  d\ne  f'
  expect(context(editor.querySelectorAll('td')[1]!, events)).toMatchObject({ hit: 'table', tableText: text })
  expect(context(editor.querySelector('td a')!, events)).toMatchObject({ hit: 'link', tableText: text })
  expect(context(editor.querySelector('p')!, events).tableText).toBeUndefined()
})

it('restores the original size of a resized image', () => {
  const markdown = '![pic|221x140](a.png)'
  const { controller, editor, events } = controllerFixture(markdown)
  const image = editor.querySelector('.image-block img')!
  const menu = context(image, events)
  expect(menu.sizedImage).toBe(true)
  expect(controller.applyAtNodeTarget(menu.target!, { kind: 'image', width: null })).toBe(true)
  expect(controller.getMarkdown()).toBe('![pic](a.png)')
  expect(context(image, events).sizedImage).toBe(false)
  expect(controller.execCommand('undo')).toBe(true)
  expect(controller.getMarkdown()).toBe(markdown)
})

it('keeps external resources out of local actions', () => {
  const { editor, events } = controllerFixture('[docs](https://example.org/file.md)\n\n![pic](https://example.org/image.png)')
  expect(context(editor.querySelector('a')!, events).localMarkdown).toBe(false)
  expect(context(editor.querySelector('.image-block img')!, events).localImage).toBe(false)
})

it('rejects commands and node edits after switching documents', () => {
  const { controller, editor, events } = controllerFixture('a\n\n```js\n1\n```')
  const text = context(editor.querySelector('p')!, events)
  const code = context(editor.querySelector('pre')!, events)
  controller.loadDocument({ docVersion: 2, markdown: 'b\n\n```js\n2\n```', mode: 'wysiwyg' })
  expect(controller.applyAtBookmark(text.bookmark, { type: 'command', command: 'heading', payload: { level: 1 } })).toBe(false)
  expect(controller.performNodeAction(code.target!, 'delete')).toBe(false)
  expect(controller.getMarkdown()).toBe('b\n\n```js\n2\n```')
})

it('keeps a code selection separate from the whole block in read mode', () => {
  const { controller, editor, events } = controllerFixture('```sh\nx abc y\n```', { mode: 'readonly' })
  controller.editor.commands.setTextSelection({ from: 3, to: 6 })
  const menu = context(editor.querySelector('code')!, events)
  expect(menu).toMatchObject({ hit: 'codeBlock', text: 'x abc y', selectionText: 'abc' })
  expect(controller.performNodeAction(menu.target!, 'wrap')).toBe(true)
  expect(controller.performNodeAction(menu.target!, 'delete')).toBe(false)
})

it('keeps the cell for table actions on a link', () => {
  const { editor, events } = controllerFixture(table.replace('| c |', '| [c](doc.md) |'))
  const menu = context(editor.querySelector('td a')!, events)
  expect(menu).toMatchObject({ hit: 'link', href: 'doc.md' })
  expect(menu.cellBookmark).toBeDefined()
})
