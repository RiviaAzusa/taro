import { readFileSync } from 'node:fs'
import { resolve } from 'node:path'
import { expect, it } from 'vitest'
import { appendToLastTextblock, controllerFixture } from './helpers.ts'

const sample = readFileSync(resolve('tests/fixtures/issue-69.md'), 'utf8')

it('合并空行分隔的任务项，同时保留顶层代码、表格与磁盘原文', () => {
  const markdown = '\uFEFF' + sample.replaceAll('\n', '\r\n')
  const { controller, editor } = controllerFixture(markdown)
  const lists = editor.querySelectorAll('.tiptap > ul[data-type="taskList"]')
  expect(lists).toHaveLength(2)
  expect(Array.from(lists[0]!.children, li => li.getAttribute('data-checked'))).toEqual(['true', 'false', 'false'])
  expect(lists[0]!.nextElementSibling?.querySelector('code')?.textContent)
    .toBe('key: value\nnested:\n  - a\n  - b')
  expect(lists[1]!.previousElementSibling?.querySelector('table td:last-child')?.textContent)
    .toBe('需要缩进对齐')
  expect(controller.getState().dirty).toBe(false)
  expect(controller.getMarkdown()).toBe(markdown)
})

it.each([
  ['- [ ] ', '- [ ] ', [false]],
  ['- [x] ', '- [x] ', [true]],
  ['- [x] a\n- [ ] \n- [ ] c', '- [x] a\n- [ ] \n- [ ] c', [true, false, false]],
  ['- [ ]\n  - child', '- [ ] \n  - child', [false]],
] as const)('保留空正文任务项 %j', (markdown, serialized, checks) => {
  const { controller } = controllerFixture(markdown)
  const { doc } = controller.editor.state
  doc.check()
  expect(doc.childCount).toBe(1)
  const list = doc.child(0)
  expect(list.type.name).toBe('taskList')
  expect(list.content.content.map(item => item.attrs.checked)).toEqual(checks)
  expect(controller.getMarkdown()).toBe(markdown)
  expect(controller.editor.getMarkdown()).toBe(serialized)
  const reparsed = controllerFixture(serialized).controller
  expect(reparsed.editor.getJSON()).toEqual(controller.editor.getJSON())
})

it('复选框标记与后续正文之间需要空白', () => {
  const { controller } = controllerFixture('- [x]literal\n- [x]**bold**\n- \\[ ]\n- [ ] task')
  const { doc } = controller.editor.state
  doc.check()
  expect(doc.content.content.map(node => node.type.name)).toEqual(['bulletList', 'taskList'])
  expect(doc.child(0).content.content.map(item => item.textContent)).toEqual(['[x]literal', '[x]bold', '[ ]'])
})

it('局部编辑后将松散任务项之间的空行归一化', () => {
  const markdown = '- [ ] first\n\n- [x] second\n\nOutside.'
  const { controller } = controllerFixture(markdown)
  expect(controller.getMarkdown()).toBe(markdown)
  appendToLastTextblock(controller, ' Edited.')
  expect(controller.getState().dirty).toBe(true)
  expect(controller.getMarkdown()).toBe('- [ ] first\n- [x] second\n\nOutside. Edited.')
})

it('保留嵌套任务、段落、围栏代码、表格与相邻普通项目', () => {
  const markdown = [
    '- [x] parent',
    '  - [x] child',
    '',
    '  - [ ] **second child**',
    '',
    '  ```js',
    '    const example = "- [ ] inside code"',
    '  ```',
    '',
    '  | header |',
    '  | --- |',
    '  | cell |',
    '',
    '  Follow-up paragraph.',
    '',
    '- ordinary bullet',
    '- [ ] next task',
    '',
    'Outside the list.',
  ].join('\n')

  const { controller } = controllerFixture(markdown)
  const { doc } = controller.editor.state
  doc.check()
  expect(doc.content.content.map(node => node.type.name))
    .toEqual(['taskList', 'bulletList', 'taskList', 'paragraph'])
  const parent = doc.child(0).child(0)
  expect(parent.content.content.map(node => node.type.name))
    .toEqual(['paragraph', 'taskList', 'codeBlock', 'table', 'paragraph'])
  expect(parent.child(1).content.content.map(node => [node.attrs.checked, node.textContent]))
    .toEqual([[true, 'child'], [false, 'second child']])
  expect(parent.child(1).child(1).firstChild?.firstChild?.marks[0]?.type.name).toBe('bold')
  expect(parent.child(2).textContent).toBe('  const example = "- [ ] inside code"')
  expect(parent.child(3).child(1).textContent).toBe('cell')
  expect(parent.child(4).textContent).toBe('Follow-up paragraph.')
  expect(doc.child(1).textContent).toBe('ordinary bullet')
  expect(doc.child(3).textContent).toBe('Outside the list.')

  const reparsed = controllerFixture(controller.editor.getMarkdown()).controller
  expect(reparsed.editor.getJSON()).toEqual(controller.editor.getJSON())
  expect(controller.getState().dirty).toBe(false)
  expect(controller.getMarkdown()).toBe(markdown)
})
