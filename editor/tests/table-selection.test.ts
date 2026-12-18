import { TextSelection } from '@tiptap/pm/state'
import { CellSelection, TableMap } from '@tiptap/pm/tables'
import { expect, it } from 'vitest'
import { controllerFixture } from './helpers.ts'

const markdown = '# Heading\n\nIntro\n\n| Alpha | Beta |\n| --- | --- |\n| Gamma | Delta |\n| | Epsilon |\n\nAfter'

for (const mode of ['readonly', 'wysiwyg'] as const) {
  it(`${mode}: 跨表格选区在每个文本端点保持锚点和方向`, () => {
    const { controller } = controllerFixture(markdown, { mode })
    const { view } = controller.editor
    const doc = view.state.doc
    const positions: number[] = []
    doc.descendants((node, pos) => {
      if (node.isTextblock) for (let i = 0; i <= node.content.size; i++) positions.push(pos + 1 + i)
    })
    for (const anchor of positions) for (const head of positions) {
      view.dispatch(view.state.tr.setSelection(TextSelection.create(doc, anchor, head)))
      expect(view.state.selection.toJSON()).toEqual({ type: 'text', anchor, head })
    }
    expect(controller.getMarkdown()).toBe(markdown)
    expect(controller.getState().dirty).toBe(false)
  })
}

it('完整单元格高亮与文本范围一致，部分单元格不整格高亮', () => {
  const { controller, editor } = controllerFixture(markdown)
  const { view } = controller.editor
  const doc = view.state.doc
  let gamma = 0
  doc.descendants((node, pos) => { if (node.isText && node.text === 'Gamma') gamma = pos })
  view.focus()
  view.dispatch(view.state.tr.setSelection(TextSelection.create(doc, 1, gamma + 2)))
  expect([...editor.querySelectorAll('.taro-selected-cell')].map(cell => cell.textContent)).toEqual(['Alpha', 'Beta'])
  expect(editor.querySelector('.is-active-cell')).toBeNull()
  const copied = view.serializeForClipboard(view.state.selection.content()).text
  expect(copied).toContain('Heading')
  expect(copied).toContain('Alpha')
  expect(copied).toContain('Ga')
  expect(copied).not.toContain('Gamma')
  expect(copied).not.toContain('Delta')
  view.dispatch(view.state.tr.deleteSelection())
  expect(view.state.doc.textContent).toBe('mmaDeltaEpsilonAfter')
  view.state.doc.descendants(node => {
    if (node.type.name === 'table') expect(TableMap.get(node).problems).toBeNull()
  })
  expect(controller.execCommand('undo')).toBe(true)
  expect(controller.getMarkdown()).toBe(markdown)
})

it('连续选区跨单元格复制删除仅影响所选文字，撤销恢复原文', () => {
  const { controller } = controllerFixture(markdown)
  const { view } = controller.editor
  const positions: Record<string, number> = {}
  view.state.doc.descendants((node, pos) => { if (node.isText) positions[node.text!] = pos })
  view.dispatch(view.state.tr.setSelection(TextSelection.create(view.state.doc, positions.Gamma! + 2, positions.Delta! + 2)))
  const copied = view.serializeForClipboard(view.state.selection.content()).text
  expect(copied).toContain('mma')
  expect(copied).toContain('De')
  expect(copied).not.toContain('Gamma')
  expect(copied).not.toContain('Delta')
  view.dispatch(view.state.tr.deleteSelection())
  expect(view.state.doc.textContent).toBe('HeadingIntroAlphaBetaGaltaEpsilonAfter')
  expect(controller.execCommand('undo')).toBe(true)
  expect(controller.getMarkdown()).toBe(markdown)
})

it('矩形选格仍支持复制、清除和表格修复', () => {
  const { controller } = controllerFixture(markdown)
  const { view } = controller.editor
  const cells: number[] = []
  view.state.doc.descendants((node, pos) => { if (node.type.spec.tableRole === 'cell') cells.push(pos) })
  view.dispatch(view.state.tr.setSelection(CellSelection.create(view.state.doc, cells[0]!, cells[1]!)))
  expect(view.serializeForClipboard(view.state.selection.content()).text).toContain('Gamma')
  view.dispatch(view.state.tr.deleteSelection())
  expect(view.state.doc.textContent).toBe('HeadingIntroAlphaBetaEpsilonAfter')
  view.state.doc.descendants(node => {
    if (node.type.name === 'table') expect(TableMap.get(node).problems).toBeNull()
  })
})

it('文本选区下仍修复不等宽表格行', () => {
  const { controller } = controllerFixture(markdown)
  const { view } = controller.editor
  let lastCell = 0
  let cellSize = 0
  view.state.doc.descendants((node, pos) => {
    if (node.type.spec.tableRole === 'cell') { lastCell = pos; cellSize = node.nodeSize }
  })
  view.dispatch(view.state.tr.delete(lastCell, lastCell + cellSize))
  view.state.doc.descendants(node => {
    if (node.type.name !== 'table') return
    expect(TableMap.get(node).problems).toBeNull()
    expect(node.lastChild?.childCount).toBe(2)
  })
})
