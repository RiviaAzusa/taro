import { Extension } from '@tiptap/core'
import { Plugin, TextSelection } from '@tiptap/pm/state'

export async function copyPlainText(text: string, copyToHost?: (text: string) => boolean): Promise<boolean> {
  if (copyToHost?.(text)) return true
  try {
    if (navigator.clipboard?.writeText) {
      await navigator.clipboard.writeText(text)
      return true
    }
  } catch {
    // The browser may deny clipboard access in a local preview.
  }

  // Supply the copy event directly so the editor's focus and selection stay put.
  let supplied = false
  const supplyText = (event: ClipboardEvent) => {
    const data = event.clipboardData
    if (!data) return
    event.preventDefault()
    event.stopPropagation()
    data.setData('text/plain', text)
    supplied = true
  }
  document.addEventListener('copy', supplyText, true)
  try {
    // WebKit can return false after a canceled copy event has supplied the data.
    document.execCommand?.('copy')
    return supplied
  } finally {
    document.removeEventListener('copy', supplyText, true)
  }
}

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
