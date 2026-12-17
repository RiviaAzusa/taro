import { TextSelection } from '@tiptap/pm/state'
import { CellSelection } from '@tiptap/pm/tables'
import type { EditorView } from '@tiptap/pm/view'
import { expect, it } from 'vitest'
import { controllerFixture } from './helpers.ts'

function selectCell(controller: ReturnType<typeof controllerFixture>['controller'], index: number): void {
  const positions: number[] = []
  controller.editor.state.doc.descendants((node, position) => {
    if (node.type.name === 'tableHeader' || node.type.name === 'tableCell') positions.push(position)
  })
  const position = positions[index]
  if (position === undefined) throw new Error(`Missing table cell ${index}`)
  const { state, view } = controller.editor
  view.dispatch(state.tr.setSelection(TextSelection.near(state.doc.resolve(position + 2))))
}

function activeCellIndex(editor: HTMLElement): number {
  const cells = Array.from(editor.querySelectorAll('th, td'))
  return cells.findIndex(cell => cell.classList.contains('is-active-cell'))
}

function press(view: EditorView, key: string, shiftKey = false): KeyboardEvent {
  const event = new KeyboardEvent('keydown', {
    key,
    shiftKey,
    isComposing: view.composing,
    bubbles: true,
    cancelable: true,
  })
  view.dom.dispatchEvent(event)
  return event
}

it('默认新建 2×2 表格，预填表头并将光标放入首个正文单元格', () => {
  const { controller, editor } = controllerFixture('')
  expect(controller.execCommand('insertTable')).toBe(true)
  controller.editor.view.focus()

  const cells = Array.from(editor.querySelectorAll('th, td'))
  expect(cells.map(cell => cell.textContent)).toEqual(['Column 1', 'Column 2', '', ''])
  expect(cells.map(cell => cell.tagName)).toEqual(['TH', 'TH', 'TD', 'TD'])
  expect(activeCellIndex(editor)).toBe(2)
  expect(controller.getMarkdown().trim()).toBe('| Column 1 | Column 2 |\n| --- | --- |\n|  |  |')
})

it('显式行列数保持可用，表头和正文单元格均可编辑', () => {
  const { controller, editor } = controllerFixture('')
  expect(controller.execCommand('insertTable', { rows: 2, columns: 2 })).toBe(true)

  const { doc } = controller.editor.state
  const cells: { type: string; blocks: string[]; from: number; to: number }[] = []
  doc.descendants((node, pos) => {
    if (node.type.name === 'tableHeader' || node.type.name === 'tableCell') {
      cells.push({
        type: node.type.name,
        blocks: node.content.content.map(block => block.type.name),
        from: pos + 2,
        to: pos + 2 + node.textContent.length,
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
  cells.forEach(({ from, to }, index) => {
    transaction.insertText(
      values[index]!,
      transaction.mapping.map(from),
      transaction.mapping.map(to),
    )
  })
  controller.editor.view.dispatch(transaction)
  expect(Array.from(editor.querySelectorAll('th, td'), cell => cell.textContent)).toEqual(values)
  expect(controller.getMarkdown().trim()).toBe('| Key | Qty |\n| --- | --- |\n| Tea | 2 |')
})

it('活动单元格高亮跟随光标，并在失焦和只读时清除', () => {
  const { controller, editor } = controllerFixture('')
  controller.execCommand('insertTable')
  const { view } = controller.editor
  view.focus()

  selectCell(controller, 0)
  expect(activeCellIndex(editor)).toBe(0)
  const cellPositions: number[] = []
  view.state.doc.descendants((node, position) => {
    if (node.type.name === 'tableHeader' || node.type.name === 'tableCell') cellPositions.push(position)
  })
  view.dispatch(view.state.tr.setSelection(
    CellSelection.create(view.state.doc, cellPositions[0]!, cellPositions[3]!),
  ))
  expect(editor.querySelector('.is-active-cell')).toBeNull()
  expect(editor.querySelectorAll('.selectedCell')).toHaveLength(4)

  selectCell(controller, 0)
  expect(activeCellIndex(editor)).toBe(0)
  view.dom.blur()
  expect(editor.querySelector('.is-active-cell')).toBeNull()

  view.focus()
  expect(activeCellIndex(editor)).toBe(0)
  controller.setMode('readonly')
  expect(editor.querySelector('.is-active-cell')).toBeNull()
})

it('Tab、Enter、Shift+Tab 与 Shift+Enter 遵循表格导航，组字键不移动光标', () => {
  const { controller, editor } = controllerFixture('')
  controller.execCommand('insertTable')
  const { view } = controller.editor
  view.focus()

  expect(activeCellIndex(editor)).toBe(2)
  press(view, 'Enter')
  expect(activeCellIndex(editor)).toBe(3)
  press(view, 'Tab')
  expect(editor.querySelectorAll('tr')).toHaveLength(3)
  expect(editor.querySelectorAll('th, td')).toHaveLength(6)
  expect(activeCellIndex(editor)).toBe(4)

  press(view, 'Tab')
  expect(activeCellIndex(editor)).toBe(5)
  press(view, 'Tab', true)
  expect(activeCellIndex(editor)).toBe(4)
  press(view, 'Enter', true)
  expect(activeCellIndex(editor)).toBe(4)
  expect(editor.querySelectorAll('td')[2]?.querySelector('br')).not.toBeNull()

  const selection = view.state.selection
  view.dom.dispatchEvent(new CompositionEvent('compositionstart', { bubbles: true }))
  expect(view.composing).toBe(true)
  expect(press(view, 'Enter').defaultPrevented).toBe(true)
  expect(press(view, 'Tab').defaultPrevented).toBe(true)
  expect(view.state.selection.eq(selection)).toBe(true)
  expect(editor.querySelectorAll('tr')).toHaveLength(3)
  view.dom.dispatchEvent(new CompositionEvent('compositionend', { bubbles: true }))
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
