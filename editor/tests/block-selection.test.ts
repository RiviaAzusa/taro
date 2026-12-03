import { NodeSelection, TextSelection } from '@tiptap/pm/state'
import { expect, it } from 'vitest'
import { controllerFixture } from './helpers.ts'

const markdown = 'Above\n\n---\n\nBelow'

function divider(editor: HTMLElement): HTMLElement {
  return editor.querySelector<HTMLElement>('hr')!
}

it('文本选区跨过分隔线时标记该块，收起选区后撤销标记', () => {
  const { controller, editor } = controllerFixture(markdown)
  const { view } = controller.editor
  const hr = divider(editor)
  expect(hr.classList.contains('taro-selected-block')).toBe(false)

  const { doc } = view.state
  view.dispatch(view.state.tr.setSelection(TextSelection.create(doc, 2, doc.content.size - 2)))
  expect(hr.classList.contains('taro-selected-block')).toBe(true)
  expect(hr.classList.contains('ProseMirror-selectednode')).toBe(false)

  view.dispatch(view.state.tr.setSelection(TextSelection.create(doc, 2, 2)))
  expect(hr.classList.contains('taro-selected-block')).toBe(false)
  expect(controller.getMarkdown()).toBe(markdown)
  expect(controller.getState().dirty).toBe(false)
})

it('只选中分隔线一侧的段落时不标记分隔线', () => {
  const { controller, editor } = controllerFixture(markdown)
  const { view } = controller.editor
  const hr = divider(editor)
  view.dispatch(view.state.tr.setSelection(TextSelection.create(view.state.doc, 1, 6)))
  expect(hr.classList.contains('taro-selected-block')).toBe(false)
})

it('选中分隔线后删除会移除该块并可撤销', () => {
  const { controller, editor } = controllerFixture(markdown)
  const { view } = controller.editor
  view.dispatch(view.state.tr.setSelection(NodeSelection.create(view.state.doc, 7)))
  expect((view.state.selection as NodeSelection).node.type.name).toBe('horizontalRule')

  const remove = () => view.someProp('handleKeyDown', handler =>
    handler(view, new KeyboardEvent('keydown', { key: 'Delete' })))
  expect(remove()).toBe(true)
  expect(editor.querySelector('hr')).toBeNull()
  expect(controller.getMarkdown()).toBe('Above\n\nBelow')

  expect(controller.execCommand('undo')).toBe(true)
  expect(editor.querySelector('hr')).not.toBeNull()
  expect(controller.getMarkdown()).toBe(markdown)
  expect(controller.getState().dirty).toBe(false)
})
