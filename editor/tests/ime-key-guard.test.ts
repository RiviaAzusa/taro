import type { EditorView } from '@tiptap/pm/view'
import { expect, it, vi } from 'vitest'
import { controllerFixture } from './helpers.ts'

function keydown(key: string, keyCode: number, isComposing = false) {
  return new KeyboardEvent('keydown', { key, keyCode, isComposing, bubbles: true, cancelable: true })
}

function composition(view: EditorView, type: string, data = '') {
  view.dom.dispatchEvent(new CompositionEvent(type, { bubbles: true, data }))
}

function guardPrevents(view: EditorView, event: KeyboardEvent) {
  // Query the DOM handlers before ordinary keymaps handle the event.
  view.someProp('handleDOMEvents', handlers => handlers.keydown?.(view, event))
  return event.defaultPrevented
}

it.each([
  ['Enter', 229, false, false],
  ['Tab', 229, false, false],
  ['Enter', 13, true, true],
  ['Tab', 9, true, true],
  ['Enter', 13, false, false],
  ['Tab', 9, false, false],
  ['a', 229, false, false],
  [' ', 32, true, false],
  ['Escape', 27, true, false],
  ['Backspace', 229, false, false],
  ['Backspace', 229, true, false],
  ['Backspace', 8, false, false],
] as const)('输入法键位守卫处理 %s（keyCode %d，isComposing %s）', (key, keyCode, isComposing, prevented) => {
  const { controller } = controllerFixture('A paragraph')
  const { view } = controller.editor
  expect(guardPrevents(view, keydown(key, keyCode, isComposing))).toBe(prevented)
})

it.each([['Enter', 13], ['Tab', 9]] as const)('仅拦截紧随组字结束的 229 %s', (key, keyCode) => {
  const { controller } = controllerFixture('```\nni\n```')
  const { view } = controller.editor
  composition(view, 'compositionend', '你')
  expect(guardPrevents(view, keydown(key, 229))).toBe(true)
  expect(guardPrevents(view, keydown(key, keyCode))).toBe(false)
  expect(guardPrevents(view, keydown(key, 229))).toBe(false)
  composition(view, 'compositionend')
  expect(guardPrevents(view, keydown(' ', 229))).toBe(false)
  expect(guardPrevents(view, keydown(key, 229))).toBe(false)
})

it.each(['j', 'j k'])('清空组字 %s 时保留新段落，下一次普通退格合并段落', preedit => {
  const { controller } = controllerFixture('Previous')
  const { editor } = controller
  const { view } = editor
  view.focus()
  editor.commands.setTextSelection(9)
  expect(editor.commands.keyboardShortcut('Enter')).toBe(true)
  const start = view.state.selection.from
  const emptyLine = view.state.doc

  composition(view, 'compositionstart')
  view.dispatch(view.state.tr.insertText(preedit).setMeta('composition', 1))
  if (preedit === 'j k') {
    view.dispatch(view.state.tr.delete(start + 1, start + preedit.length).setMeta('composition', 1))
    const partialBackspace = keydown('Backspace', 229, true)
    expect(view.dom.dispatchEvent(partialBackspace)).toBe(true)
    expect(view.composing).toBe(true)
    expect(view.state.doc.lastChild?.textContent).toBe('j')
  }
  view.dispatch(view.state.tr.delete(start, start + 1).setMeta('composition', 1))
  composition(view, 'compositionend')
  expect(view.composing).toBe(false)
  expect(view.dom.dispatchEvent(keydown('Backspace', 229))).toBe(false)
  expect(view.state.doc.eq(emptyLine)).toBe(true)
  expect(view.state.selection.from).toBe(start)

  view.dom.dispatchEvent(keydown('Backspace', 8))
  expect(view.state.doc.childCount).toBe(1)
  expect(view.state.doc.textContent).toBe('Previous')
  expect(view.state.selection.from).toBe(9)
})

it.each([
  ['段首', 'Text', 0],
  ['段中', 'Text', 2],
  ['段尾', 'Text', 4],
  ['列表', '- Text', 0],
  ['引用', '> Text', 0],
  ['标题', '## Text', 0],
  ['代码块', '```\nText\n```', 0],
  ['表格单元格', '| Text |\n| --- |\n| Cell |', 0],
] as const)('%s取消组字后保留原内容与选区', (_name, markdown, offset) => {
  const { controller } = controllerFixture(markdown)
  const { editor } = controller
  const { view } = editor
  view.focus()
  const original = view.state.doc
  const position = view.state.selection.from + offset
  editor.commands.setTextSelection(position)

  composition(view, 'compositionstart')
  view.dispatch(view.state.tr.insertText('j').setMeta('composition', 1))
  view.dispatch(view.state.tr.delete(position, position + 1).setMeta('composition', 1))
  composition(view, 'compositionend')
  expect(view.dom.dispatchEvent(keydown('Backspace', 229))).toBe(false)
  expect(view.state.doc.eq(original)).toBe(true)
  expect(view.state.selection.from).toBe(position)
  expect(guardPrevents(view, keydown('Backspace', 229))).toBe(false)
})

it.each(['Escape', '鼠标'] as const)('%s取消组字后立即按普通退格仍能合并段落', method => {
  const { controller } = controllerFixture('Previous')
  const { editor } = controller
  const { view } = editor
  view.focus()
  editor.commands.setTextSelection(9)
  expect(editor.commands.keyboardShortcut('Enter')).toBe(true)
  const position = view.state.selection.from
  composition(view, 'compositionstart')
  view.dispatch(view.state.tr.insertText('j').setMeta('composition', 1))
  if (method === 'Escape') view.dom.dispatchEvent(keydown('Escape', 27, true))
  // The IME reports cancellation through compositionend, including when the candidate window receives the click.
  view.dispatch(view.state.tr.delete(position, position + 1).setMeta('composition', 1))
  composition(view, 'compositionend')
  view.dom.dispatchEvent(keydown('Backspace', 8))
  expect(view.state.doc.childCount).toBe(1)
  expect(view.state.doc.textContent).toBe('Previous')
  expect(view.state.selection.from).toBe(9)
  expect(guardPrevents(view, keydown('Backspace', 229))).toBe(false)
})

it('229 退格仅在空组字结束后的时限内且已退出组字时被拦截', () => {
  const { controller } = controllerFixture('Text')
  const { view } = controller.editor
  const now = vi.spyOn(performance, 'now').mockReturnValue(100)
  try {
    composition(view, 'compositionend', '你')
    expect(guardPrevents(view, keydown('Backspace', 229))).toBe(false)
    composition(view, 'compositionend')
    expect(guardPrevents(view, keydown('Backspace', 229, true))).toBe(false)
    composition(view, 'compositionend')
    composition(view, 'compositionstart')
    expect(view.composing).toBe(true)
    expect(guardPrevents(view, keydown('Backspace', 229))).toBe(false)
    composition(view, 'compositionend')
    composition(view, 'compositionupdate', 'j')
    expect(view.composing).toBe(true)
    expect(guardPrevents(view, keydown('Backspace', 229))).toBe(false)
    composition(view, 'compositionend')
    now.mockReturnValue(600)
    expect(guardPrevents(view, keydown('Backspace', 229))).toBe(false)
  } finally {
    now.mockRestore()
  }
})
