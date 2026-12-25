import { onTestFinished } from 'vitest'
import type { EditorMode, NativeEvent } from '../src/bridge/protocol.ts'
import { TaroEditorController } from '../src/controller.ts'

export function controllerFixture(
  markdown: string | null,
  options: { baseUrl?: string; mode?: EditorMode; docVersion?: number } = {},
) {
  const editor = document.createElement('div')
  const source = document.createElement('textarea')
  const sourceGutter = document.createElement('div')
  const frontmatter = document.createElement('section')
  document.body.append(frontmatter, editor, sourceGutter, source)
  const events: NativeEvent[] = []
  const controller = new TaroEditorController(
    { editor, source, sourceGutter, frontmatter },
    event => { events.push(event); return true },
  )
  if (markdown !== null) {
    controller.loadDocument({
      markdown,
      baseUrl: options.baseUrl,
      mode: options.mode ?? 'wysiwyg',
      docVersion: options.docVersion ?? 1,
    })
  }
  onTestFinished(() => {
    controller.destroy()
    frontmatter.remove()
    editor.remove()
    source.remove()
    sourceGutter.remove()
  })
  return { controller, editor, source, frontmatter, events }
}

export function appendToLastTextblock(controller: TaroEditorController, text: string): void {
  const { doc } = controller.editor.state
  let target: { position: number; nodeSize: number } | undefined
  let previous: { position: number; nodeSize: number; type: string; empty: boolean } | undefined
  let lastEmpty = false
  doc.descendants((node, position) => {
    if (!node.isTextblock) return
    previous = target ? { ...target, type: lastEmpty ? 'empty' : 'text', empty: lastEmpty } : undefined
    target = { position, nodeSize: node.nodeSize }
    lastEmpty = node.type.name === 'paragraph' && node.content.size === 0
  })
  // A single trailing empty paragraph represents a POSIX final newline on a body paragraph.
  const trailingSingleNewline = lastEmpty && doc.childCount >= 2 &&
    doc.lastChild?.type.name === 'paragraph' && doc.lastChild.content.size === 0 &&
    doc.child(doc.childCount - 2).type.name === 'paragraph' && doc.child(doc.childCount - 2).content.size > 0
  const chosen = trailingSingleNewline && previous ? previous : target
  if (!chosen) throw new Error('Document has no editable textblock')
  controller.editor.view.dispatch(controller.editor.state.tr.insertText(text, chosen.position + chosen.nodeSize - 1))
}

export function appendToFirstTextblock(controller: TaroEditorController, text: string): void {
  let inserted = false
  controller.editor.state.doc.descendants((node, position) => {
    if (inserted || !node.isTextblock) return
    controller.editor.view.dispatch(
      controller.editor.state.tr.insertText(text, position + node.nodeSize - 1),
    )
    inserted = true
  })
  if (!inserted) throw new Error('Document has no editable textblock')
}
