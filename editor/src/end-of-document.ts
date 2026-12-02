import { Extension } from '@tiptap/core'
import { GapCursor } from '@tiptap/pm/gapcursor'
import { Plugin, TextSelection, type EditorState } from '@tiptap/pm/state'
import { Decoration, DecorationSet, type EditorView } from '@tiptap/pm/view'

function atEndGap({ selection, doc }: EditorState): boolean {
  return selection instanceof GapCursor && selection.head === doc.content.size
}

export function focusEndGap(view: EditorView): void {
  view.focus()
  const caret = view.dom.querySelector('.taro-end-caret')?.firstChild
  // WebKit needs an editable DOM caret to dispatch beforeinput at a block boundary.
  if (caret) view.dom.ownerDocument.getSelection()?.collapse(caret, 1)
}

function typeAtEnd(view: EditorView, text?: string): boolean {
  const { state } = view
  if (!view.editable || view.composing || !atEndGap(state)) return false

  const position = state.doc.content.size
  const { schema } = state
  const paragraph = schema.nodes.paragraph!.create(null, text ? schema.text(text) : undefined)
  const tr = state.tr.insert(position, paragraph)
  tr.setSelection(TextSelection.create(tr.doc, position + 1 + (text?.length ?? 0)))
  view.dispatch(tr.scrollIntoView())
  return true
}

export const EndOfDocument = Extension.create({
  name: 'endOfDocument',

  addProseMirrorPlugins() {
    return [new Plugin({
      props: {
        decorations(state) {
          if (!atEndGap(state)) return null
          return DecorationSet.create(state.doc, [Decoration.widget(state.doc.content.size, view => {
            const caret = view.dom.ownerDocument.createElement('div')
            caret.className = 'taro-end-caret'
            caret.setAttribute('aria-hidden', 'true')
            caret.textContent = '\u200b'
            return caret
          }, { key: 'taro-end-caret', raw: true, ignoreSelection: true })])
        },
        handleKeyDown: (view, event) => event.key === 'Enter' && !event.isComposing
          && !event.metaKey && !event.ctrlKey && !event.altKey && typeAtEnd(view),
        handleDOMEvents: {
          beforeinput: (view, event) => {
            if (event.inputType !== 'insertText' || !event.data || !event.cancelable) return false
            if (!typeAtEnd(view, event.data)) return false
            event.preventDefault()
            return true
          },
        },
      },
    })]
  },
})
