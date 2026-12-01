import { Editor, mergeAttributes } from '@tiptap/core'
import CodeBlockLowlight from '@tiptap/extension-code-block-lowlight'
import { ListItem, OrderedList, TaskItem, TaskList } from '@tiptap/extension-list'
import { Paragraph } from '@tiptap/extension-paragraph'
import { TableKit } from '@tiptap/extension-table'
import { Markdown } from '@tiptap/markdown'
import StarterKit from '@tiptap/starter-kit'
import { common, createLowlight } from 'lowlight'
import { Find } from './find.ts'
import { rawMarkdownExtensions } from './raw-nodes.ts'

const lowlight = createLowlight(common)

// Tiptap's lettered-list tokenizer adds one space to fenced code on each parse.
// CommonMark's numeric lists already cover the document format supported here.
export const CommonMarkOrderedList = OrderedList.extend({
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

// A code-only list item has an empty paragraph before its code block. Move the
// opening fence onto the marker line so Markdown readers retain the list item.
export const MarkdownListItem = ListItem.extend({
  renderMarkdown(node, helpers, context) {
    let output = this.parent?.(node, helpers, context) ?? ''
    const hasLeadingText = Boolean(node.content?.[0]?.content?.length)
    const hasCodeBlock = node.content?.[1]?.type === 'codeBlock'
    if (hasLeadingText && hasCodeBlock) {
      output = output.replace(/\n(?=[ \t]+`{3,})/, '\n\n')
    } else if (!hasLeadingText && hasCodeBlock) {
      output = output.replace(/^([-*+]|\d+[.)]) (?:&nbsp;)?\n[ \t]+(?=`{3,})/, '$1 ')
    }
    return output.split('\n').map(line => line.trim() ? line : '').join('\n')
  },
})

export const MarkdownParagraph = Paragraph.extend({
  parseMarkdown(token, helpers) {
    if (token.tokens?.length === 1 && token.tokens[0]?.type === 'image') {
      return { type: 'paragraph', content: helpers.parseInline(token.tokens) }
    }
    return this.parent?.(token, helpers) ?? []
  },
})

export const FencedCodeBlock = CodeBlockLowlight.extend({
  renderHTML({ node, HTMLAttributes }) {
    return [
      'pre',
      mergeAttributes(this.options.HTMLAttributes, HTMLAttributes, {
        'data-code-language': node.attrs.language || null,
      }),
      [
        'code',
        {
          class: node.attrs.language
            ? this.options.languageClassPrefix + node.attrs.language
            : null,
        },
        0,
      ],
    ]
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
  if (/\[\[[^\]\n]+\]\([^)\n]+\)\]\([^)\n]+\)/.test(markdown)) {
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
      StarterKit.configure({
        codeBlock: false,
        hardBreak: false,
        paragraph: false,
        orderedList: false,
        listItem: false,
        link: { openOnClick: false },
        trailingNode: false,
      }),
      MarkdownParagraph,
      FencedCodeBlock.configure({ lowlight }),
      MarkdownListItem,
      CommonMarkOrderedList,
      TableKit,
      TaskList,
      TaskItem.configure({ nested: true }),
      ...rawMarkdownExtensions,
      Find,
      Markdown.configure({ markedOptions: { gfm: true } }),
    ],
    editorProps: {
      attributes: {
        'aria-label': 'Markdown 编辑器',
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

export function validateRoundtrip(editor: Editor): boolean {
  let reparsed: Editor | undefined
  let serializedAgain: Editor | undefined
  try {
    const markdown = editor.getMarkdown()
    reparsed = createEditor(markdown)
    const secondMarkdown = reparsed.getMarkdown()
    serializedAgain = createEditor(secondMarkdown)
    return markdown === secondMarkdown
      && JSON.stringify(reparsed.getJSON()) === JSON.stringify(serializedAgain.getJSON())
  } catch {
    return false
  } finally {
    reparsed?.destroy()
    serializedAgain?.destroy()
  }
}
