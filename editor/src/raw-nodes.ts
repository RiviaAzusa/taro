import { mergeAttributes, Node, type MarkdownToken } from '@tiptap/core'
import { HardBreak } from '@tiptap/extension-hard-break'
import { NodeSelection } from '@tiptap/pm/state'
import { mermaidNodeView, openMermaidSource } from './mermaid/node-view.ts'

function withoutTrailingLineEndings(raw: string): string {
  return raw.replace(/(?:\r\n|\r|\n)+$/g, '')
}

function rawAttributes() {
  return { raw: { default: '' } }
}

function rawBlockHTML(name: string, raw: string) {
  const language = name === 'mermaidOrMathFence'
    ? 'mermaid / math'
    : name === 'mathBlock'
      ? 'math'
      : name === 'htmlBlock'
        ? 'html'
        : null
  return [
    'pre',
    mergeAttributes({
      class: 'raw-source-block',
      'data-raw-kind': name,
      'data-code-language': language,
    }),
    ['code', {}, raw],
  ] as const
}

export const MermaidOrMathFence = Node.create({
  name: 'mermaidOrMathFence',
  priority: 1200,
  group: 'block',
  atom: true,
  selectable: true,
  markdownTokenName: 'code',
  addAttributes: rawAttributes,
  parseHTML: () => [{ tag: 'pre[data-raw-kind="mermaidOrMathFence"]' }],
  parseMarkdown: token => {
    const language = String(token.lang ?? '').trim().split(/\s+/)[0]?.toLowerCase()
    if (token.type !== 'code' || (language !== 'mermaid' && language !== 'math')) return []
    return {
      type: 'mermaidOrMathFence',
      attrs: { raw: withoutTrailingLineEndings(token.raw ?? '') },
    }
  },
  addNodeView: () => mermaidNodeView,
  addKeyboardShortcuts() {
    return {
      'Mod-Enter': () => {
        const { view, isEditable } = this.editor
        const { selection } = view.state
        if (!isEditable || !(selection instanceof NodeSelection) || selection.node.type !== this.type) return false
        const block = view.nodeDOM(selection.from)
        if (!(block instanceof HTMLElement) || !block.classList.contains('mermaid-block')) return false
        block.dispatchEvent(new Event(openMermaidSource))
        return true
      },
    }
  },
  renderHTML: ({ node }) => rawBlockHTML('mermaidOrMathFence', String(node.attrs.raw)),
  renderMarkdown: node => String(node.attrs?.raw ?? ''),
})

export const MathBlock = Node.create({
  name: 'mathBlock',
  priority: 1150,
  group: 'block',
  atom: true,
  selectable: true,
  addAttributes: rawAttributes,
  parseHTML: () => [{ tag: 'pre[data-raw-kind="mathBlock"]' }],
  markdownTokenizer: {
    name: 'mathBlock',
    level: 'block',
    start: src => src.search(/^(?:\$\$|\\\[)/m),
    tokenize: src => {
      const match = /^(?:\$\$[\s\S]*?\$\$|\\\[[\s\S]*?\\\])(?:\r\n|\n|\r|$)/.exec(src)
      if (!match) return undefined
      return { type: 'mathBlock', raw: match[0] }
    },
  },
  parseMarkdown: token => ({
    type: 'mathBlock',
    attrs: { raw: withoutTrailingLineEndings(token.raw ?? '') },
  }),
  renderHTML: ({ node }) => rawBlockHTML('mathBlock', String(node.attrs.raw)),
  renderMarkdown: node => String(node.attrs?.raw ?? ''),
})

export const HtmlBlock = Node.create({
  name: 'htmlBlock',
  priority: 1150,
  group: 'block',
  atom: true,
  selectable: true,
  markdownTokenName: 'html',
  addAttributes: rawAttributes,
  parseHTML: () => [{ tag: 'pre[data-raw-kind="htmlBlock"]' }],
  parseMarkdown: token => {
    if (!token.block) return []
    return {
      type: 'htmlBlock',
      attrs: { raw: withoutTrailingLineEndings(token.raw ?? token.text ?? '') },
    }
  },
  renderHTML: ({ node }) => rawBlockHTML('htmlBlock', String(node.attrs.raw)),
  renderMarkdown: node => String(node.attrs?.raw ?? ''),
})

export const FootnoteDefinition = Node.create({
  name: 'footnoteDefinition',
  priority: 1150,
  group: 'block',
  atom: true,
  selectable: true,
  addAttributes: rawAttributes,
  parseHTML: () => [{ tag: 'pre[data-raw-kind="footnoteDefinition"]' }],
  markdownTokenizer: {
    name: 'footnoteDefinition',
    level: 'block',
    start: src => src.search(/^\[\^[^\]\s]+\]:/m),
    tokenize: src => {
      const firstLine = /^\[\^[^\]\s]+\]:[^\r\n]*(?:\r\n|\n|\r|$)/.exec(src)
      if (!firstLine) return undefined
      let consumed = firstLine[0]
      while (consumed.length < src.length) {
        const rest = src.slice(consumed.length)
        const continuation = /^(?:[ \t]+[^\r\n]*(?:\r\n|\n|\r|$)|[ \t]*(?:\r\n|\n|\r))/.exec(rest)
        if (!continuation) break
        consumed += continuation[0]
      }
      return { type: 'footnoteDefinition', raw: consumed }
    },
  },
  parseMarkdown: token => ({
    type: 'footnoteDefinition',
    attrs: { raw: withoutTrailingLineEndings(token.raw ?? '') },
  }),
  renderHTML: ({ node }) => rawBlockHTML('footnoteDefinition', String(node.attrs.raw)),
  renderMarkdown: node => String(node.attrs?.raw ?? ''),
})

