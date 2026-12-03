import { Editor, Extension, markInputRule, mergeAttributes, nodeInputRule, type JSONContent, type Mark, type Node as TiptapNode } from '@tiptap/core'
import CodeBlockLowlight, { type CodeBlockLowlightOptions } from '@tiptap/extension-code-block-lowlight'
import { NodeSelection, Plugin } from '@tiptap/pm/state'
import { Decoration, DecorationSet } from '@tiptap/pm/view'
import { ListItem, OrderedList, TaskItem, TaskList } from '@tiptap/extension-list'
import { Paragraph } from '@tiptap/extension-paragraph'
import { TableKit } from '@tiptap/extension-table'
import StarterKit from '@tiptap/starter-kit'
import { common, createLowlight } from 'lowlight'
import { copyPlainText, MarkdownClipboard } from './clipboard.ts'
import { EndOfDocument } from './end-of-document.ts'
import { Find } from './find.ts'
import { InlineCode, MarkdownWithCodeSpans, escapeParagraphBlockMarkers, exitMarkToRight } from './inline-code.ts'
import { editorStrings, localizeCodeCopyButton } from './language.ts'
import { BlockComposition } from './block-composition.ts'
import { isMermaidFence } from './mermaid/fence.ts'
import { rawMarkdownExtensions } from './raw-nodes.ts'
import { MarkdownTable, TableUX } from './table-ux.ts'
import { TabIndent } from './tab-indent.ts'

const IMEKeyGuard = Extension.create({
  name: 'imeKeyGuard',
  priority: 1400,

  addProseMirrorPlugins() {
    let endedAt = -Infinity
    return [new Plugin({
      props: {
        handleDOMEvents: {
          compositionstart() {
            endedAt = -Infinity
            return false
          },
          compositionend() {
            endedAt = performance.now()
            return false
          },
          keydown(view, event) {
            const confirmsComposition = event.isComposing || (event.keyCode === 229 &&
              (view.composing || performance.now() - endedAt < 500))
            endedAt = -Infinity
            if (!view.editable || !confirmsComposition || (event.key !== 'Enter' && event.key !== 'Tab')) {
              return false
            }
            event.preventDefault()
            return true
          },
        },
      },
    })]
  },
})

const lowlight = createLowlight(common)

// Text selections skip atom blocks, so mark the ones they span to keep the feedback stable.
const SpannedBlockHighlight = Extension.create({
  name: 'spannedBlockHighlight',

  addProseMirrorPlugins() {
    return [new Plugin({
      props: {
        decorations(state) {
          const { from, to, empty } = state.selection
          if (empty) return null
          const nodeSelection = state.selection instanceof NodeSelection ? state.selection.from : -1
          const decorations: Decoration[] = []
          state.doc.nodesBetween(from, to, (node, position) => {
            if (node.isAtom && !node.isInline && position !== nodeSelection) {
              decorations.push(Decoration.node(position, position + node.nodeSize, {
                class: 'taro-selected-block',
              }))
            }
          })
          return DecorationSet.create(state.doc, decorations)
        },
      },
    })]
  },
})

const thematicBreakInput = /^(?:(?:-{3,}|\*{3,}|_{3,})[ \t]|—-)$/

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
          return (extension as Mark).extend({
            addKeyboardShortcuts: () => ({}),
            addInputRules() {
              const find = extension.name === 'bold'
                ? /(?<![\\*])\*\*((?!\s)[^*]*[^*\s])\*\*$/u
                : /(?<![\\*])\*((?!\s)[^*]*[^*\s])\*$/u
              const [, underscore] = this.parent?.() ?? []
              const star = markInputRule({ find, type: this.type })
              return underscore ? [star, underscore] : [star]
            },
          })
        case 'horizontalRule':
          return (extension as TiptapNode).extend({
            addInputRules() {
              return [nodeInputRule({ find: thematicBreakInput, type: this.type })]
            },
            addKeyboardShortcuts() {
              return {
                Enter: () => {
                  const { state, view } = this.editor
                  const { empty, $head } = state.selection
                  if (!empty || $head.parent.type !== state.schema.nodes.paragraph || $head.nodeAfter ||
                      !thematicBreakInput.test(`${$head.parent.textContent} `)) return false
                  const { pos } = $head
                  return Boolean(view.someProp('handleTextInput', handle =>
                    handle(view, pos, pos, ' ', () => state.tr.insertText(' '))))
                },
              }
            },
          })
        case 'link':
          return (extension as Mark).extend({
            exitable: false,
            addKeyboardShortcuts() {
              return { ...this.parent?.(), ArrowRight: () => exitMarkToRight(this.editor, this.type) }
            },
          })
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

