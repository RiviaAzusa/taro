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