function rawInlineNode(name: string, tokenName: string, displayTag: string) {
  return Node.create({
    name,
    priority: 1200,
    inline: true,
    group: 'inline',
    atom: true,
    selectable: true,
    markdownTokenName: tokenName,
    addAttributes: rawAttributes,
    parseHTML: () => [{ tag: `${displayTag}[data-raw-kind="${name}"]` }],
    parseMarkdown: (token: MarkdownToken) => ({
      type: name,
      attrs: { raw: token.raw ?? token.text ?? '' },
    }),
    renderHTML: ({ node }) => [
      displayTag,
      mergeAttributes({ class: 'raw-source-inline', 'data-raw-kind': name }),
      String(node.attrs.raw),
    ],
    renderMarkdown: node => String(node.attrs?.raw ?? ''),
  })
}

export const MathInline = rawInlineNode('mathInline', 'mathInline', 'code').extend({
  markdownTokenizer: {
    name: 'mathInline',
    level: 'inline',
    start: src => src.search(/\\\((?:\\.|[^)])+|(?<!\$)\$(?!\$)/),
    tokenize: src => {
      const match = /^(?:\$(?!\$)(?:\\[\s\S]|[^$\\\n])+\$|\\\((?:\\[\s\S]|[^)\\\n])+\\\))/.exec(src)
      return match ? { type: 'mathInline', raw: match[0] } : undefined
    },
  },
})

function scanHtmlTag(src: string): string | undefined {
  if (!/^<\/?[A-Za-z]/.test(src)) return undefined
  let quote = ''
  for (let index = 1; index < src.length; index += 1) {
    const character = src[index]!
    if (quote) {
      if (character === quote) quote = ''
    } else if (character === '"' || character === "'") {
      quote = character
    } else if (character === '>') {
      return src.slice(0, index + 1)
    }
  }
  return undefined
}

export const HtmlInline = rawInlineNode('htmlInline', 'htmlInline', 'span').extend({
  markdownTokenizer: {
    name: 'htmlInline',
    level: 'inline',
    start: src => src.search(/<\/?[A-Za-z]|<!|<\?/),
    tokenize: src => {
      const raw = /^<!--[\s\S]*?-->/.exec(src)?.[0]
        ?? /^<![^>]*>/.exec(src)?.[0]
        ?? /^<\?[\s\S]*?\?>/.exec(src)?.[0]
        ?? scanHtmlTag(src)
      return raw ? { type: 'htmlInline', raw } : undefined
    },
  },
})

export const FootnoteReference = rawInlineNode('footnoteReference', 'footnoteReference', 'sup').extend({
  markdownTokenizer: {
    name: 'footnoteReference',
    level: 'inline',
    start: src => src.indexOf('[^'),
    tokenize: src => {
      const match = /^\[\^[^\]\s]+\]/.exec(src)
      return match ? { type: 'footnoteReference', raw: match[0] } : undefined
    },
  },
})

function parseImageDestination(source: string): { href: string; title: string | null } {
  const input = source.trim()
  if (input.startsWith('<')) {
    const match = /^<([\s\S]*?)>([\s\S]*)$/.exec(input)
    if (match) {
      const rest = match[2]!.trim()
      const title = /^(?:"([^"]*)"|'([^']*)'|\(([^)]*)\))$/.exec(rest)
      return {
        href: match[1]!,
        title: rest ? (title?.[1] ?? title?.[2] ?? title?.[3] ?? null) : null,
      }
    }
  }
  const title = /\s+(?:"([^"]*)"|'([^']*)'|\(([^)]*)\))\s*$/.exec(input)
  if (!title) return { href: input, title: null }
  return {
    href: input.slice(0, title.index).trim(),
    title: title[1] ?? title[2] ?? title[3] ?? null,
  }
}

