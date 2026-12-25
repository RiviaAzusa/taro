import { expect, it } from 'vitest'
import { focusDocumentEnd } from '../src/end-of-document.ts'
import { controllerFixture } from './helpers.ts'
import { pasteContent } from '../src/paste.ts'

it.each(['', 'A', 'AB', 'AB\r\n\r\nC'])('正文每次回车插入一个换行 %j', markdown => {
  const { controller } = controllerFixture(markdown)
  const { editor } = controller
  const pos = markdown ? 1 : 0
  editor.commands.setTextSelection(pos + 1)
  const lf = markdown.includes('\r') ? '\r\n' : '\n'
  for (let i = 1; i <= 10; i++) {
    editor.commands.keyboardShortcut('Enter')
    expect(controller.getMarkdown()).toBe(markdown.slice(0, pos) + lf.repeat(i) + markdown.slice(pos))
  }
})

it.each([true, false])('粘贴保留正文行数 literal=%s', literal => {
  const { controller } = controllerFixture('')
  const text = '111\n22\n\nsdfdsf\n\n\nend'
  pasteContent(controller.editor, { text, literal })
  expect(controller.getMarkdown()).toBe(text)
})

it('重开后逐行退格、撤销和重做', () => {
  const { controller } = controllerFixture('')
  for (let n = 2; n <= 10; n++) {
    const markdown = 'A' + '\n'.repeat(n) + 'B'
    controller.loadDocument({ markdown, docVersion: n, mode: 'wysiwyg' })
    const { editor } = controller
    editor.commands.setTextSelection(editor.state.doc.content.size - 2)
    editor.commands.keyboardShortcut('Backspace')
    const result = 'A' + '\n'.repeat(n - 1) + 'B'
    expect(controller.getMarkdown()).toBe(result)
    editor.commands.undo()
    expect(controller.getMarkdown()).toBe(markdown)
    editor.commands.redo()
    expect(controller.getMarkdown()).toBe(result)
  }
})

it.each(['A\n', '\n', '\n\n', '\n\n\n', '\nA\n\n\n', 'A\n\n\n\n\nB'])('粘贴边界换行 %j', text => {
  const { controller } = controllerFixture('')
  pasteContent(controller.editor, { text })
  expect(controller.getMarkdown()).toBe(text)
})

it('富文本粘贴按剪贴板换行分隔段落，保留格式', () => {
  const { controller } = controllerFixture('')
  pasteContent(controller.editor, {
    text: '111\n22\n\nsdfdsf\n\n\nend',
    html: '<p><b>111</b></p><div>22</div><p><br></p><p>sdfdsf</p><p>end</p>',
  })
  expect(controller.getMarkdown()).toBe('**111**\n22\n\nsdfdsf\n\n\nend')
})

it('正文换行后普通星号不会与下一行的加粗标记配对', () => {
  const { controller } = controllerFixture('2*3')
  const { editor } = controller
  editor.commands.setTextSelection(4)
  editor.commands.keyboardShortcut('Enter')
  pasteContent(editor, { text: '**bold**' })
  expect(controller.getMarkdown()).toBe('2\\*3\n**bold**')
})

it.each(['', 'A', 'AB'])('连续回车后保存重开并在原位续写 %j', text => {
  const { controller } = controllerFixture('')
  for (let i = 1; i <= 10; i++) {
    const markdown = text.slice(0, 1) + '\n'.repeat(i) + text.slice(1)
    controller.loadDocument({ docVersion: i + 1, mode: 'wysiwyg', markdown })
    expect(controller.getState().mode).toBe('wysiwyg')
    const { editor } = controller
    const end = editor.state.doc.content.size - 1 - text.slice(1).length
    editor.view.dispatch(editor.state.tr.insertText('!', end))
    expect(controller.getMarkdown()).toBe(text.slice(0, 1) + '\n'.repeat(i) + '!' + text.slice(1))
  }
})

it('连续退格每次只删除一行', () => {
  const { controller } = controllerFixture('A' + '\n'.repeat(9) + 'B')
  const { editor } = controller
  editor.commands.setTextSelection(editor.state.doc.content.size - 2)
  for (let i = 8; i >= 0; i--) {
    expect(editor.commands.keyboardShortcut('Backspace')).toBe(true)
    expect(controller.getMarkdown()).toBe('A' + '\n'.repeat(i) + 'B')
  }
})

it('连续 Delete 每次只删除一行', () => {
  const { controller } = controllerFixture('A\n\n\nB')
  const { editor } = controller
  editor.commands.setTextSelection(2)
  for (let i = 2; i >= 0; i--) {
    expect(editor.commands.keyboardShortcut('Delete')).toBe(true)
    expect(controller.getMarkdown()).toBe('A' + '\n'.repeat(i) + 'B')
  }
})

it('正文单换行与空行在编辑器中逐行建模，支持空行直接编辑', () => {
  const { controller } = controllerFixture('111\n22\n\nsdfdsf')
  const { editor } = controller
  expect(editor.state.doc.content.content.map(node => node.textContent)).toEqual(['111', '22', '', 'sdfdsf'])
  expect(controller.getMarkdown()).toBe('111\n22\n\nsdfdsf')
  const emptyPos = editor.state.doc.child(0).nodeSize + editor.state.doc.child(1).nodeSize + 1
  editor.view.dispatch(editor.state.tr.insertText('mid', emptyPos))
  expect(controller.getMarkdown()).toBe('111\n22\nmid\nsdfdsf')
})

