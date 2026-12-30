import type { Editor, JSONContent } from '@tiptap/core'
import { closeHistory } from '@tiptap/pm/history'
import { DOMParser, Fragment, Slice, type Node as ProseMirrorNode, type Schema } from '@tiptap/pm/model'
import { Selection, type EditorState, type Transaction } from '@tiptap/pm/state'
import { CellSelection, handlePaste as pasteIntoTable, isInTable } from '@tiptap/pm/tables'
import { isVirtualEnd } from './end-of-document.ts'

export const taroClipboardAttribute = 'data-taro-clipboard'

const discarded = 'script, style, meta, link, noscript, svg, iframe, object, embed, template, head, title'
const elements = new Set(
  'h1 h2 h3 h4 h5 h6 p div br li blockquote table thead tbody tfoot tr th td hr a img strong em s code'.split(' '),
)
const aliases = new Map([
  ['b', 'strong'], ['i', 'em'], ['del', 's'], ['strike', 's'],
  ['article', 'div'], ['aside', 'div'], ['section', 'div'], ['main', 'div'], ['figure', 'div'],
  ['figcaption', 'div'], ['header', 'div'], ['footer', 'div'],
])
const sourceWrappers = 'div, span, br, font, p'
const monospace = /monospace|menlo|monaco|consolas|courier|sf mono/i
const bareURL = /^https?:\/\/[^\s<>"']+$/i

function htmlContainer(document: Document, html: string): DocumentFragment {
  // Template contents stay inert while styles, scripts and URLs are inspected.
  const template = document.createElement('template')
  template.innerHTML = html
  return template.content
}

function plainText(element: Element | DocumentFragment): string {
  let text = ''
  for (const child of Array.from(element.childNodes)) {
    if (child.nodeType === Node.TEXT_NODE) text += child.nodeValue ?? ''
    if (child.nodeType !== Node.ELEMENT_NODE) continue
    const tag = child as Element
    if (tag.matches(discarded)) continue
    if (tag.localName === 'br') text += '\n'
    else if (tag.matches('div, p')) {
      if (text && !text.endsWith('\n')) text += '\n'
      text += plainText(tag)
      if (tag.nextSibling && !text.endsWith('\n')) text += '\n'
    } else text += plainText(tag)
  }
  return text.replaceAll('\u00a0', ' ')
}

function safeURL(value: string | null, image: boolean): string | null {
  const url = value?.trim()
  if (!url || /[\u0000-\u001f\u007f]/.test(url)) return null
  const scheme = /^([a-z][a-z\d+.-]*):/i.exec(url)?.[1]?.toLowerCase()
  if (!scheme || ['http', 'https'].includes(scheme)) return url
  if (!image && ['mailto', 'tel'].includes(scheme)) return url
  if (image && /^data:image\/(?:png|jpeg|gif|webp|avif);base64,/i.test(url)) return url
  return null
}

function appendList(source: Element, target: ParentNode, document: Document) {
  const ordered = source.localName === 'ol'
  const start = source.getAttribute('start') ?? ''
  const firstNumber = /^\d{1,9}$/.test(start) ? Number(start) : 1
  let index = 0
  let list: HTMLElement | undefined
  for (const child of Array.from(source.childNodes)) {
    if (!(child instanceof Element) || child.localName !== 'li') {
      const extra = document.createDocumentFragment()
      appendClean(child, extra, document)
      if (extra.childElementCount || extra.textContent?.trim()) {
        list = undefined
        target.append(extra)
      }
      continue
    }
    const item = child
    const checkbox = Array.from(item.querySelectorAll('input[type=checkbox]'))
      .find(input => input.closest('li') === item)
    const checked = checkbox?.hasAttribute('checked') ??
      (item.matches('[data-type=taskItem]') ? item.getAttribute('data-checked') === 'true' : undefined)
    const task = checked !== undefined
    // TipTap task lists can only contain task items. Keep mixed list runs in
    // order and retain the starting number of each ordinary ordered run.
    if (!list || (list.dataset.type === 'taskList') !== task) {
      list = document.createElement(ordered && !task ? 'ol' : 'ul')
      if (task) list.dataset.type = 'taskList'
      if (ordered && !task) list.setAttribute('start', String(firstNumber + index))
      target.append(list)
    }
    const clean = list.appendChild(document.createElement('li'))
    if (task) {
      clean.dataset.type = 'taskItem'
      clean.dataset.checked = String(checked)
    }
    appendChildren(item, clean, document)
    index += 1
  }
}

function appendChildren(source: Element | DocumentFragment, target: ParentNode, document: Document) {
  for (const child of Array.from(source.childNodes)) appendClean(child, target, document)
}

function appendClean(source: Node, target: ParentNode, document: Document) {
  if (source.nodeType === Node.TEXT_NODE) {
    target.append((source.nodeValue ?? '').replaceAll('\u00a0', ' '))
    return
  }
  if (source.nodeType !== Node.ELEMENT_NODE) return

  const element = source as HTMLElement
  if (!element.style || element.matches(discarded) || element.hasAttribute('hidden') ||
      element.style.display === 'none' || element.style.visibility === 'hidden' ||
      element.matches('input, button, select, textarea, .ProseMirror-trailingBreak')) return

  const { fontWeight, fontStyle, textDecoration, textDecorationLine } = element.style
  let tag = aliases.get(element.localName) ?? element.localName
  if ((tag === 'strong' && (fontWeight === 'normal' || /^\d+$/.test(fontWeight) && Number(fontWeight) < 600)) ||
      (tag === 'em' && fontStyle === 'normal')) tag = 'span'
  if (tag === 'pre') {
    const pre = document.createElement('pre')
    const code = pre.appendChild(document.createElement('code'))
    const classes = [element, element.querySelector('code')].map(node => node?.className ?? '').join(' ')
    const language = /(?:^|\s)(?:language|lang)-([\w+#.-]+)(?=\s|$)/i.exec(classes)?.[1] ??
      element.getAttribute('data-code-language')
    if (language && /^[\w+#.-]+$/.test(language)) code.className = `language-${language}`
    code.textContent = plainText(element)
    target.append(pre)
    return
  }

  if (tag === 'ul' || tag === 'ol') {
    appendList(element, target, document)
    return
  }

  const clean = elements.has(tag) ? document.createElement(tag) : null
  if (tag === 'img') {
    const src = safeURL(element.getAttribute('src'), true)
    if (!src || !clean) {
      target.append(element.getAttribute('alt') ?? '')
      return
    }
    clean.setAttribute('src', src)
    clean.setAttribute('alt', element.getAttribute('alt') ?? '')
  }
  if (tag === 'a' && clean) {
    const href = safeURL(element.getAttribute('href'), false)
    if (href) clean.setAttribute('href', href)
  }
  if (clean && (tag === 'img' || tag === 'a') && element.hasAttribute('title')) {
    clean.setAttribute('title', element.getAttribute('title')!)
  }
  if ((tag === 'th' || tag === 'td') && clean) {
    const align = element.style.textAlign || element.getAttribute('align')
    if (align === 'left' || align === 'right' || align === 'center') clean.setAttribute('align', align)
  }

  const content = document.createDocumentFragment()
  appendChildren(element, content, document)
  if (tag === 'th' || tag === 'td') {
    // GFM table cells contain inline content on a single line.
    for (const block of content.querySelectorAll('br, p, div, h1, h2, h3, h4, h5, h6, blockquote, ul, ol, li, hr, pre')) {
      block.replaceWith(' ', ...block.childNodes, ' ')
    }
  }
  let styled: ParentNode = clean ?? target
  if (tag !== 'code' && content.childNodes.length) {
    const marks = [
      (fontWeight === 'bold' || fontWeight === 'bolder' || Number(fontWeight) >= 600) && 'strong',
      /^(italic|oblique)/.test(fontStyle) && 'em',
      /(?:^|\s)line-through(?:\s|$)/.test(textDecorationLine || textDecoration) && 's',
    ]
    for (const mark of marks) {
      if (!mark || mark === tag) continue
      const wrapper = document.createElement(mark)
      styled.append(wrapper)
      styled = wrapper
    }
  }
  styled.append(content)
  if (clean && (tag !== 'div' || clean.childElementCount || clean.textContent?.trim())) target.append(clean)
}

function cleanHTML(document: Document, html: DocumentFragment, schema: Schema): Fragment {
  const container = document.createElement('div')
  appendChildren(html, container, document)
  for (const block of [container, ...container.querySelectorAll('p, div, h1, h2, h3, h4, h5, h6, li, blockquote')]) {
    // Inline wrappers and formatting whitespace can follow a clipboard placeholder.
    const children = document.createTreeWalker(block, NodeFilter.SHOW_ELEMENT | NodeFilter.SHOW_TEXT, {
      acceptNode(node) {
        if (node instanceof Element) return node.matches('a, strong, em, s, code')
          ? NodeFilter.FILTER_SKIP : NodeFilter.FILTER_ACCEPT
        return node.textContent?.trim() ? NodeFilter.FILTER_ACCEPT : NodeFilter.FILTER_REJECT
      },
    })
    const last = children.lastChild()
    if (last instanceof HTMLBRElement) last.remove()
  }
  return DOMParser.fromSchema(schema).parseSlice(container).content
}

function markdownContent(editor: Editor, text: string): JSONContent[] {
  return editor.markdown!.parse(text).content ?? []
}

// Prefer HTML semantics unless the clipboard identifies its producer or the
// entire fragment is wrapped as highlighted source. Rendered <pre> is a code block.
function isSourceHTML(html: DocumentFragment): boolean {
  const copied = html.querySelector('[' + taroClipboardAttribute + ']')
  if (copied) return !copied.matches('tr, td, th')
  if (html.querySelector('[data-vscode-editor-data], [id="vscode-editor-data"], meta[name="vscode-editor-data"]')) return true
  const wrappers = Array.from(html.querySelectorAll('*')).filter(element => !element.matches(discarded))
  if (wrappers.some(element => !element.matches(sourceWrappers))) return false
  const text = plainText(html).trim()
  return Boolean(text) && wrappers.some(element => {
    const { style } = element as HTMLElement
    return monospace.test(style.fontFamily) && plainText(element).trim() === text &&
      (/^pre(?:-wrap)?$/.test(style.whiteSpace) ||
        Array.from(element.querySelectorAll('span')).some(span => Boolean(span.style.color)))
  })
}

function standardMarkdown(editor: Editor, content: JSONContent[]): Fragment {
  const { schema } = editor
  return Fragment.fromArray(content.flatMap(node => {
    if (node.type === 'htmlBlock') {
      const html = cleanHTML(editor.view.dom.ownerDocument, htmlContainer(
        editor.view.dom.ownerDocument, String(node.attrs?.raw ?? ''),
      ), schema)
      const blocks: ProseMirrorNode[] = []
      html.forEach(block => blocks.push(block))
      return blocks
    }
    if (node.type === 'htmlInline') return []
    if (!node.content) return [schema.nodeFromJSON(node)]
    const { type, attrs, marks } = schema.nodeFromJSON({ ...node, content: undefined })
    return [type.create(attrs, standardMarkdown(editor, node.content), marks)]
  }))
}

// Browsers may put each copied line in a separate <div> or <p>. Only
// trust the plain flavor for spacing when it describes the same text.
function richTextLines(content: Fragment, text: string): Fragment {
  if (content.childCount < 2) return content
  if (!text) {
    const blocks: ProseMirrorNode[] = []
    for (let i = 0; i < content.childCount; i++) {
      const block = content.child(i)
      const prev = blocks.at(-1)
      if (prev?.type.name === 'paragraph' && prev.content.size > 0 &&
          block.type.name === 'paragraph' && block.content.size > 0) {
        blocks.push(block.type.create())
      }
      blocks.push(block)
    }
    return Fragment.fromArray(blocks)
  }
  if (!text.includes('\n')) return content
  const blocks: ProseMirrorNode[] = []
  let offset = 0
  for (let i = 0; i < content.childCount; i++) {
    const block = content.child(i)
    if (block.type.name !== 'paragraph') return content
    if (!block.content.size) continue
    const line = block.textBetween(0, block.content.size, '', '\n')
    const breaks = text.slice(offset).match(/^\n+/)?.[0].length ?? 0
    if ((!breaks && blocks.length) || !text.startsWith(line, offset + breaks)) return content
    if (breaks && !blocks.length) return content
    offset += breaks + line.length
    for (let j = 1; j < breaks; j++) blocks.push(block.type.create())
    blocks.push(block)
  }
  return offset === text.length ? Fragment.fromArray(blocks) : content
}

function textSlice(state: EditorState, text: string, inlineCode = false): Slice {
  if (!text) return Slice.empty
  const { schema, selection } = state
  const marks = inlineCode ? [schema.marks.code!.create()] : state.storedMarks ?? selection.$from.marks()
  const nodes = text.split('\n').map(line =>
    schema.nodes.paragraph!.create(null, line ? schema.text(line, marks) : undefined))
  return new Slice(Fragment.fromArray(nodes), 1, 1)
}

function tabularText(schema: Schema, text: string): Slice | null {
  if (!text.includes('\t')) return null
  const rows = text.replace(/\n$/, '').split('\n').map(line => line.split('\t'))
  if (rows.some(row => row.length !== rows[0]!.length)) return null
  const nodes = rows.map(row => {
    const cells = row.map(value => {
      const paragraph = schema.node('paragraph', null, value ? schema.text(value) : undefined)
      return schema.node('tableCell', null, paragraph)
    })
    return schema.node('tableRow', null, cells)
  })
  return new Slice(Fragment.fromArray(nodes), 1, 1)
}

function preserveTableHeader(state: EditorState, tr: Transaction) {
  const { selection } = tr
  if (!(selection instanceof CellSelection)) return
  const tableStart = selection.$anchorCell.start(-1)
  const header = state.doc.nodeAt(tableStart - 1)?.firstChild
  selection.forEachCell((cell, pos) => {
    const $cell = tr.doc.resolve(pos)
    const type = state.schema.nodes[$cell.index(-1) === 0 ? 'tableHeader' : 'tableCell']!
    const align = header?.maybeChild($cell.index())?.attrs.align ?? null
    if (cell.type !== type || cell.attrs.align !== align) {
      tr.setNodeMarkup(pos, type, { ...cell.attrs, align })
    }
  })
}

function blockSlice(content: Fragment): Slice {
  return new Slice(content,
    Number(content.firstChild?.type.name === 'paragraph'),
    Number(content.lastChild?.type.name === 'paragraph'))
}

function isLiteralLine(markdown: JSONContent[], text: string): boolean {
  if (/^[ \t]+$/.test(text)) return true
  if (markdown.length !== 1 || text.includes('\n')) return false
  const [block] = markdown
  if (block?.type !== 'paragraph' || !block.content) return false
  return block.content.every(node => node.type === 'text' && !node.marks?.length) &&
    block.content.map(node => node.text).join('') === text
}

export function pasteContent(
  editor: Editor,
  { text, html = '', literal = false, sourceText = false, event }: {
    text: string; html?: string; literal?: boolean; sourceText?: boolean; event?: ClipboardEvent
  },
): boolean {
  const { view, state } = editor
  if (!view.editable || view.composing) return false
  const document = view.dom.ownerDocument
  const { selection } = state
  const { $from, $to } = selection
  const code = $from.sameParent($to) && $from.parent.type.spec.code
  const inlineCode = $from.sameParent($to) &&
    state.schema.marks.code?.isInSet(state.storedMarks ?? (selection.empty ? $from.marks() : $from.marksAcross($to) ?? []))
  text = text.replace(/\r\n?/g, '\n')
  const rich = html ? htmlContainer(document, html) : null
  const tr = state.tr
  const dispatch = (transaction: Transaction) => {
    view.dispatch(closeHistory(transaction).setMeta('paste', true).setMeta('uiEvent', 'paste')
      .setMeta('preventAutolink', true).scrollIntoView())
  }

  if (literal || code || inlineCode) {
    if (!text && rich) text = plainText(rich)
    if (code && text) {
      dispatch(tr.insertText(text))
      return true
    }
  }

  const url = text || rich?.textContent?.trim() || ''
  if (!literal && !code && !inlineCode && bareURL.test(url) && !selection.empty &&
      $from.sameParent($to) && $from.parent.inlineContent) {
    const links = rich?.querySelectorAll('a')
    if (!rich || (rich.textContent?.trim() === url && !rich.querySelector('img, video, table, hr') &&
        (!links?.length || (links.length === 1 && URL.canParse(url) && links[0]!.href === new URL(url).href)))) {
      dispatch(tr.addMark($from.pos, $to.pos, state.schema.marks.link!.create({ href: url })))
      return true
    }
  }

  const inTable = isInTable(state)
  const grid = inTable && !rich && !sourceText && !literal && !inlineCode && !code
    ? tabularText(state.schema, text) : null
  let slice: Slice
  if (grid) {
    slice = grid
  } else if (literal || inlineCode || code || (!rich && /^\n+$/.test(text))) {
    slice = textSlice(state, text, Boolean(inlineCode))
  } else if (rich && (!text || (!sourceText && !isSourceHTML(rich)))) {
    slice = blockSlice(richTextLines(cleanHTML(document, rich, state.schema), text))
  } else {
    const markdown = text ? markdownContent(editor, text) : []
    if (isLiteralLine(markdown, text)) {
      slice = textSlice(state, text)
    } else {
      slice = blockSlice(standardMarkdown(editor, markdown))
    }
  }

  if (!slice.size) return Boolean(text || html)
  if (inTable && !literal) {
    let failure: { error: unknown } | undefined
    const tablePaste = editor.captureTransaction(() => {
      try {
        // Native menu actions supply clipboard data without a DOM paste event.
        pasteIntoTable(view, event ?? new ClipboardEvent('paste'), slice)
      } catch (error) {
        // TipTap clears its capture state only when the callback returns normally.
        failure = { error }
      }
    })
    if (failure) throw failure.error
    if (tablePaste) {
      preserveTableHeader(state, tablePaste)
      dispatch(tablePaste)
      return true
    }
  }
  if (isVirtualEnd(view)) {
    tr.insert(state.doc.content.size, slice.content)
    tr.setSelection(Selection.atEnd(tr.doc))
  } else {
    tr.replaceSelection(slice)
  }
  dispatch(tr)
  return true
}
