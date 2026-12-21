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
  let last: { position: number; nodeSize: number } | undefined
  controller.editor.state.doc.descendants((node, position) => {
    if (node.isTextblock) last = { position, nodeSize: node.nodeSize }
  })
  if (!last) throw new Error('Document has no editable textblock')
  controller.editor.view.dispatch(
    controller.editor.state.tr.insertText(text, last.position + last.nodeSize - 1),
  )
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
