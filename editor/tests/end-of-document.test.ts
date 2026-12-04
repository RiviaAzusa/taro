import { undoDepth } from '@tiptap/pm/history'
import { Selection, TextSelection } from '@tiptap/pm/state'
import { expect, it } from 'vitest'
import { focusDocumentEnd } from '../src/end-of-document.ts'
import { appendToLastTextblock, controllerFixture } from './helpers.ts'

const markdown = '\uFEFFOriginal paragraph\r\n\r\n---\r\n'

it('虚拟文末选区参与映射与 JSON 往返，点击保持原始字节', () => {
  const { controller } = controllerFixture(markdown)
  const { view } = controller.editor
  focusDocumentEnd(view)

  const { doc, selection } = view.state
  expect(selection.empty).toBe(true)
  expect(selection.head).toBe(doc.content.size)
  expect(Selection.fromJSON(doc, selection.toJSON()).eq(selection)).toBe(true)
  expect(Selection.atEnd(doc).eq(selection)).toBe(false)
  expect(view.dom.querySelector('.taro-end-caret')?.contains(document.getSelection()!.anchorNode)).toBe(true)
  expect(controller.getMarkdown()).toBe(markdown)
  expect(controller.getState().dirty).toBe(false)
  expect(undoDepth(view.state)).toBe(0)

  const edited = view.state.tr.insertText('New ', 1)
  expect(edited.selection.head).toBe(edited.doc.content.size)
  expect(edited.selection.toJSON()).toEqual(selection.toJSON())

  const appended = view.state.tr.insert(doc.content.size, view.state.schema.nodes.paragraph!.create())
  expect(appended.selection.eq(Selection.near(appended.doc.resolve(doc.content.size), -1))).toBe(true)
})

it.each([
  ['Last paragraph', 'paragraph'],
  ['## Last heading', 'heading'],
  ['```txt\nLast code\n```', 'codeBlock'],
  ['- Last list item', 'paragraph'],
  ['> Last quote', 'paragraph'],
])('点击 %s 下方将选区放在末尾文本块', (markdown, type) => {
  const { controller } = controllerFixture(markdown)
  const { view } = controller.editor
  focusDocumentEnd(view)
  const { selection } = view.state
  expect(selection).toBeInstanceOf(TextSelection)
  expect(selection.$head.parent.type.name).toBe(type)
  expect(selection.$head.parentOffset).toBe(selection.$head.parent.content.size)
  expect(view.dom.querySelector('.taro-end-caret')).toBeNull()
  const blocks = view.state.doc.childCount
  view.dispatch(view.state.tr.insertText('!'))
  expect(view.state.doc.childCount).toBe(blocks)
  expect(view.state.doc.textContent).toMatch(/!$/)
})

it('文末已有空段落时复用文本选区', () => {
  const { controller } = controllerFixture('')
  const { view } = controller.editor
  focusDocumentEnd(view)
  expect(view.state.selection).toBeInstanceOf(TextSelection)
  expect(view.state.selection.head).toBe(1)
  expect(view.dom.querySelector('.taro-end-caret')).toBeNull()
  expect(controller.getState().dirty).toBe(false)
})

it.each([
  ['insertText', 'A'],
  ['insertReplacementText', '你好'],
  ['insertFromDictation', 'Hello'],
  ['insertFromYank', '🪴'],
])('%s 写入真实段落，与前一次编辑分开撤销', (inputType, data) => {
  const { controller } = controllerFixture(markdown)
  const { view } = controller.editor
  appendToLastTextblock(controller, '!')
  const previousEdit = controller.getMarkdown()
  focusDocumentEnd(view)

  const event = new InputEvent('beforeinput', { inputType, data, bubbles: true, cancelable: true })
  view.dom.dispatchEvent(event)
  expect(event.defaultPrevented).toBe(true)
  expect(view.state.doc.lastChild?.textContent).toBe(data)
  expect(view.dom.querySelector('.taro-end-caret')).toBeNull()
  expect(undoDepth(view.state)).toBe(2)
  expect(controller.execCommand('undo')).toBe(true)
  expect(controller.getMarkdown()).toBe(previousEdit)
  expect(controller.execCommand('undo')).toBe(true)
  expect(controller.getMarkdown()).toBe(markdown)
  expect(controller.getState().dirty).toBe(false)
})

