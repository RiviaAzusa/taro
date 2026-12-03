import { Editor, Extension, mergeAttributes } from '@tiptap/core'
import CodeBlockLowlight from '@tiptap/extension-code-block-lowlight'
import { Plugin } from '@tiptap/pm/state'
import { ListItem, OrderedList, TaskItem, TaskList } from '@tiptap/extension-list'
import { Paragraph } from '@tiptap/extension-paragraph'
import { TableKit } from '@tiptap/extension-table'
import StarterKit from '@tiptap/starter-kit'
import { common, createLowlight } from 'lowlight'
import { MarkdownClipboard } from './clipboard.ts'
import { EndOfDocument } from './end-of-document.ts'
import { Find } from './find.ts'
import { InlineCode, MarkdownWithCodeSpans } from './inline-code.ts'
import { editorStrings } from './language.ts'
import { isMermaidFence } from './mermaid/fence.ts'
import { ListComposition } from './list-composition.ts'
import { rawMarkdownExtensions } from './raw-nodes.ts'
import { MarkdownTable, TableUX } from './table-ux.ts'
import { TabIndent } from './tab-indent.ts'

const IMEKeyGuard = Extension.create({
  name: 'imeKeyGuard',
  priority: 1400,

  addProseMirrorPlugins() {
    return [new Plugin({
      props: {
        handleDOMEvents: {
          keydown(view, event) {
            if (event.key !== 'Enter' && event.key !== 'Tab') return false
            // WebKit can emit keyCode 229 after compositionend for an IME-handled key.
            if (!view.editable || (!event.isComposing && event.keyCode !== 229)) return false
            event.preventDefault()
            return true
          },
        },
      },
    })]
  },
})

const lowlight = createLowlight(common)

const nativeRichTextFormatting = new Set([
  'formatBold', 'formatItalic', 'formatUnderline', 'formatStrikeThrough',
  'formatSuperscript', 'formatSubscript',
  'formatJustifyFull', 'formatJustifyCenter', 'formatJustifyRight', 'formatJustifyLeft',
  'formatFontColor', 'formatFontName', 'formatBackColor', 'formatRemove',
  'formatSetBlockTextDirection', 'formatSetInlineTextDirection',
])

// Format commands are dispatched by the native menu. Keep the schema,
// commands and input rules, and leave structural editing keys in place.
const NativeMenuStarterKit = StarterKit.extend({
  addExtensions() {
    return (this.parent?.() ?? []).map(extension => {
      switch (extension.name) {
        case 'bold':
        case 'italic':
        case 'strike':
        case 'heading':
        case 'bulletList':
          return extension.extend({ addKeyboardShortcuts: () => ({}) })
        case 'blockquote':
          return extension.extend({
            addKeyboardShortcuts() {
              const shortcuts = { ...this.parent?.() }
              delete shortcuts['Mod-Shift-b']
              return shortcuts
            },
          })
        case 'undoRedo':
          return extension.extend({
            addKeyboardShortcuts() {
              const shortcuts = { ...this.parent?.() }
              delete shortcuts['Mod-y']
              return shortcuts
            },
          })
        default:
          return extension
      }
    })
  },
})

// Tiptap's lettered-list tokenizer adds one space to fenced code on each parse.
// CommonMark's numeric lists already cover the document format supported here.
export const CommonMarkOrderedList = OrderedList.extend({
  addKeyboardShortcuts: () => ({}),
  markdownTokenizer: {
    name: 'orderedList',
    level: 'block',
    start: () => -1,
    tokenize: () => undefined,
  },
  parseMarkdown: (token, helpers) => {
    if (token.type !== 'list' || !token.ordered) return []
    return {
      type: 'orderedList',
      attrs: { start: token.start ?? 1 },
      content: helpers.parseChildren(token.items ?? []),
    }
  },
})

