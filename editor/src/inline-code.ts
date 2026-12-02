import { Extension, InputRule, type JSONContent } from '@tiptap/core'
import { Code } from '@tiptap/extension-code'
import { Markdown } from '@tiptap/markdown'

function hasCodePadding(text: string): boolean {
  return text.startsWith(' ') && text.endsWith(' ') && /[^ ]/.test(text)
}

function codeSpanEndingAtCursor(text: string) {
  const runs = Array.from(text.matchAll(/`+/g))
  for (let i = 0; i < runs.length - 1; i += 1) {
    const run = runs[i]!
    // A backslash may escape the first backtick of an opening run.
    let prefix = run.index
    while (text[prefix - 1] === '\\') prefix -= 1
    const escaped = (run.index - prefix) % 2
    const length = run[0].length - escaped
    if (length < 1 || length > 2) continue

    let close = i + 1
    while (close < runs.length && runs[close]![0].length !== length) close += 1
    if (close === runs.length) {
      // A pair of single backticks may be content in a double-backtick span
      // whose closing delimiter has not been typed yet.
      if (length === 2) return null
      continue
    }

    const end = runs[close]!.index
    if (end + length !== text.length) {
      i = close
      continue
    }

    const index = run.index + escaped
    const body = text.slice(index + length, end)
    if (!body || /[\r\n]/.test(body)) return null
    return { index, length, delimiter: length + Number(hasCodePadding(body)) }
  }

  return null
}

export const InlineCode = Code.extend({
  addKeyboardShortcuts() {
    return {
      ...this.parent?.(),
      ArrowRight: () => {
        const { state, view } = this.editor
        const { empty, $head } = state.selection
        if (!empty || this.type.isInSet($head.nodeAfter?.marks ?? [])) return false
        if (!this.type.isInSet(state.storedMarks ?? $head.marks())) return false
        view.dispatch(state.tr.removeStoredMark(this.type))
        return true
      },
    }
  },

  addInputRules() {
    return [new InputRule({
      find: text => text.includes('`') ? { index: text.length - 1, text: text.slice(-1) } : null,
      handler: ({ state, range }) => {
        const { tr } = state
        const $end = tr.doc.resolve(range.to)
        let start = 0
        $end.parent.nodesBetween(0, $end.parentOffset, (node, pos) => {
          if (!node.isText || this.type.isInSet(node.marks)) start = pos + node.nodeSize
        })
        if (start >= $end.parentOffset) return null

        let end = range.to
        let text = $end.parent.textBetween(start, $end.parentOffset)
        const after = $end.nodeAfter
        // The caret can be inside a pair the user typed before its contents.
        const closer = !text.endsWith('`') && after?.isText && !this.type.isInSet(after.marks)
          ? after.text?.match(/^`+/)?.[0] : undefined
        if (closer) {
          end += closer.length
          text += closer
        }
        const span = codeSpanEndingAtCursor(text)
        if (!span || (closer && span.length !== closer.length)) return null

        const from = $end.start() + start + span.index
        const { delimiter } = span
        tr.delete(end - delimiter, end)
        tr.delete(from, from + delimiter)
        const mark = this.type.create()
        tr.addMark(from, end - 2 * delimiter, mark)
        if (closer) tr.setStoredMarks([mark])
        else tr.removeStoredMark(this.type)
      },
    })]
  },
})

function serializeCodeSpan(text: string): string {
  const runs = new Set(Array.from(text.matchAll(/`+/g), run => run[0].length))
  let length = 1
  while (runs.has(length)) length += 1

  const fence = '`'.repeat(length)
  const needsPadding = text.startsWith('`') || text.endsWith('`') ||
    hasCodePadding(text)
  const pad = needsPadding ? ' ' : ''
  return fence + pad + text + pad + fence
}

const CodeSpanOutput = Extension.create({
  name: 'codeSpanOutput',
  renderMarkdown: node => serializeCodeSpan(node.text ?? ''),
})

function withCodeSpanOutput(node: JSONContent): JSONContent {
  if (node.type === 'text' && node.marks?.some(mark => mark.type === 'code')) {
    return { type: CodeSpanOutput.name, text: node.text }
  }
  return node.content ? { ...node, content: node.content.map(withCodeSpanOutput) } : node
}

export const MarkdownWithCodeSpans = Markdown.extend({
  onBeforeCreate(event) {
    this.parent?.(event)
    const manager = this.storage.manager
    manager.registerExtension(CodeSpanOutput)
    const serialize = manager.serialize.bind(manager)
    // The Markdown renderer moves edge whitespace outside text marks before
    // calling their renderers. Pass code spans as units in serialization only.
    manager.serialize = doc => serialize(withCodeSpanOutput(doc))
  },
})
