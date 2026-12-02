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
    return { index, delimiter: length + Number(hasCodePadding(body)) }
  }

  return null
}

export const InlineCode = Code.extend({
  addInputRules() {
    return [new InputRule({
      find: text => text.endsWith('`') ? { index: text.length - 1, text: '`' } : null,
      handler: ({ state, range }) => {
        const { tr } = state
        const $end = tr.doc.resolve(range.to)
        let start = 0
        $end.parent.nodesBetween(0, $end.parentOffset, (node, pos) => {
          if (!node.isText || this.type.isInSet(node.marks)) start = pos + node.nodeSize
        })
        if (start >= $end.parentOffset) return null

        const text = $end.parent.textBetween(start, $end.parentOffset)
        const span = codeSpanEndingAtCursor(text)
        if (!span) return null

        const from = $end.start() + start + span.index
        const { delimiter } = span
        tr.delete(range.to - delimiter, range.to)
        tr.delete(from, from + delimiter)
        tr.addMark(from, range.to - 2 * delimiter, this.type.create())
        tr.removeStoredMark(this.type)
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