function matchFenceMarker(line: string): { char: string; length: number; rest: string; indent: number } | null {
  const stripped = line.replace(/^(?:[ \t]*>(?:[ \t]?)|[ \t]*(?:[-*+]|\d+[.)])[ \t]+)*/g, '')
  const match = stripped.match(/^([ \t]*)(`{3,}|~{3,})(.*)$/)
  const marker = match?.[2]
  if (!marker) return null
  const prefixLength = line.length - stripped.length + (match[1]?.length ?? 0)
  return { char: marker.charAt(0), length: marker.length, rest: match[3] ?? '', indent: prefixLength }
}

function trimBlankLinesOutsideFences(text: string): string {
  let fenceChar = ''
  let fenceLength = 0
  let fenceIndent = 0
  return text
    .split('\n')
    .map(line => {
      const fence = matchFenceMarker(line)
      if (!fenceChar && fence) {
        fenceChar = fence.char
        fenceLength = fence.length
        fenceIndent = fence.indent
        return line
      }
      if (fenceChar) {
        if (fence && fence.char === fenceChar && fence.length >= fenceLength && !fence.rest.trim()) {
          fenceChar = ''
          fenceLength = 0
          fenceIndent = 0
          return line
        }
        // Only strip list-indentation padding on truly empty code lines; preserve intentional code whitespace.
        if (!line.trim() && line.length <= fenceIndent) return ''
        return line
      }
      return line.trim() ? line : ''
    })
    .join('\n')
}

function hasUnsafeNestedLink(markdown: string): boolean {
  let fenceChar = ''
  let fenceLength = 0
  for (const line of markdown.split('\n')) {
    const fence = matchFenceMarker(line)
    if (!fenceChar && fence) {
      fenceChar = fence.char
      fenceLength = fence.length
      continue
    }
    if (fenceChar) {
      if (fence && fence.char === fenceChar && fence.length >= fenceLength && !fence.rest.trim()) {
        fenceChar = ''
        fenceLength = 0
      }
      continue
    }
    // Strip inline code spans and backslash-escaped brackets before testing.
    const plain = line.replace(/(`+)[^`]*?\1/g, '').replace(/\\[\[\]()]/g, '')
    if (/\[\[[^\]\n]+\]\([^)\n]+\)\]\([^)\n]+\)/.test(plain)) return true
  }
  return false
}

// A code-only list item has an empty paragraph before its code block. Move the
// opening fence onto the marker line so Markdown readers retain the list item.
export const MarkdownListItem = ListItem.extend({
  renderMarkdown(node, helpers, context) {
    let output = this.parent?.(node, helpers, context) ?? ''
    const hasLeadingText = Boolean(node.content?.[0]?.content?.length)
    const next = node.content?.[1]
    const hasCodeBlock = next?.type === 'codeBlock'
      || (next?.type === 'mermaidOrMathFence' && isMermaidFence(String(next.attrs?.raw)))
    if (hasLeadingText && next?.type === 'codeBlock') {
      output = output.replace(/\n(?=[ \t]+(?:`{3,}|~{3,}))/, '\n\n')
    } else if (!hasLeadingText && hasCodeBlock) {
      output = output.replace(/^([-*+]|\d+[.)]) (?:&nbsp;)?\n[ \t]+(?=`{3,}|~{3,})/, '$1 ')
    }
    return trimBlankLinesOutsideFences(output)
  },
})

export const MarkdownParagraph = Paragraph.extend({
  // ProseMirror fills block+ with the first generatable block in schema order.
  // Keep the raw fence parser ahead of the regular code fence parser.
  priority: 1300,
  parseMarkdown(token, helpers) {
    if (token.tokens?.length === 1 && token.tokens[0]?.type === 'image') {
      return { type: 'paragraph', content: helpers.parseInline(token.tokens) }
    }
    return this.parent?.(token, helpers) ?? []
  },
  renderMarkdown(node, helpers, context) {
    const markdown = this.parent?.(node, helpers, context) ?? ''
    // Four leading spaces would turn the paragraph into an indented code block.
    return markdown.replace(/^ +/, spaces => '&#32;'.repeat(spaces.length))
  },
})

export const FencedCodeBlock = CodeBlockLowlight.extend({
  addKeyboardShortcuts() {
    const shortcuts = { ...this.parent?.() }
    delete shortcuts['Mod-Alt-c']
    return {
      ...shortcuts,
      Backspace: () => {
        const { empty, $head } = this.editor.state.selection
        if (!empty || $head.parent.type !== this.type || $head.parentOffset !== 0) return false
        if ($head.parent.content.size === 0) this.editor.commands.setParagraph()
        return true
      },
    }
  },
  renderHTML({ node, HTMLAttributes }) {
    const language = typeof node.attrs.language === 'string' ? node.attrs.language : ''
    return [
      'pre',
      mergeAttributes(this.options.HTMLAttributes, HTMLAttributes, {
        'data-code-language': language || null,
      }),
      [
        'code',
        {
          class: language
            ? this.options.languageClassPrefix + language
            : null,
        },
        0,
      ],
    ]
  },
  addNodeView() {
    return ({ node, HTMLAttributes }) => {
      const pre = document.createElement('pre')
      const trigger = document.createElement('span')
      const code = document.createElement('code')

      Object.entries(mergeAttributes(this.options.HTMLAttributes, HTMLAttributes)).forEach(([name, value]) => {
        if (value !== null && value !== undefined) pre.setAttribute(name, String(value))
      })
      trigger.setAttribute('data-code-language-trigger', '')
      trigger.setAttribute('contenteditable', 'false')
      trigger.setAttribute('aria-label', editorStrings().setCodeLanguage)
      pre.append(trigger, code)

      const syncLanguage = (currentNode: typeof node) => {
        const language = typeof currentNode.attrs.language === 'string' ? currentNode.attrs.language : ''
        if (language) pre.dataset.codeLanguage = language
        else delete pre.dataset.codeLanguage
        trigger.className = `code-language${language ? '' : ' is-empty'}`
        trigger.textContent = language || 'Plain Text'
        if (language) code.setAttribute('class', this.options.languageClassPrefix + language)
        else code.removeAttribute('class')
      }
      syncLanguage(node)

      return {
        dom: pre,
        contentDOM: code,
        update: updatedNode => {
          if (updatedNode.type !== this.type) return false
          syncLanguage(updatedNode)
          return true
        },
        ignoreMutation: mutation => {
          if (trigger.contains(mutation.target)) return true
          if (code.contains(mutation.target)) return mutation.type === 'attributes'
          return true
        },
      }
    }
  },
  renderMarkdown(node) {
    const code = node.content?.map(child => child.text ?? '').join('') ?? ''
    const fenceLength = (code.match(/`{3,}/g) ?? []).reduce(
      (length, run) => Math.max(length, run.length + 1),
      3,
    )
    const fence = '`'.repeat(fenceLength)
    return `${fence}${node.attrs?.language ?? ''}\n${code}\n${fence}`
  },
})

