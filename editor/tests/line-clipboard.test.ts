import { expect, it } from 'vitest'
import { currentBlock, lineAt } from '../src/clipboard.ts'
import { controllerFixture } from './helpers.ts'

it('源码按逻辑行剪切，末行不把前一个换行符复制到行首', () => {
  expect(lineAt('abc\ndef', 3)).toEqual({ from: 0, to: 4, text: 'abc\n' })
  expect(lineAt('abc\ndef', 4)).toEqual({ from: 3, to: 7, text: 'def' })
  expect(lineAt('abc\n', 4)).toEqual({ from: 3, to: 4, text: '\n' })
})

it('代码块只剪切当前行，保留围栏', () => {
  const { controller } = controllerFixture('```ts\nfirst\nlast\n```')
  const editor = controller.editor
  const line = currentBlock(editor, 8)!
  expect(line.text).toBe('last')
  editor.view.dispatch(editor.state.tr.deleteRange(line.from, line.to))
  expect(controller.getMarkdown()).toBe('```ts\nfirst\n```')
})

it('复制任务项时包含嵌套内容和勾选状态', () => {
  const { controller } = controllerFixture('- [x] parent\n  - [ ] child\n- [ ] sibling')
  const { editor } = controller
  const item = currentBlock(editor, 3)!
  expect(item.text).toMatch(/^- \[x\] parent\n +- \[ \] child$/)
  expect(currentBlock(editor, item.from + 2)).toEqual(item)
})

it('表格、非空选区和剪贴板写入失败时不剪切整块', () => {
  const { controller } = controllerFixture('| a | b |\n| --- | --- |\n| c | d |\n\ntext')
  const editor = controller.editor
  expect(currentBlock(editor, 4)).toBeUndefined()
  const end = editor.state.doc.content.size - 1
  editor.commands.setTextSelection({ from: end - 2, to: end })
  expect(currentBlock(editor)).toBeUndefined()
  editor.commands.setTextSelection(end)
  const doc = editor.state.doc
  editor.view.dom.dispatchEvent(new KeyboardEvent('keydown', { key: 'x', metaKey: true, bubbles: true, cancelable: true }))
  expect(editor.state.doc).toBe(doc)
})
