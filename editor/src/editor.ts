import { Editor } from '@tiptap/core'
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
    const output = this.parent?.(node, helpers, context) ?? ''
    if (node.content?.[0]?.content?.length || node.content?.[1]?.type !== 'codeBlock') {
      return output
    }
    return output.replace(/^([-*+]|\d+[.)]) (?:&nbsp;)?\n[ \t]+(?=`{3,})/, '$1 ')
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
}

export function createEditor(
  markdown: string,
  element: HTMLElement | null = null,
  options: CreateEditorOptions = {},
) {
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
