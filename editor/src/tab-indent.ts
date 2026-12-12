import { Extension, type Editor } from '@tiptap/core'
import { closeHistory } from '@tiptap/pm/history'
import { TextSelection } from '@tiptap/pm/state'

const indent = '    '

function lineEdit(text: string, from: number, to: number, reverse: boolean) {
  const first = from === 0 ? 0 : text.lastIndexOf('\n', from - 1) + 1
  const newline = text.indexOf('\n', to > from ? to - 1 : to)
  const end = newline < 0 ? text.length : newline
  let delta = 0
  let left = from
  let right = to
  const replacement = text.slice(first, end).replace(/^(\t| {0,4})/gm, (spaces, _, offset) => {
    const change = reverse ? -spaces.length : indent.length
    const at = first + offset
    if (at <= from) left = Math.max(at, from + change)
    if (at <= to) right = delta + Math.max(at, to + change)
    delta += change
    return reverse ? '' : indent + spaces
  })
  return { first, end, replacement, left, right }
}

// WebKit coalesces consecutive insertText commands even across explicit range
// changes. Replaying the native edit closes its typing group. Keep the replay
// local so the host sees only the completed indentation.
function closeTypingGroup(source: HTMLTextAreaElement): void {
  const doc = source.ownerDocument
  const stop = (event: Event) => event.stopImmediatePropagation()
  source.addEventListener('input', stop, true)
  source.addEventListener('beforeinput', stop, true)
  try {
    if (doc.execCommand('undo')) doc.execCommand('redo')
  } finally {
    source.removeEventListener('beforeinput', stop, true)
    source.removeEventListener('input', stop, true)
  }
}

export function indentSource(source: HTMLTextAreaElement, reverse: boolean, typing: boolean): void {
  const { selectionStart: from, selectionEnd: to, selectionDirection, value, ownerDocument } = source
  const edit = from === to && !reverse
    ? { first: from, end: to, replacement: indent, left: from + indent.length, right: to + indent.length }
    : lineEdit(value, from, to, reverse)
  const { first, end, replacement, left, right } = edit
  if (value.slice(first, end) === replacement) return
  if (typing) closeTypingGroup(source)
  source.setSelectionRange(first, end)
  if (ownerDocument.execCommand(replacement ? 'insertText' : 'delete', false, replacement)) {
    if (source.value !== value) closeTypingGroup(source)
  } else {
    source.setRangeText(replacement, first, end, 'end')
    source.dispatchEvent(new Event('input', { bubbles: true }))
  }
  source.setSelectionRange(left, right, selectionDirection)
}

function indentCode(editor: Editor, selection: TextSelection, reverse: boolean): void {
  const { $from, $to, anchor, head } = selection
  if (!$from.sameParent($to)) return
  const code = $from.parent.textContent
  const base = $from.start()
  const { first, end, replacement, left, right } = lineEdit(code, $from.parentOffset, $to.parentOffset, reverse)
  if (code.slice(first, end) === replacement) return
  const tr = closeHistory(editor.state.tr).insertText(replacement, base + first, base + end)
  tr.setSelection(TextSelection.create(tr.doc, base + (anchor > head ? right : left), base + (anchor > head ? left : right)))
  editor.view.dispatch(tr.scrollIntoView())
  editor.view.dispatch(closeHistory(editor.state.tr))
}

function indentSelection(editor: Editor, reverse: boolean): boolean {
  if (!editor.isEditable || editor.view.composing) return false
  const { state, view } = editor
  const { selection } = state
  if (!(selection instanceof TextSelection)) return true
  const { $from } = selection
  if ($from.parent.type.spec.code) {
    if (reverse || !selection.empty) indentCode(editor, selection, reverse)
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
  if (!reverse && selection.empty) view.dispatch(state.tr.insertText(indent).scrollIntoView())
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