it.each([
  ['**bold\nline**', 1],
  ['[link\ntext](https://example.com)', 1],
  ['**bold**\n**line**', 2],
])('跨行行内格式保留在同段，独立行内格式拆行 %j', (markdown, expectedParagraphs) => {
  const { controller } = controllerFixture(markdown)
  expect(controller.editor.state.doc.childCount).toBe(expectedParagraphs)
  expect(controller.getMarkdown()).toBe(markdown)
})

it('引用块内连续空行与表格嵌套不会降级源码模式，模式切换正常', () => {
  const markdown = [
    '> **引用里的表格：**',
    '>',
    '>',
    '> | **列 A** | **列 B** |',
    '> | :--- | ---: |',
    '> | `code` | **42** |',
    '>',
    '>',
    '> **引用结束。**',
  ].join('\n')
  const { controller } = controllerFixture(markdown)
  expect(controller.getState().mode).toBe('wysiwyg')
  expect(controller.getMarkdown()).toBe(markdown)
  expect(controller.setMode('readonly').mode).toBe('readonly')
  expect(controller.setMode('source').mode).toBe('source')
  expect(controller.setMode('wysiwyg').mode).toBe('wysiwyg')
  expect(controller.getMarkdown()).toBe(markdown)
})

it.each([
  ['# H', '# H\n\nQ'],
  ['# H\n', '# H\n\nQ'],
  ['A\n\n# H', 'A\n\n# H\n\nQ'],
  ['![img](a.png)', '![img](a.png)\n\nQ'],
  ['```js\nx\n```', '```js\nx\n```\n\nQ'],
])('非正文块后通过虚拟文末输入只插入一个标准块分隔 %j', (markdown, expected) => {
  const { controller } = controllerFixture(markdown)
  const { view } = controller.editor
  focusDocumentEnd(view, true)
  view.someProp('handleTextInput', fn => fn(view, view.state.selection.from, view.state.selection.to, 'Q', () => view.state.tr))
  expect(controller.getMarkdown()).toBe(expected)
  const doc = controller.editor.getJSON()
  controller.loadDocument({ markdown: expected, docVersion: 2, mode: 'wysiwyg' })
  expect(controller.editor.getJSON()).toEqual(doc)
})

it('非正文块文末新增空段只写入对应换行数', () => {
  for (const markdown of ['# H', '# H\n']) {
    const { controller } = controllerFixture(markdown)
    const { view } = controller.editor
    focusDocumentEnd(view, true)
    view.someProp('handleKeyDown', fn => fn(view, new KeyboardEvent('keydown', { key: 'Enter' })))
    expect(controller.getMarkdown()).toBe('# H\n\n')
    const doc = controller.editor.getJSON()
    controller.loadDocument({ markdown: '# H\n\n', docVersion: 2, mode: 'wysiwyg' })
    expect(controller.editor.getJSON()).toEqual(doc)
  }
})

it('引用定义夹在两段之间时，填入唯一空行不移动未编辑前文且重开行数一致', () => {
  const { controller } = controllerFixture('A\n\n[ref]: /url\n\nB')
  const { editor } = controller
  expect(editor.state.doc.content.content.map(node => node.textContent)).toEqual(['A', '', 'B'])
  const pos = editor.state.doc.child(0).nodeSize + 1
  editor.view.dispatch(editor.state.tr.insertText('Q', pos))
  const saved = controller.getMarkdown()
  expect(saved).toBe('A\nQ\nB\n\n[ref]: /url')
  const doc = editor.getJSON()
  controller.loadDocument({ markdown: saved, docVersion: 2, mode: 'wysiwyg' })
  expect(editor.getJSON()).toEqual(doc)
})

it('引用定义两侧存在多个空行时，填入任一空行均保留定义位置与精确空行数', () => {
  const markdown = 'A\n\n[ref]: /url\n\n\nB'
  {
    const { controller } = controllerFixture(markdown)
    const { editor } = controller
    expect(editor.state.doc.content.content.map(node => node.textContent)).toEqual(['A', '', '', 'B'])
    const firstEmpty = editor.state.doc.child(0).nodeSize + 1
    editor.view.dispatch(editor.state.tr.insertText('Q', firstEmpty))
    const saved = controller.getMarkdown()
    expect(saved).toBe('A\nQ\n\n[ref]: /url\n\nB')
    const doc = editor.getJSON()
    controller.loadDocument({ markdown: saved, docVersion: 2, mode: 'wysiwyg' })
    expect(editor.getJSON()).toEqual(doc)
  }
  {
    const { controller } = controllerFixture(markdown)
    const { editor } = controller
    const secondEmpty = editor.state.doc.child(0).nodeSize + editor.state.doc.child(1).nodeSize + 1
    editor.view.dispatch(editor.state.tr.insertText('Q', secondEmpty))
    const saved = controller.getMarkdown()
    expect(saved).toBe('A\n\n[ref]: /url\n\nQ\nB')
    const doc = editor.getJSON()
    controller.loadDocument({ markdown: saved, docVersion: 2, mode: 'wysiwyg' })
    expect(editor.getJSON()).toEqual(doc)
  }
})
