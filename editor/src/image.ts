import { mergeAttributes, Node, type MarkdownToken, type NodeViewRendererProps } from '@tiptap/core'
import { closeHistory } from '@tiptap/pm/history'
import { NodeSelection } from '@tiptap/pm/state'
import type { EditorView } from '@tiptap/pm/view'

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

const maxImageWidth = 10000
export const requestImageSize = 'taro:requestImageSize'

function imageDimension(value: string | null): number | null {
  if (!value || !/^[0-9]+$/.test(value)) return null
  const dimension = Number(value)
  return dimension >= 1 && dimension <= maxImageWidth ? dimension : null
}

function lastUnescapedPipe(alt: string): number {
  let pipe = -1
  for (let index = 0; index < alt.length; index += 1) {
    if (alt[index] === '\\') index += 1
    else if (alt[index] === '|') pipe = index
  }
  return pipe
}

function parseAlt(raw: string) {
  const pipe = lastUnescapedPipe(raw)
  let width = null
  let height = null
  if (pipe >= 0) {
    const size = /^([1-9][0-9]*)(?:x([1-9][0-9]*))?$/.exec(raw.slice(pipe + 1))
    if (size) {
      width = imageDimension(size[1]!)
      height = imageDimension(size[2] ?? null)
      if (size[2] && height == null) width = null
    }
  }
  const alt = (width == null ? raw : raw.slice(0, pipe)).replace(/\\([\\\]|])/g, '$1')
  return { alt, width, height: width == null ? null : height }
}

function renderAlt(alt: string, width: number | null, height: number | null): string {
  const escaped = alt.replace(/([\\\]])/g, '\\$1')
  const pipe = escaped.lastIndexOf('|')
  const text = pipe >= 0 && (width != null || /^\d+(?:x\d+)?$/.test(escaped.slice(pipe + 1)))
    ? `${escaped.slice(0, pipe)}\\${escaped.slice(pipe)}`
    : escaped
  if (width == null) return text
  return `${text}|${width}${height == null ? '' : `x${height}`}`
}

export function updateImageWidth(view: EditorView, pos: number, width: number | null): boolean {
  const { state } = view
  if (!Number.isInteger(pos) || pos < 0 || pos >= state.doc.content.size) return false
  if (width !== null && (!Number.isInteger(width) || width < 1 || width > maxImageWidth)) return false
  const node = state.doc.nodeAt(pos)
  if (node?.type.name !== 'image') return false
  if (node.attrs.width === width && (width !== null || node.attrs.height === null)) return true

  const tr = closeHistory(state.tr.setNodeMarkup(pos, undefined, { ...node.attrs, width, height: null }))
  if (state.selection instanceof NodeSelection && state.selection.from === pos) {
    tr.setSelection(NodeSelection.create(tr.doc, pos))
  }
  view.dispatch(tr)
  return true
}

