import { Extension, type Editor } from '@tiptap/core'
import { TextSelection } from '@tiptap/pm/state'

const indent = '    '

function outdentCode(editor: Editor, selection: TextSelection): void {
  const { $from, $to, empty } = selection
  if (!$from.sameParent($to)) return
  const code = $from.parent.textContent
  const start = $from.start()
  const firstLine = $from.parentOffset ? code.lastIndexOf('\n', $from.parentOffset - 1) + 1 : 0
  const end = $to.parentOffset
  const { tr } = editor.state
  let line = firstLine
  do {
    const spaces = /^ +/.exec(code.slice(line, line + indent.length))?.[0].length ?? 0
    if (spaces) tr.delete(tr.mapping.map(start + line), tr.mapping.map(start + line + spaces))
    const newline = code.indexOf('\n', line)
    if (newline === -1) break
    line = newline + 1
  } while (!empty && line < end)
  if (tr.docChanged) editor.view.dispatch(tr.scrollIntoView())
}

function indentSelection(editor: Editor, reverse: boolean): boolean {
  if (!editor.isEditable) return false
  const { state, view } = editor
  const { selection } = state
  if (!(selection instanceof TextSelection)) return true
  const { $from } = selection
  if ($from.parent.type.spec.code) {
    if (reverse) outdentCode(editor, selection)
    else view.dispatch(state.tr.insertText(indent).scrollIntoView())
    return true
  }
  for (let depth = $from.depth; depth > 0; depth -= 1) {
    const { name } = $from.node(depth).type
    if (name !== 'listItem' && name !== 'taskItem') continue
    if (reverse) editor.commands.liftListItem(name)
    else editor.commands.sinkListItem(name)
    return true
  }
  if (!reverse) view.dispatch(state.tr.insertText(indent).scrollIntoView())
  return true
}

export const TabIndent = Extension.create({
  name: 'taroTabIndent',
  priority: 900,
  addKeyboardShortcuts() {
    return {
      Tab: () => indentSelection(this.editor, false),
      'Shift-Tab': () => indentSelection(this.editor, true),
    }
  },
})