export interface CreateEditorOptions {
  editable?: boolean
  onUpdate?: (editor: Editor) => void
  onSelectionUpdate?: (editor: Editor) => void
  onTransaction?: (editor: Editor) => void
  onContentError?: (error: Error) => void
}

export function createEditor(
  markdown: string,
  element: HTMLElement | null = null,
  options: CreateEditorOptions = {},
) {
  if (hasUnsafeNestedLink(markdown)) {
    throw new Error('Nested link markup requires source mode')
  }
  const content = markdown.trim() ? markdown : { type: 'doc', content: [{ type: 'paragraph' }] }
  return new Editor({
    element,
    content,
    contentType: typeof content === 'string' ? 'markdown' : 'json',
    editable: options.editable ?? true,
    enableContentCheck: true,
    extensions: [
      NativeMenuStarterKit.configure({
        code: false,
        codeBlock: false,
        hardBreak: false,
        paragraph: false,
        orderedList: false,
        listItem: false,
        link: { openOnClick: false },
        trailingNode: false,
        underline: false,
      }),
      MarkdownParagraph,
      IMEKeyGuard,
      EndOfDocument,
      InlineCode,
      FencedCodeBlock.configure({ lowlight }),
      MarkdownListItem,
      ListComposition,
      CommonMarkOrderedList,
      TableKit.configure({ table: false }),
      MarkdownTable,
      TableUX,
      TabIndent,
      TaskList.extend({ addKeyboardShortcuts: () => ({}) }),
      TaskItem.configure({ nested: true }),
      ...rawMarkdownExtensions,
      Find,
      MarkdownWithCodeSpans.configure({ markedOptions: { gfm: true } }),
      MarkdownClipboard,
    ],
    editorProps: {
      handleDOMEvents: {
        // WebKit can apply rich-text formatting without a ProseMirror keymap.
        beforeinput: (_view, event) => {
          if (!nativeRichTextFormatting.has(event.inputType)) return false
          event.preventDefault()
          return true
        },
      },
      attributes: {
        'aria-label': editorStrings().editor,
        'aria-multiline': 'true',
        role: 'textbox',
      },
    },
    onUpdate: ({ editor }) => options.onUpdate?.(editor),
    onSelectionUpdate: ({ editor }) => options.onSelectionUpdate?.(editor),
    onTransaction: ({ editor }) => options.onTransaction?.(editor),
    onContentError: ({ error }) => options.onContentError?.(error),
  })
}
