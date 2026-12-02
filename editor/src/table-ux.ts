import { Extension, type Editor } from '@tiptap/core'
import { Table } from '@tiptap/extension-table'
import { Plugin, PluginKey, TextSelection, type EditorState } from '@tiptap/pm/state'
import { addRowAfter, goToNextCell, isInTable } from '@tiptap/pm/tables'
import { Decoration, DecorationSet, type EditorView } from '@tiptap/pm/view'

interface ActiveCellState {
  position: number | null
  focused: boolean
  editable: boolean
  decorations: DecorationSet
}

interface ActiveCellMeta {
  focused: boolean
  editable: boolean
}

const activeCellPluginKey = new PluginKey<ActiveCellState>('taroActiveTableCell')

function compactCellText(value: string): string {
  return value
    .replace(/[ \t]*\r?\n[ \t]*/g, '<br>')
    .replaceAll('\u001f', ' ')
    .replace(/\s+/g, ' ')
    .trim()
    .replace(/\\.|\|/g, match => match === '|' ? '\\|' : match)
}

export const MarkdownTable = Table.extend({
  addAttributes() {
    return {
      ...this.parent?.(),
      compactMarkdown: { default: false, rendered: false },
    }
  },
  renderMarkdown(node, helpers, context) {
    if (!node.attrs?.compactMarkdown) return this.parent?.(node, helpers, context) ?? ''
    const rows = (node.content ?? []).map(row => (row.content ?? []).map(cell => {
      const content = cell.content ?? []
      const raw = content.length > 1
        ? content.map(child => helpers.renderChildren(child)).join('\n')
        : helpers.renderChildren(content)
      const align = cell.attrs?.align
      return {
        text: compactCellText(raw),
        header: cell.type === 'tableHeader',
        align: align === 'left' || align === 'right' || align === 'center' ? align : null,
      }
    }))
    const columnCount = rows.reduce((count, row) => Math.max(count, row.length), 0)
    if (!columnCount) return ''
    const hasHeader = rows[0]?.some(cell => cell.header) ?? false
    const textAt = (row: number, column: number) => rows[row]?.[column]?.text ?? ''
    const renderRow = (row: number) => `| ${Array.from(
      { length: columnCount },
      (_, column) => textAt(row, column),
    ).join(' | ')} |`
    const header = hasHeader ? renderRow(0) : `| ${Array(columnCount).fill('').join(' | ')} |`
    const separator = Array.from({ length: columnCount }, (_, column) => {
      const cellAlign = rows.map(row => row[column]?.align).find(Boolean)
      return cellAlign === 'left' ? ':---'
        : cellAlign === 'right' ? '---:'
          : cellAlign === 'center' ? ':---:' : '---'
    })
    const body = rows.slice(hasHeader ? 1 : 0).map((_, index) => renderRow(index + (hasHeader ? 1 : 0)))
    return `\n${[header, `| ${separator.join(' | ')} |`, ...body].join('\n')}\n`
  },
})

function selectionCellPosition(state: EditorState): number | null {
  if (!(state.selection instanceof TextSelection)) return null
  const { $from } = state.selection
  for (let depth = $from.depth; depth > 0; depth -= 1) {
    const name = $from.node(depth).type.name
    if (name === 'tableHeader' || name === 'tableCell') return $from.before(depth)
  }
  return null
}

function activeCellDecorations(state: EditorState, position: number | null): DecorationSet {
  if (position === null) return DecorationSet.empty
  const cell = state.doc.nodeAt(position)
  if (!cell) return DecorationSet.empty
  return DecorationSet.create(state.doc, [
    Decoration.node(position, position + cell.nodeSize, { class: 'is-active-cell' }),
  ])
}

function goForward(view: EditorView): boolean {
  if (goToNextCell(1)(view.state, view.dispatch)) return true
  if (!addRowAfter(view.state, view.dispatch)) return false
  return goToNextCell(1)(view.state, view.dispatch)
}

function handleTableKeyDown(editor: Editor, view: EditorView, event: KeyboardEvent): boolean {
  if (event.key !== 'Tab' && event.key !== 'Enter') return false
  if (view.composing) return false
  // ProseMirror already bypasses key handlers while view.composing is true.
  // Some engines only mark the event itself as composing; consume that event
  // before TableKit's shortcuts can advance the selection.
  if (event.isComposing || event.keyCode === 229) return true
  if (!view.editable || !isInTable(view.state)) return false
  if (event.altKey || event.ctrlKey || event.metaKey) return false
  if (event.key === 'Tab') {
    return event.shiftKey ? goToNextCell(-1)(view.state, view.dispatch) : goForward(view)
  }
  if (event.shiftKey) return editor.commands.setHardBreak()
  return goForward(view)
}

function createActiveCellPlugin(editor: Editor): Plugin<ActiveCellState> {
  const syncFocus = (view: EditorView, focused: boolean) => {
    const previous = activeCellPluginKey.getState(view.state)
    if (!previous || (previous.focused === focused && previous.editable === view.editable)) return
    view.dispatch(view.state.tr.setMeta(activeCellPluginKey, {
      focused,
      editable: view.editable,
    } satisfies ActiveCellMeta))
  }

  return new Plugin<ActiveCellState>({
    key: activeCellPluginKey,
    state: {
      init: () => ({
        position: null,
        focused: false,
        editable: editor.isEditable,
        decorations: DecorationSet.empty,
      }),
      apply: (transaction, previous, _oldState, state) => {
        const meta = transaction.getMeta(activeCellPluginKey) as ActiveCellMeta | undefined
        if (!meta && (editor.view.composing || transaction.getMeta('composition') != null)) {
          return previous
        }
        const focused = meta?.focused ?? previous.focused
        const editable = meta?.editable ?? previous.editable
        const position = focused && editable ? selectionCellPosition(state) : null
        if (position === previous.position && focused === previous.focused && editable === previous.editable) {
          return previous
        }
        return {
          position,
          focused,
          editable,
          decorations: activeCellDecorations(state, position),
        }
      },
    },
    props: {
      decorations: state => activeCellPluginKey.getState(state)?.decorations ?? DecorationSet.empty,
      handleKeyDown: (view, event) => handleTableKeyDown(editor, view, event),
      handleDOMEvents: {
        focus(view) {
          syncFocus(view, true)
          return false
        },
        blur(view) {
          syncFocus(view, false)
          return false
        },
      },
    },
    view: () => ({
      update(view) {
        const previous = activeCellPluginKey.getState(view.state)
        if (!view.composing && previous && previous.editable !== view.editable) {
          syncFocus(view, previous.focused)
        }
      },
    }),
  })
}

export const TableUX = Extension.create({
  name: 'taroTableUX',
  priority: 1000,
  addProseMirrorPlugins() {
    return [createActiveCellPlugin(this.editor)]
  },
})
