import { Extension } from '@tiptap/core'
import type { Node as ProseMirrorNode } from '@tiptap/pm/model'
import { Plugin, TextSelection } from '@tiptap/pm/state'

export const BlockComposition = Extension.create({
  name: 'blockComposition',

  addStorage() {
    return {
      deletion: null as { block: Node; content: Node; doc: ProseMirrorNode; from: number; to: number } | null,
    }
  },

  addProseMirrorPlugins() {
    return [new Plugin({
      props: {
        handleDOMEvents: {
          beforeinput: (view, event) => {
            this.storage.deletion = null
            if (event.inputType !== 'deleteCompositionText') return false

            const { $head } = view.state.selection
            if (!$head.parent.isTextblock) return false

            const block = view.nodeDOM($head.before())
            const content = $head.parent.type.name === 'codeBlock' && block instanceof Element
              ? block.querySelector(':scope > code') : block
            const [range] = event.getTargetRanges()
            const from = $head.start()
            const to = $head.end()
            if (!block || !content || !range || !content.contains(range.startContainer) ||
                !content.contains(range.endContainer) ||
                view.posAtDOM(range.startContainer, range.startOffset) !== from ||
                view.posAtDOM(range.endContainer, range.endOffset) !== to) return false

            this.storage.deletion = { block, content, doc: view.state.doc, from, to }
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
    const view = this.editor.view
    if (deletion && deletion.doc === transaction.before && transaction.docChanged &&
        transaction.getMeta('composition') != null) {
      const { block, content, from, to } = deletion
      const pruned = !view.dom.contains(block)
      const detached = block !== content && content.parentNode !== block
      const replacement = detached && !pruned && from <= transaction.doc.content.size
        ? transaction.doc.nodeAt(from - 1) : null
      const hasReplacementCode = replacement?.type.name === 'codeBlock' && replacement.content.size > 0
      if (pruned || (detached && !hasReplacementCode)) {
        // Keep WebKit's preedit deletion inside the textblock if it pruned its DOM.
        const tr = view.state.tr.delete(from, to)
        tr.setSelection(TextSelection.create(tr.doc, from))
        tr.setMeta('composition', transaction.getMeta('composition'))
        next(tr)
        return
      }
    }
    next(transaction)
  },
})
