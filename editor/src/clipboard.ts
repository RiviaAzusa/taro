import { Extension } from '@tiptap/core'
import { Plugin, TextSelection } from '@tiptap/pm/state'

export const MarkdownClipboard = Extension.create({
  name: 'taroMarkdownClipboard',
  addProseMirrorPlugins() {
    return [new Plugin({
      props: {
        clipboardTextSerializer: (slice, view) => {
          const markdown = this.editor.markdown!
          const { selection } = view.state
          if (selection instanceof TextSelection) {
            const { $from, $to } = selection
            if ($from.sameParent($to) &&
                ($from.parentOffset !== 0 || $to.parentOffset !== $to.parent.content.size) &&
                slice.eq(selection.content())) {
              const fragment = $from.parent.cut($from.parentOffset, $to.parentOffset)
              if (fragment.type.spec.code) return fragment.textContent
              return markdown.serialize({ type: 'paragraph', content: fragment.content.toJSON() ?? [] })
            }
          }
          const blocks: string[] = []
          slice.content.forEach(node => {
            const block = markdown.serialize(node.toJSON()).replace(/^\n+|\n+$/g, '')
            if (block) blocks.push(block)
          })
          return blocks.join('\n\n')
        },
      },
    })]
  },
})
