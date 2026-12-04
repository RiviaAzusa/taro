import { NodeSelection, Selection, TextSelection } from '@tiptap/pm/state'
import { expect, it } from 'vitest'
import { controllerFixture } from './helpers.ts'

it.each(['`sd`', '[sd](https://example.com)', '**sd**', '*sd*', '~~sd~~'])('段末 %s 的第一个右方向键仅退出标记', markdown => {
  const { controller } = controllerFixture(markdown)
  const { view } = controller.editor
  view.dispatch(view.state.tr.setSelection(Selection.atEnd(view.state.doc)))
  const before = view.state
  const right = () => view.someProp('handleKeyDown', handler => handler(view, new KeyboardEvent('keydown', {
    key: 'ArrowRight',
  })))
  expect(right()).toBe(true)
  expect(view.state.storedMarks).toEqual([])
  expect(view.state.selection.eq(before.selection)).toBe(true)
  expect(view.state.doc).toBe(before.doc)
  expect(right()).toBeFalsy()
  expect(controller.getState().dirty).toBe(false)
})

it('行内代码后有普通文本时清除待续标记并放行右方向键', () => {
  const { controller } = controllerFixture('`sd` tail')
  const { view } = controller.editor
  const code = view.state.schema.marks.code!
  view.dispatch(view.state.tr.setSelection(TextSelection.create(view.state.doc, 3)).addStoredMark(code.create()))
  const before = view.state
  expect(view.someProp('handleKeyDown', handler => handler(view, new KeyboardEvent('keydown', {
    key: 'ArrowRight',
  })))).toBeFalsy()
  expect(view.state.storedMarks ?? []).toEqual([])
  expect(view.state.doc).toBe(before.doc)
})

it.each(['***** ', '*** ', '---- ', '___ '])('键入 %s 生成分割线', text => {
  const { controller } = controllerFixture('')
  const { view } = controller.editor
  expect(view.someProp('handleTextInput', handler => handler(view, 1, 1, text, () => view.state.tr))).toBe(true)
  expect(view.state.doc.firstChild?.type.name).toBe('horizontalRule')
})

it.each([
  ['**bold**', '**bold**', 'bold'], ['**中文**', '**中文**', 'bold'],
  ['文字**加粗**', '**加粗**', 'bold'], ['文字*斜体*', '*斜体*', 'italic'],
])('键入 %s 应用 %s 对应的标记', (text, syntax, mark) => {
  const prefix = text.slice(0, -syntax.length)
  const { controller } = controllerFixture(prefix)
  const { view } = controller.editor
  const pos = prefix.length + 1
  expect(view.someProp('handleTextInput', handler => handler(view, pos, pos, syntax, () => view.state.tr))).toBe(true)
  expect(view.state.doc.textContent).toBe(text.replace(/\*/g, ''))
  expect(view.state.doc.firstChild?.lastChild?.marks.map(item => item.type.name)).toEqual([mark])
})

it('图片是可拖动的行内原子节点，节点选区不带遮挡层', () => {
  const { controller, editor } = controllerFixture('![alt](./image.png "Title")')
  const { view } = controller.editor
  const wrapper = editor.querySelector<HTMLSpanElement>('.image-block')!
  const image = wrapper.querySelector('img')!
  expect(wrapper.draggable).toBe(true)
  expect(wrapper.querySelector('.image-mask')).toBeNull()
  expect(wrapper.querySelectorAll(':scope > img')).toHaveLength(1)
  expect(image.draggable).toBe(false)
  expect(wrapper.classList.contains('ProseMirror-selectednode')).toBe(false)
  expect(view.state.doc.nodeAt(1)?.isInline).toBe(true)
  expect(view.state.doc.nodeAt(1)?.isAtom).toBe(true)
  view.dispatch(view.state.tr.setSelection(NodeSelection.create(view.state.doc, 1)))
  expect(wrapper.classList.contains('ProseMirror-selectednode')).toBe(true)
  controller.setAssetBaseUrl('md-asset:///moved/')
  expect(image.getAttribute('src')).toBe('./image.png')
  expect(image.srcset).toBe('md-asset:///moved/image.png')
  expect(controller.getMarkdown()).toBe('![alt](./image.png "Title")')
  view.dispatch(view.state.tr.setSelection(Selection.atEnd(view.state.doc)))
  expect(wrapper.classList.contains('ProseMirror-selectednode')).toBe(false)
  expect(wrapper.draggable).toBe(true)
})

it('标题级别 0 将标题改为正文', () => {
  const { controller } = controllerFixture('## 标题')
  expect(controller.execCommand('heading', { level: 0 })).toBe(true)
  expect(controller.editor.state.doc.firstChild?.type.name).toBe('paragraph')
  expect(controller.getMarkdown()).toBe('标题')
})

it('代码块首空行每次退格删除一个 LF，保留围栏、语言与光标', () => {
  const markdown = '~~~~txt\n\n\nx\n~~~~'
  const { controller } = controllerFixture(markdown)
  const { editor } = controller
  const { view } = editor
  editor.commands.setTextSelection(1)
  const attrs = view.state.doc.firstChild!.attrs
  const backspace = () => view.someProp('handleKeyDown', handler => handler(view, new KeyboardEvent('keydown', {
    key: 'Backspace',
  })))
  for (const text of ['\nx', 'x', 'x']) {
    expect(backspace()).toBe(true)
    expect(view.state.doc.firstChild?.textContent).toBe(text)
    expect(view.state.doc.firstChild?.attrs).toEqual(attrs)
    expect(view.state.selection.head).toBe(1)
  }
  expect(editor.commands.undo()).toBe(true)
  expect(view.state.doc.firstChild?.textContent).toBe('\nx')
  expect(editor.commands.redo()).toBe(true)
  expect(view.state.doc.firstChild?.textContent).toBe('x')
  expect(controller.getMarkdown()).toBe('~~~~txt\nx\n~~~~')
})

it('最后一枚 LF 退格后保留空代码块，再次退格才转为段落', () => {
  const { controller } = controllerFixture('```txt\n\n\n```')
  const { view } = controller.editor
  controller.editor.commands.setTextSelection(1)
  const backspace = () => view.someProp('handleKeyDown', handler => handler(view, new KeyboardEvent('keydown', {
    key: 'Backspace',
  })))
  expect(view.state.doc.firstChild?.textContent).toBe('\n')
  expect(backspace()).toBe(true)
  expect(view.state.doc.firstChild?.type.name).toBe('codeBlock')
  expect(view.state.doc.firstChild?.textContent).toBe('')
  expect(backspace()).toBe(true)
  expect(view.state.doc.firstChild?.type.name).toBe('paragraph')
  expect(controller.editor.commands.undo()).toBe(true)
  expect(view.state.doc.firstChild?.type.name).toBe('codeBlock')
  expect(view.state.doc.firstChild?.textContent).toBe('')
})
