import { expect, it } from 'vitest'
import { controllerFixture } from './helpers.ts'

it('新建表格的表头和正文单元格都以可编辑段落填充', () => {
  const { controller, editor } = controllerFixture('')
  expect(controller.execCommand('insertTable', { rows: 2, columns: 2 })).toBe(true)

  const { doc } = controller.editor.state
  const cells: { type: string; blocks: string[]; position: number }[] = []
  doc.descendants((node, pos) => {
    if (node.type.name === 'tableHeader' || node.type.name === 'tableCell') {
      cells.push({
        type: node.type.name,
        blocks: node.content.content.map(block => block.type.name),
        position: pos + 2,
      })
    }
  })
  expect(cells.map(({ type, blocks }) => [type, blocks])).toEqual([
    ['tableHeader', ['paragraph']],
    ['tableHeader', ['paragraph']],
    ['tableCell', ['paragraph']],
    ['tableCell', ['paragraph']],
  ])

  const values = ['Key', 'Qty', 'Tea', '2']
  const transaction = controller.editor.state.tr
  cells.forEach(({ position }, index) => {
    transaction.insertText(values[index]!, transaction.mapping.map(position))
  })
  controller.editor.view.dispatch(transaction)
  expect(Array.from(editor.querySelectorAll('th, td'), cell => cell.textContent)).toEqual(values)
  expect(controller.getMarkdown().trim()).toBe('| Key | Qty |\n| --- | --- |\n| Tea | 2   |')
})

it('加载已有 GFM 表格后仍可编辑并保留对齐和单元格格式', () => {
  const markdown = '| Key   | Qty |\n| :----- | ---: |\n| **A** | 1   |'
  const { controller, editor } = controllerFixture(markdown)
  expect(editor.querySelector('td strong')?.textContent).toBe('A')
  expect(controller.getMarkdown()).toBe(markdown)

  const { state, view } = controller.editor
  state.doc.descendants((node, pos) => {
    if (node.type.name === 'tableCell' && node.textContent === '1') {
      view.dispatch(state.tr.insertText('2', pos + 2, pos + 3))
    }
  })
  const editedMarkdown = controller.getMarkdown().trim()
  expect(editedMarkdown).toBe(markdown.replace('| 1   |', '| 2   |'))

  const { controller: reopened } = controllerFixture(editedMarkdown)
  expect(reopened.editor.getJSON()).toEqual(controller.editor.getJSON())
})
