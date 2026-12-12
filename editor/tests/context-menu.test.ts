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
  expect(menu).toMatchObject({ hit: 'link', href: 'notes.md', bookmark: { from: 7, to: 12 } })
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
  if (kind === 'image') expect(menu.src).toBe('a.png')
  if (kind === 'codeBlock') {
    expect(menu.language).toBe('ts')
    expect(controller.performNodeAction(menu.target!, 'wrap')).toBe(true)
    expect(context(editor.querySelector(selector)!, events).wrapping).toBe(true)
    expect(controller.getMarkdown()).toBe('first\n\n' + markdown)
  }
  expect(controller.performNodeAction(menu.target!, 'edit')).toBe(true)
  expect(events.at(-1)?.type).toBe(kind === 'codeBlock' ? 'codeLanguageClicked' :
    kind === 'image' ? 'imageSizeClicked' : 'mermaidEditClicked')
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