const MarkdownTaskList = TaskList.extend({
  addKeyboardShortcuts: () => ({}),
  // Run ahead of the default list handlers (priority 100) to split mixed GFM
  // list tokens into task and bullet lists before BulletList claims them.
  priority: 110,
  markdownTokenName: 'list',
  markdownTokenizer: {
    name: 'taskList',
    level: 'block',
    start: () => -1,
    tokenize: () => undefined,
  },
  parseMarkdown(token, helpers) {
    if (token.ordered || !token.items?.length) return []

    const items = token.items.map(item => {
      if (item.task) return { item, checked: Boolean(item.checked), prefix: '' }

      // Marked only sets `task` if the checkbox is followed by non-blank text.
      const inlines = item.tokens?.[0]?.tokens
      const first = inlines?.[0]
      const marker = first?.type === 'text' ? /^\[([ xX])\](?:[ \t]+|$)/.exec(first.raw ?? '') : null
      if (!marker || (marker[0].endsWith(']') && inlines?.length !== 1)) {
        return { item, checked: null, prefix: '' }
      }
      return { item, checked: marker[1]?.toLowerCase() === 'x', prefix: marker[0] }
    })
    if (items.every(({ checked }) => checked === null)) return []

    const lists: { type: 'taskList' | 'bulletList'; content: JSONContent[] }[] = []
    for (const { item, checked, prefix } of items) {
      const type = checked === null ? 'bulletList' : 'taskList'
      let list = lists.at(-1)
      if (list?.type !== type) {
        list = { type, content: [] }
        lists.push(list)
      }
      if (checked === null) {
        list.content.push(...helpers.parseChildren([item]))
        continue
      }

      // Marked puts the checkbox inside the leading paragraph for loose lists,
      // and before the leading text block for tight lists.
      const blocks = (item.tokens ?? []).filter(block => block.type !== 'checkbox').map((block, index) => {
        if (block.type !== 'paragraph' && block.type !== 'text') return block
        const tokens = block.tokens?.filter(inline => inline.type !== 'checkbox')
        const first = tokens?.[0]
        if (index === 0 && prefix && tokens && first) {
          const text = first.text?.slice(prefix.length)
          if (text) tokens[0] = { ...first, text, raw: first.raw?.slice(prefix.length) }
          else tokens.shift()
        }
        return { ...block, type: 'paragraph', tokens }
      })
      const content = helpers.parseChildren(blocks)
      if (content[0]?.type !== 'paragraph') content.unshift({ type: 'paragraph' })
      list.content.push({ type: 'taskItem', attrs: { checked }, content })
    }
    return lists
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
    return escapeParagraphBlockMarkers(markdown).replace(/^ +/, spaces => '&#32;'.repeat(spaces.length))
  },
})

const codeCopyIcons = `<svg viewBox="0 0 16 16" fill="none" stroke="currentColor"
  stroke-width="1.25" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
  <g class="code-copy-icon"><rect x="5.5" y="5.5" width="8" height="8" rx="1.5"/>
    <path d="M10.5 3H4.5A1.5 1.5 0 0 0 3 4.5v6"/></g>
  <path class="code-copied-icon" d="m3.5 8 3 3 6-6"/>
</svg>`

export const FencedCodeBlock = CodeBlockLowlight.extend<CodeBlockLowlightOptions & {
  onCopyCode?: (text: string) => boolean
}>({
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
    return ({ node, HTMLAttributes, getPos, editor }) => {
      const pre = document.createElement('pre')
      const toolbar = document.createElement('div')
      const trigger = document.createElement('span')
      const copy = document.createElement('button')
      const code = document.createElement('code')
      let copyTimer: ReturnType<typeof setTimeout> | undefined
      let destroyed = false

      Object.entries(mergeAttributes(this.options.HTMLAttributes, HTMLAttributes)).forEach(([name, value]) => {
        if (value !== null && value !== undefined) pre.setAttribute(name, String(value))
      })
      trigger.setAttribute('data-code-language-trigger', '')
      trigger.setAttribute('contenteditable', 'false')
      trigger.setAttribute('aria-label', editorStrings().setCodeLanguage)
      toolbar.className = 'code-toolbar'
      toolbar.contentEditable = 'false'
      copy.type = 'button'
      copy.className = 'code-copy'
      copy.innerHTML = codeCopyIcons
      localizeCodeCopyButton(copy)
      copy.addEventListener('mousedown', event => event.preventDefault())
      copy.addEventListener('click', async () => {
        try {
          const pos = getPos()
          if (typeof pos !== 'number') return
          const current = editor.state.doc.nodeAt(pos)
          if (current?.type !== this.type) return
          if (!await copyPlainText(current.textContent, this.options.onCopyCode) || destroyed) return
          clearTimeout(copyTimer)
          copy.dataset.copied = 'true'
          localizeCodeCopyButton(copy)
          copyTimer = setTimeout(() => {
            delete copy.dataset.copied
            localizeCodeCopyButton(copy)
          }, 1500)
        } catch {
          // Clipboard and host failures leave the copy button available to retry.
        }
      })
      toolbar.append(trigger, copy)
      pre.append(toolbar, code)

      const syncLanguage = (currentNode: typeof node) => {
        const language = typeof currentNode.attrs.language === 'string' ? currentNode.attrs.language : ''
        if (language) pre.dataset.codeLanguage = language
        else delete pre.dataset.codeLanguage
        trigger.className = `code-language${language ? '' : ' is-empty'}`
        trigger.textContent = language || editorStrings().plainText
        if (language) trigger.dataset.codeLanguage = language
        else delete trigger.dataset.codeLanguage
        if (language) code.setAttribute('class', this.options.languageClassPrefix + language)
        else code.removeAttribute('class')
      }
      syncLanguage(node)

      return {
        dom: pre,
        contentDOM: code,
        update: updatedNode => {
          if (updatedNode.type !== this.type || pre.childNodes.length !== 2 ||
              pre.firstChild !== toolbar || pre.lastChild !== code) return false
          syncLanguage(updatedNode)
          return true
        },
        stopEvent: event => event.target instanceof Node && copy.contains(event.target),
        ignoreMutation: mutation => toolbar.contains(mutation.target) ||
          (mutation.type === 'attributes' && (mutation.target === pre || mutation.target === code)),
        destroy: () => {
          destroyed = true
          clearTimeout(copyTimer)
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
  onCopyCode?: (text: string) => boolean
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
      SpannedBlockHighlight,
      EndOfDocument,
      InlineCode,
      FencedCodeBlock.configure({ lowlight, onCopyCode: options.onCopyCode }),
      MarkdownListItem,
      BlockComposition,
      CommonMarkOrderedList,
      TableKit.configure({ table: false }),
      MarkdownTable,
      TableUX,
      TabIndent,
      MarkdownTaskList,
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