function imageNodeView({ node, editor, getPos }: NodeViewRendererProps) {
  const dom = document.createElement('span')
  const image = document.createElement('img')
  const size = document.createElement('span')
  dom.className = 'image-block'
  dom.draggable = true
  image.loading = 'lazy'
  image.draggable = false
  size.className = 'image-resize-size'
  size.setAttribute('aria-hidden', 'true')
  dom.append(image, size)

  function syncImage() {
    for (const key of ['src', 'alt', 'title', 'width', 'height']) {
      const value = node.attrs[key]
      if (value == null) image.removeAttribute(key)
      else if (image.getAttribute(key) !== String(value)) image.setAttribute(key, String(value))
    }
    image.style.width = node.attrs.width == null ? '' : `${node.attrs.width}px`
    image.style.height = node.attrs.height == null ? '' : `${node.attrs.height}px`
  }
  syncImage()

  const listeners = new AbortController()
  const { signal } = listeners
  let drag: {
    handle: HTMLElement
    pointerId: number
    startX: number
    startWidth: number
    maxWidth: number
    zoom: number
    sign: number
    nextWidth: number | null
  } | null = null

  function cancelOnEscape(event: KeyboardEvent) {
    if (event.key !== 'Escape') return
    event.preventDefault()
    event.stopPropagation()
    finish()
  }

  function finish(commit = false) {
    if (!drag) return
    const { handle, pointerId, nextWidth } = drag
    drag = null
    dom.ownerDocument.removeEventListener('keydown', cancelOnEscape, true)
    if (handle.hasPointerCapture(pointerId)) handle.releasePointerCapture(pointerId)
    size.removeAttribute('data-width')
    syncImage()
    if (!commit || !editor.isEditable || nextWidth == null || nextWidth === node.attrs.width) return
    const pos = getPos()
    if (pos !== undefined) updateImageWidth(editor.view, pos, nextWidth)
  }

  for (const corner of ['nw', 'ne', 'sw', 'se']) {
    const handle = document.createElement('span')
    handle.className = 'image-resize-handle'
    handle.dataset.corner = corner
    handle.setAttribute('aria-hidden', 'true')
    handle.contentEditable = 'false'
    handle.draggable = false
    dom.append(handle)
    handle.addEventListener('pointerdown', event => {
      if (event.button !== 0 || drag || !editor.isEditable) return
      event.preventDefault()
      event.stopPropagation()
      handle.setPointerCapture(event.pointerId)
      const workspace = dom.closest('.workspace')
      const zoom = workspace ? parseFloat(getComputedStyle(workspace).zoom || '1') || 1 : 1
      const columnWidth = editor.view.dom.clientWidth
      drag = {
        handle, pointerId: event.pointerId, startX: event.clientX, zoom,
        startWidth: image.getBoundingClientRect().width / zoom,
        maxWidth: Math.min(maxImageWidth, Math.max(32, columnWidth, node.attrs.width ?? 0)),
        sign: corner.endsWith('w') ? -1 : 1,
        nextWidth: null,
      }
      dom.ownerDocument.addEventListener('keydown', cancelOnEscape, true)
    }, { signal })
    handle.addEventListener('click', event => {
      event.preventDefault()
      event.stopPropagation()
    }, { signal })
  }

  dom.addEventListener('pointermove', event => {
    if (!drag || event.pointerId !== drag.pointerId) return
    const delta = (event.clientX - drag.startX) * drag.sign / drag.zoom
    if (delta === 0) {
      drag.nextWidth = null
      size.removeAttribute('data-width')
      syncImage()
      return
    }
    const width = Math.min(drag.maxWidth, Math.max(32, Math.round(drag.startWidth + delta)))
    drag.nextWidth = width
    image.style.width = `${width}px`
    image.style.height = ''
    size.dataset.width = `${width} px`
  }, { signal })
  dom.addEventListener('pointerup', event => {
    if (drag?.pointerId === event.pointerId) finish(true)
  }, { signal })
  for (const name of ['pointercancel', 'lostpointercapture'] as const) {
    dom.addEventListener(name, event => {
      if (drag?.pointerId === event.pointerId) finish()
    }, { signal })
  }
  image.addEventListener('dblclick', event => {
    if (!editor.isEditable) return
    const pos = getPos()
    if (pos === undefined) return
    event.preventDefault()
    dom.dispatchEvent(new CustomEvent(requestImageSize, { bubbles: true, detail: pos }))
  }, { signal })

  return {
    dom,
    update(next: typeof node) {
      if (next.type !== node.type) return false
      if (next === node) return true
      node = next
      if (drag) finish()
      else syncImage()
      return true
    },
    destroy() {
      listeners.abort()
      finish()
    },
  }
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
      width: { default: null, parseHTML: element => imageDimension(element.getAttribute('width')) },
      height: { default: null, parseHTML: element => imageDimension(element.getAttribute('height')) },
    }
  },
  parseHTML: () => [{ tag: 'img[src]' }],
  parseMarkdown: token => ({
    type: 'image',
    attrs: { src: token.href ?? '', title: token.title ?? null, ...parseAlt(token.text ?? '') },
  }),
  addNodeView: () => imageNodeView,
  renderHTML: ({ HTMLAttributes }) => ['img', mergeAttributes(HTMLAttributes, { loading: 'lazy' })],
  renderMarkdown: node => {
    const alt = renderAlt(String(node.attrs?.alt ?? ''), node.attrs?.width ?? null, node.attrs?.height ?? null)
    const source = markdownImageDestination(String(node.attrs?.src ?? ''))
    const title = node.attrs?.title == null
      ? ''
      : ` "${String(node.attrs.title).replace(/(["\\])/g, '\\$1')}"`
    return `![${alt}](${source}${title})`
  },
})
