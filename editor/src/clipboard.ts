import { Extension } from '@tiptap/core'
import { DOMSerializer } from '@tiptap/pm/model'
import { Plugin, TextSelection } from '@tiptap/pm/state'
import { isBodyParagraphNode } from './line-breaks.ts'
import { pasteContent, taroClipboardAttribute } from './paste.ts'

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

export async function copyPNG(png: Promise<Blob>): Promise<boolean> {
  try {
    // WebKit requires the write to start within the click handler.
    await navigator.clipboard.write([new ClipboardItem({ 'image/png': png })])
    return true
  } catch {
    // Observe rasterization failures even when ClipboardItem is unavailable.
    await png.catch(() => undefined)
    return false
  }
}

export function pngBase64(png: Blob): Promise<string> {
  return new Promise((resolve, reject) => {
    const reader = new FileReader()
    reader.onload = () => resolve(String(reader.result).split(',', 2)[1]!)
    reader.onerror = () => reject(reader.error)
    reader.readAsDataURL(png)
  })
}

export const MarkdownClipboard = Extension.create({
  name: 'taroMarkdownClipboard',
  priority: 1200,

  addProseMirrorPlugins() {
    const base = DOMSerializer.fromSchema(this.editor.schema)
    const serializer = new DOMSerializer(base.nodes, base.marks)
    serializer.serializeFragment = (fragment, options, target) => {
      const dom = base.serializeFragment(fragment, options, target)
      if ('firstElementChild' in dom) dom.firstElementChild?.setAttribute(taroClipboardAttribute, '')
      return dom
    }
    return [new Plugin({
      props: {
        clipboardSerializer: serializer,
        handleDOMEvents: {
          paste: (_view, event) => {
            const data = event.clipboardData
            if (!data) return false
            const text = data.getData('text/plain') || data.getData('text/uri-list').trim().replace(/\r?\n/g, ' ')
            const html = data.getData('text/html')
            const sourceText = Boolean(data.getData('vscode-editor-data'))
            if (!pasteContent(this.editor, { text, html, sourceText, event })) return false
            event.preventDefault()
            return true
          },
        },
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
          let result = ''
          let previous: boolean | null = null
          slice.content.forEach(node => {
            const bodyPara = isBodyParagraphNode(node)
            const raw = markdown.serialize(node.toJSON())
            const block = bodyPara ? raw : raw.replace(/^\n+|\n+$/g, '')
            if (!bodyPara && !block.trim()) return
            if (previous !== null) {
              result += previous && bodyPara ? '\n' : '\n\n'
            }
            result += block
            previous = bodyPara
          })
          return result
        },
      },
    })]
  },
})
