import { TextSelection } from '@tiptap/pm/state'
import { expect, it } from 'vitest'
import { controllerFixture } from './helpers.ts'

it.each([
  ['```txt\nni\n```', 'pre', 'code', 'codeBlock'],
  ['## ni', 'h2', 'h2', 'heading'],
  ['- ni', 'ul', 'li p', 'bulletList'],
  ['- [ ] ni', 'ul', 'li p', 'taskList'],
  ['> ni', 'blockquote', 'blockquote p', 'blockquote'],
])('组字退格清空 %s 时保留块结构', (markdown, containerSelector, textSelector, type) => {
  const { controller } = controllerFixture(`Previous\n\n${markdown}`)
  const { view } = controller.editor
  const container = view.dom.querySelector(containerSelector)!
  const text = view.dom.querySelector(textSelector)!.firstChild!
  const from = view.posAtDOM(text, 0)
  const { state } = view
  view.focus()
  view.dispatch(state.tr.setSelection(TextSelection.create(state.doc, from + 2)))
  view.dom.dispatchEvent(new CompositionEvent('compositionstart', { bubbles: true }))
  const event = new InputEvent('beforeinput', { inputType: 'deleteCompositionText', isComposing: true })
  Object.defineProperty(event, 'getTargetRanges', {
    value: () => [{ startContainer: text, endContainer: text, startOffset: 0, endOffset: 2 }],
  })
  view.dom.dispatchEvent(event)
  const block = view.state.doc.lastChild!
  container.remove()
  const end = view.state.doc.content.size
  view.dispatch(view.state.tr.delete(end - block.nodeSize, end).setMeta('composition', 1))
  expect(view.state.doc.lastChild?.type.name).toBe(type)
  expect(view.state.doc.textContent).toBe('Previous')
  view.dispatch(view.state.tr.insertText('你').setMeta('composition', 1))
  view.dom.dispatchEvent(new CompositionEvent('compositionend', { bubbles: true, data: '你' }))
  expect(view.state.doc.lastChild?.textContent).toBe('你')
  expect(view.state.doc.lastChild?.type.name).toBe(type)
})

it.each(['replace', 'detach'])('代码内容 DOM 被 %s 后重建为可编辑节点', async operation => {
  const { controller } = controllerFixture('```txt\nni\n```')
  const { view } = controller.editor
  const code = view.dom.querySelector('pre > code')!
  if (operation === 'replace') {
    const replacement = document.createElement('code')
    replacement.textContent = '你好'
    code.replaceWith(replacement)
  } else {
    code.remove()
  }
  await expect.poll(() => view.state.doc.firstChild?.textContent).toBe(operation === 'replace' ? '你好' : '')
  expect(view.dom.querySelector('pre > code')).not.toBe(code)
  expect(view.dom.querySelector('pre > code')).not.toBeNull()
  expect(view.state.doc.firstChild?.type.name).toBe('codeBlock')
  view.dispatch(view.state.tr.insertText('!'))
  expect(view.dom.querySelector('pre > code')?.textContent).toContain('!')
})

it('代码块重建会清除落在 code 外的文本，文档内容保持一致', async () => {
  const markdown = '```txt\nni\n```'
  const { controller } = controllerFixture(markdown)
  const { view } = controller.editor
  const pre = view.dom.querySelector('pre')!
  pre.append('越界文本')

  await expect.poll(() => view.dom.querySelector('pre')).not.toBe(pre)
  const rebuilt = view.dom.querySelector('pre')!
  expect([...rebuilt.childNodes].map(node => node.nodeName)).toEqual(['DIV', 'CODE'])
  expect(rebuilt.querySelector('code')?.textContent).toBe('ni')
  expect(controller.getMarkdown()).toBe(markdown)
  expect(controller.getState().dirty).toBe(false)
  view.dispatch(view.state.tr.insertText('!', 3))
  expect(rebuilt.querySelector('code')?.textContent).toBe('ni!')
  expect(controller.getMarkdown()).toBe('```txt\nni!\n```')
})

it.each(['s**df** *df* *?*', 's**df** *df* \\*?\\*'])('组字一次提交 %s 并作为单次撤销', async text => {
  const { controller } = controllerFixture('中')
  const { editor } = controller
  const { view } = editor
  view.focus()
  editor.commands.setTextSelection(2)
  view.dom.dispatchEvent(new CompositionEvent('compositionstart', { bubbles: true }))
  view.dispatch(view.state.tr.insertText(text).setMeta('composition', 1))
  expect(view.dom.querySelector('strong')).toBeNull()
  view.dom.dispatchEvent(new CompositionEvent('compositionend', { bubbles: true, data: text }))
  await expect.poll(() => controller.getState().isComposing).toBe(false)
  expect(view.dom.querySelector('strong')?.textContent).toBe('df')
  expect([...view.dom.querySelectorAll('em')].map(node => node.textContent)).toEqual(
    text.includes('\\') ? ['df'] : ['df', '?'])
  expect(controller.getMarkdown()).toBe('中' + text)
  expect(editor.commands.undo()).toBe(true)
  expect(controller.getMarkdown()).toBe('中')
  expect(editor.commands.redo()).toBe(true)
  expect(view.dom.querySelector('strong')?.textContent).toBe('df')
})

it('组字取消或选区切走后废弃待执行的转换', async () => {
  for (const cancel of [true, false]) {
    const { controller } = controllerFixture('First\n\nSecond')
    const { view } = controller.editor
    view.focus()
    view.dispatch(view.state.tr.setSelection(TextSelection.create(view.state.doc, 6)))
    view.dom.dispatchEvent(new CompositionEvent('compositionstart', { bubbles: true }))
    view.dispatch(view.state.tr.insertText(' *a*').setMeta('composition', 1))
    view.dom.dispatchEvent(new CompositionEvent('compositionend', { bubbles: true, data: cancel ? '' : '*a*' }))
    if (!cancel) view.dispatch(view.state.tr.setSelection(TextSelection.create(view.state.doc, view.state.doc.content.size - 1)))
    await expect.poll(() => controller.getState().isComposing).toBe(false)
    expect(view.dom.querySelector('em')).toBeNull()
  }
})