it('取消虚拟空行的组字后恢复光标和原始字节，撤销历史为空', async () => {
  const { controller } = controllerFixture(markdown)
  const { view } = controller.editor
  focusDocumentEnd(view)
  const virtualEnd = view.state.selection
  const composingDuringInsertion: boolean[] = []
  controller.editor.on('update', () => composingDuringInsertion.push(view.composing))

  view.dom.dispatchEvent(new CompositionEvent('compositionstart', { bubbles: true }))
  expect(composingDuringInsertion).toEqual([false])
  expect(view.composing).toBe(true)
  expect(view.state.selection).toBeInstanceOf(TextSelection)
  expect(view.state.selection.$head.parent).toBe(view.state.doc.lastChild)

  const position = view.state.selection.from
  view.dispatch(view.state.tr.insertText('ni').setMeta('composition', 1))
  view.dispatch(view.state.tr.delete(position, position + 2).setMeta('composition', 1))
  view.dom.dispatchEvent(new CompositionEvent('compositionend', { bubbles: true, data: '' }))

  await expect.poll(() => controller.getState().isComposing).toBe(false)
  expect(view.state.selection.eq(virtualEnd)).toBe(true)
  expect(view.dom.querySelector('.taro-end-caret')?.contains(document.getSelection()!.anchorNode)).toBe(true)
  expect(controller.getMarkdown()).toBe(markdown)
  expect(controller.getState().dirty).toBe(false)
  expect(undoDepth(view.state)).toBe(0)
})

it('虚拟空行提交组字时一次撤销整个新段落，可重做', async () => {
  const { controller } = controllerFixture(markdown)
  const { view } = controller.editor
  focusDocumentEnd(view)
  view.dom.dispatchEvent(new CompositionEvent('compositionstart', { bubbles: true }))
  view.dispatch(view.state.tr.insertText('你').setMeta('composition', 1))
  view.dom.dispatchEvent(new CompositionEvent('compositionend', { bubbles: true, data: '你' }))

  await expect.poll(() => controller.getState().isComposing).toBe(false)
  expect(view.state.doc.lastChild?.textContent).toBe('你')
  expect(undoDepth(view.state)).toBe(1)
  expect(controller.execCommand('undo')).toBe(true)
  expect(controller.getMarkdown()).toBe(markdown)
  expect(controller.getState().dirty).toBe(false)
  expect(controller.execCommand('redo')).toBe(true)
  expect(view.state.doc.lastChild?.textContent).toBe('你')
})

const longSource = Array.from({ length: 40 }, (_, index) => `Line ${index}`).join('\n')

it('源码模式从文本区拖选出界后保留选区、光标与视口', () => {
  const { controller, source } = controllerFixture(longSource, { mode: 'source' })
  source.setSelectionRange(0, 40)
  source.scrollTop = 120
  source.dispatchEvent(new MouseEvent('pointerdown', { bubbles: true }))
  document.body.dispatchEvent(new MouseEvent('click', { bubbles: true, detail: 1 }))
  expect(source.selectionStart).toBe(0)
  expect(source.selectionEnd).toBe(40)
  expect(source.scrollTop).toBe(120)
  expect(controller.getMarkdown()).toBe(longSource)
})

it('拖选被 pointercancel 打断后不再拦截后续点击', () => {
  const { source } = controllerFixture(longSource, { mode: 'source' })
  source.dispatchEvent(new MouseEvent('pointerdown', { bubbles: true }))
  document.body.dispatchEvent(new Event('pointercancel', { bubbles: true }))
  document.body.dispatchEvent(new MouseEvent('click', { bubbles: true, detail: 1 }))
  expect(document.activeElement).toBe(source)
})

it('源码模式点击文本区外空白聚焦输入框而不移动光标', () => {
  const { controller, source } = controllerFixture(longSource, { mode: 'source' })
  source.setSelectionRange(12, 12)
  document.body.dispatchEvent(new MouseEvent('pointerdown', { bubbles: true }))
  document.body.dispatchEvent(new MouseEvent('click', { bubbles: true, detail: 1 }))
  expect(document.activeElement).toBe(source)
  expect(source.selectionStart).toBe(12)
  expect(controller.getState().dirty).toBe(false)
})

it('虚拟文末一次输入标题和行内标记可立即撤回规则', () => {
  const { controller } = controllerFixture(markdown)
  const { view } = controller.editor
  focusDocumentEnd(view)
  const { from, to } = view.state.selection
  expect(view.someProp('handleTextInput', handler =>
    handler(view, from, to, '## **Title**', () => view.state.tr))).toBe(true)
  expect(view.state.doc.lastChild?.type.name).toBe('heading')
  expect(view.dom.querySelector('h2 strong')?.textContent).toBe('Title')
  expect(undoDepth(view.state)).toBe(1)
  expect(view.someProp('handleKeyDown', handler =>
    handler(view, new KeyboardEvent('keydown', { key: 'Backspace' })))).toBe(true)
  expect(view.state.doc.lastChild?.type.name).toBe('paragraph')
  expect(view.state.doc.lastChild?.textContent).toBe('## **Title**')
})