function tokenizeImage(src: string): MarkdownToken | undefined {
  if (!src.startsWith('![')) return undefined
  let altEnd = -1
  for (let index = 2; index < src.length; index += 1) {
    if (src[index] === '\\') {
      index += 1
    } else if (src[index] === ']') {
      altEnd = index
      break
    }
  }
  if (altEnd < 0 || src[altEnd + 1] !== '(') return undefined

  const destinationStart = altEnd + 2
  let depth = 1
  let quote = ''
  let angle = false
  for (let index = destinationStart; index < src.length; index += 1) {
    const character = src[index]!
    if (character === '\\') {
      index += 1
      continue
    }
    if (quote) {
      if (character === quote) quote = ''
      continue
    }
    if ((character === '"' || character === "'") && /\s/.test(src[index - 1] ?? '')) {
      quote = character
      continue
    }
    if (character === '<') angle = true
    if (character === '>') angle = false
    if (angle) continue
    if (character === '(') depth += 1
    if (character === ')') {
      depth -= 1
      if (depth === 0) {
        const destination = parseImageDestination(src.slice(destinationStart, index))
        return {
          type: 'image',
          raw: src.slice(0, index + 1),
          text: src.slice(2, altEnd),
          href: destination.href,
          title: destination.title,
        }
      }
    }
  }
  return undefined
}

export function markdownImageDestination(source: string): string {
  return /[\s()]/.test(source) ? `<${source.replace(/([<>])/g, '\\$1')}>` : source
}

export const MarkdownImage = Node.create({
  name: 'image',
  inline: true,
  group: 'inline',
  atom: true,
  draggable: true,
  markdownTokenName: 'image',
  markdownTokenizer: {
    name: 'image',
    level: 'inline',
    start: src => src.indexOf('!['),
    tokenize: src => tokenizeImage(src),
  },
  addAttributes() {
    return {
      src: { default: '' },
      alt: { default: '' },
      title: { default: null },
    }
  },
  parseHTML: () => [{
    tag: 'img[src]',
    getAttrs: element => ({
      src: element.getAttribute('src'),
      alt: element.getAttribute('alt'),
      title: element.getAttribute('title'),
    }),
  }],
  parseMarkdown: token => ({
    type: 'image',
    attrs: { src: token.href ?? '', alt: token.text ?? '', title: token.title ?? null },
  }),
  addNodeView() {
    return ({ HTMLAttributes }) => {
      const dom = document.createElement('span')
      const image = document.createElement('img')
      const mask = document.createElement('span')
      dom.className = 'image-block'
      dom.draggable = true
      image.loading = 'lazy'
      image.draggable = false
      for (const [name, value] of Object.entries(HTMLAttributes)) {
        if (value != null) image.setAttribute(name, String(value))
      }
      mask.className = 'image-mask'
      mask.setAttribute('aria-hidden', 'true')
      dom.append(image, mask)
      return { dom }
    }
  },
  renderHTML: ({ HTMLAttributes }) => ['img', mergeAttributes(HTMLAttributes, { loading: 'lazy' })],
  renderMarkdown: node => {
    const alt = String(node.attrs?.alt ?? '').replace(/([\\\]])/g, '\\$1')
    const originalSource = String(node.attrs?.src ?? '')
    const source = markdownImageDestination(originalSource)
    const title = node.attrs?.title == null
      ? ''
      : ` "${String(node.attrs.title).replace(/(["\\])/g, '\\$1')}"`
    return `![${alt}](${source}${title})`
  },
})

export const MarkdownSoftBreak = Node.create({
  name: 'softBreak',
  priority: 1250,
  inline: true,
  group: 'inline',
  selectable: false,
  markdownTokenName: 'softBreak',
  markdownTokenizer: {
    name: 'softBreak',
    level: 'inline',
    start: src => src.indexOf('\n'),
    tokenize: src => src.startsWith('\n') ? { type: 'softBreak', raw: '\n' } : undefined,
  },
  parseHTML: () => [{ tag: 'br[data-soft-break]' }],
  renderHTML: () => ['br', { 'data-soft-break': 'true' }],
  renderText: () => '\n',
  parseMarkdown: () => ({ type: 'softBreak' }),
  renderMarkdown: () => '\n',
})

export const MarkdownHardBreak = HardBreak.extend({
  addAttributes() {
    return { raw: { default: null, rendered: false } }
  },
  markdownTokenizer: {
    name: 'br',
    level: 'inline',
    start: src => src.search(/(?: {2,}|\\)(?:\r\n|\n|\r)/),
    tokenize: src => {
      const match = /^(?: {2,}|\\)(?:\r\n|\n|\r)/.exec(src)
      return match ? { type: 'br', raw: match[0] } : undefined
    },
  },
  parseMarkdown: token => ({
    type: 'hardBreak',
    attrs: { raw: token.raw ?? '  \n' },
  }),
  renderMarkdown: node => String(node.attrs?.raw ?? '  \n'),
})

export const rawMarkdownExtensions = [
  MarkdownSoftBreak,
  MarkdownHardBreak,
  MermaidOrMathFence,
  MathBlock,
  HtmlBlock,
  FootnoteDefinition,
  MathInline,
  HtmlInline,
  FootnoteReference,
  MarkdownImage,
]
