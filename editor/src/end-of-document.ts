import { Extension } from '@tiptap/core'
import type { Node as ProseMirrorNode } from '@tiptap/pm/model'
import { closeHistory } from '@tiptap/pm/history'
import { Plugin, Selection, TextSelection, type EditorState } from '@tiptap/pm/state'
import type { Mappable } from '@tiptap/pm/transform'
import { Decoration, DecorationSet, type EditorView } from '@tiptap/pm/view'

class EndOfDocumentSelection extends Selection {
  constructor(doc: ProseMirrorNode) {
    const end = doc.resolve(doc.content.size)
    super(end, end)
  }

  eq(other: Selection): boolean {
    return other instanceof EndOfDocumentSelection && other.head === this.head
  }

  map(doc: ProseMirrorNode, mapping: Mappable): Selection {
    const position = mapping.map(this.head, -1)
    if (position === doc.content.size) return new EndOfDocumentSelection(doc)
    return Selection.near(doc.resolve(position), -1)
  }

  toJSON() {
    return { type: 'taroEndOfDocument' }
  }

  static fromJSON(doc: ProseMirrorNode) {
    return new EndOfDocumentSelection(doc)
  }
}

Selection.jsonID('taroEndOfDocument', EndOfDocumentSelection)

export function focusDocumentEnd(view: EditorView): void {
  const { state } = view
  const last = state.doc.lastChild
  const selection = last?.type.name === 'paragraph' && last.content.size === 0
    ? TextSelection.create(state.doc, state.doc.content.size - 1)
    : new EndOfDocumentSelection(state.doc)
  view.dispatch(state.tr.setSelection(selection))
  view.focus()
  const caret = view.dom.querySelector('.taro-end-caret > span')?.firstChild
  // WebKit needs a native DOM insertion point to start text input and composition.
  if (caret) view.dom.ownerDocument.getSelection()?.collapse(caret, 1)
}

function appendParagraph(state: EditorState, text?: string) {
  const { doc, schema } = state
  const end = doc.content.size
  const paragraph = schema.nodes.paragraph!.create(null, text ? schema.text(text) : undefined)
  const tr = closeHistory(state.tr).insert(end, paragraph)
  return tr.setSelection(TextSelection.create(tr.doc, end + 1 + (text?.length ?? 0))).scrollIntoView()
}

function isVirtualEnd(view: EditorView): boolean {
  return view.editable && view.state.selection instanceof EndOfDocumentSelection
}

export const EndOfDocument = Extension.create({
  name: 'endOfDocument',
  priority: 1100,

  addProseMirrorPlugins() {
    return [new Plugin({
      props: {
        decorations(state) {
          if (!(state.selection instanceof EndOfDocumentSelection)) return null
          return DecorationSet.create(state.doc, [Decoration.widget(state.doc.content.size, view => {
            const { ownerDocument } = view.dom
            const caret = ownerDocument.createElement('p')
            const anchor = ownerDocument.createElement('span')
            caret.className = 'taro-end-caret'
            caret.setAttribute('aria-hidden', 'true')
            anchor.textContent = '\u200b'
            caret.append(anchor)
            return caret
          }, { key: 'taro-end-caret', raw: true, ignoreSelection: true })])
        },
        handleKeyDown(view, event) {
          if (!isVirtualEnd(view) || view.composing || event.metaKey || event.ctrlKey || event.altKey) {
            return false
          }
          if (event.key === 'Enter') {
            view.dispatch(appendParagraph(view.state))
            return true
          }
          if (event.key === 'Backspace' || event.key === 'ArrowUp' || event.key === 'ArrowLeft') {
            const { state } = view
            const end = state.doc.resolve(state.doc.content.size)
            const selection = Selection.findFrom(end, -1, true) ?? Selection.atEnd(state.doc)
            view.dispatch(state.tr.setSelection(selection).scrollIntoView())
            return true
          }
          return false
        },
        handleTextInput(view, _from, _to, text) {
          if (!isVirtualEnd(view) || !text) return false
          view.dispatch(appendParagraph(view.state, text))
          return true
        },
        handlePaste(view, _event, slice) {
          if (!isVirtualEnd(view) || !slice.size) return false
          const tr = appendParagraph(view.state).replaceSelection(slice)
          view.dispatch(tr.setMeta('paste', true).setMeta('uiEvent', 'paste'))
          return true
        },
        handleDOMEvents: {
          beforeinput(view, event) {
            if (!isVirtualEnd(view) || view.composing || !event.cancelable) return false
            if (event.inputType === 'insertText' && event.data) {
              view.dispatch(appendParagraph(view.state, event.data))
            } else if (event.inputType === 'insertParagraph' || event.inputType === 'insertLineBreak') {
              view.dispatch(appendParagraph(view.state))
            } else {
              return false
            }
            event.preventDefault()
            return true
          },
          compositionstart(view) {
            if (isVirtualEnd(view)) view.dispatch(appendParagraph(view.state))
            return false
          },
        },
      },
    })]
  },
})
