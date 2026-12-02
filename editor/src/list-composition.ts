import { Extension } from '@tiptap/core'
import type { Node as ProseMirrorNode } from '@tiptap/pm/model'
import { Plugin, TextSelection } from '@tiptap/pm/state'

const listItems = new Set(['listItem', 'taskItem'])

export const ListComposition = Extension.create({
  name: 'listComposition',

  addStorage() {
    return { deletion: null as { paragraph: Node; doc: ProseMirrorNode; from: number; to: number } | null }
  },

  addProseMirrorPlugins() {
    return [new Plugin({
      props: {
        handleDOMEvents: {
          beforeinput: (view, event) => {
            this.storage.deletion = null
            if (event.inputType !== 'deleteCompositionText' || !view.composing) return false

            const { $head } = view.state.selection
            if ($head.depth < 2 || $head.parent.type.name !== 'paragraph' ||
                !listItems.has($head.node(-1).type.name)) return false

            const paragraph = view.nodeDOM($head.before())
            const [range] = event.getTargetRanges()
            const from = $head.start()
            const to = $head.end()
            if (!paragraph || !range || !paragraph.contains(range.startContainer) ||
                !paragraph.contains(range.endContainer) ||
                view.posAtDOM(range.startContainer, range.startOffset) !== from ||
                view.posAtDOM(range.endContainer, range.endOffset) !== to) return false

            this.storage.deletion = { paragraph, doc: view.state.doc, from, to }
            return false
          },
          compositionstart: () => {
            this.storage.deletion = null
            return false
          },
        },
      },
    })]
  },

  dispatchTransaction({ transaction, next }) {
    const deletion = this.storage.deletion
    if (transaction.docChanged) this.storage.deletion = null
    if (deletion && deletion.doc === transaction.before && transaction.docChanged &&
        transaction.getMeta('composition') != null &&
        !this.editor.view.dom.contains(deletion.paragraph)) {
      // WebKit may prune the empty list when it deletes the preedit text, before
      // insertFromComposition. Keep that deletion inside the paragraph.
      const { from, to } = deletion
      const tr = this.editor.state.tr.delete(from, to)
      tr.setSelection(TextSelection.create(tr.doc, from))
      tr.setMeta('composition', transaction.getMeta('composition'))
      next(tr)
      return
    }
    next(transaction)
  },
})
