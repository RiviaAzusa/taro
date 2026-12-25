import { Extension, Mark, type JSONContent } from '@tiptap/core'
import { Code } from '@tiptap/extension-code'
import { Markdown } from '@tiptap/markdown'
import { installMarkdownLines } from './line-breaks.ts'

export const InlineCode = Code.extend({ exitable: false, addKeyboardShortcuts: () => ({}) })

export function hasCodePadding(text: string): boolean {
  return text.startsWith(' ') && text.endsWith(' ') && /[^ ]/.test(text)
}

function serializeCodeSpan(text: string): string {
  const runs = new Set(Array.from(text.matchAll(/`+/g), run => run[0].length))
  let length = 1
  while (runs.has(length)) length += 1

  const fence = '`'.repeat(length)
  const needsPadding = text.startsWith('`') || text.endsWith('`') || hasCodePadding(text)
  const pad = needsPadding ? ' ' : ''
  return fence + pad + text + pad + fence
}

export const explicitEscape = /^\\[!-/:-@\[-`{-~]$/

export const MarkdownEscape = Mark.create({
  name: 'markdownEscape',
  // Marked tries later registered tokenizers first. Let the raw math
  // extension claim its delimiter before recognizing ordinary escapes.
  priority: 1250,
  markdownTokenizer: {
    name: 'markdownEscape',
    level: 'inline',
    start: () => -1,
    tokenize: src => {
      const raw = src.slice(0, 2)
      return explicitEscape.test(raw) ? { type: 'markdownEscape', raw, text: raw[1] } : undefined
    },
  },
  inclusive: false,

  addAttributes() {
    return { raw: { default: null, rendered: false } }
  },

  parseHTML() {
    return [{
      tag: 'span[data-markdown-escape]',
      getAttrs: element => {
        const raw = element.getAttribute('data-markdown-escape') ?? ''
        const text = element.textContent
        return explicitEscape.test(raw) && text && text === raw[1]!.repeat(text.length) ? { raw } : false
      },
    }]
  },

  renderHTML({ mark }) {
    return ['span', { 'data-markdown-escape': mark.attrs.raw }, 0]
  },

  parseMarkdown(token, helpers) {
    return helpers.applyMark('markdownEscape', [helpers.createTextNode(token.text ?? '')], { raw: token.raw })
  },
})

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
    const initial = this.editor.options.content
    const markdown = this.editor.options.contentType === 'markdown' && typeof initial === 'string'
    if (markdown) this.editor.options.content = ''
    this.parent?.(event)
    const manager = this.storage.manager
    manager.registerExtension(CodeSpanOutput)

    installMarkdownLines(this.editor, manager)
    if (markdown) {
      const doc = manager.parse(initial)
      this.editor.options.content = doc.content?.length ? doc : initial
    }

    // Both standalone and marked text use the pinned MarkdownManager's text codec.
    const codec = manager as unknown as {
      escapeMarkdownSyntax(text: string): string
      encodeTextForMarkdown(text: string, node: JSONContent, parent?: JSONContent): string
    }
    // Keep comparisons and query strings readable, protecting HTML and entity syntax.
    codec.escapeMarkdownSyntax = text => text
      .replaceAll('&gt;', '>')
      .replace(/&lt;(?=[\s\d=])/g, '<')
      .replace(/&amp;(?![a-zA-Z][a-zA-Z0-9]*;|#(?:[0-9]+|[xX][a-fA-F0-9]+);)/g, '&')
    const encode = codec.encodeTextForMarkdown.bind(manager)
    codec.encodeTextForMarkdown = (text, node, parent) => {
      const raw = node.marks?.find(mark => mark.type === 'markdownEscape')?.attrs?.raw
      if (typeof raw === 'string' && explicitEscape.test(raw) && text &&
          [...text].every(char => char === raw[1])) return raw.repeat(text.length)
      const encoded = encode(text, node, parent)
      // A literal opener can otherwise pair with a delimiter on a later line.
      if (!node.marks?.length && encoded.includes('*') && parent?.type === 'paragraph' &&
          parent.content?.some(child => child.type === 'softBreak') &&
          parent.content.some(child => child.marks?.some(mark => mark.type === 'bold' || mark.type === 'italic'))) {
        return encoded.replace(/(?<![\\*])\*(?=[^\s*])/g, '\\*')
      }
      if (!node.marks?.some(mark => mark.type === 'link')) return encoded
      // Escape label brackets and backslashes that could consume a label delimiter.
      return encoded.replace(/\\(?=[\\[\]]|$)|[\[\]]/g, '\\$&')
    }

    const serialize = manager.serialize.bind(manager)
    // The renderer moves edge whitespace outside marks. Render code spans as
    // units to keep the padding inside the chosen delimiters.
    manager.serialize = doc => serialize(withCodeSpanOutput(doc))
  },
})
