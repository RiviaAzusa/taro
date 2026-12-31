import { closeHistory } from '@tiptap/pm/history'
import type { Node } from '@tiptap/pm/model'
import { TextSelection } from '@tiptap/pm/state'
import type { EditorView } from '@tiptap/pm/view'
import { isBodyParagraphNode } from './line-breaks.ts'

interface ImageGroup {
  from: number
  to: number
  images: { node: Node; pos: number }[]
}

// Horizontal margins of .image-block in base.css.
const imageMargin = 4

// Whole paragraphs from the first to the last image in the range, when they hold nothing but images.
function imageGroup(doc: Node, from: number, to: number): ImageGroup | null {
  let first = -1
  let last = -1
  doc.nodesBetween(from, to, (node, pos) => {
    if (node.type.name !== 'image') return
    if (first < 0) first = pos
    last = pos
  })
  if (first < 0) return null
  const range = doc.resolve(first).blockRange(doc.resolve(last))
  if (!range || range.parent.type.spec.tableRole) return null

  const images: ImageGroup['images'] = []
  let pos = range.start
  for (let index = range.startIndex; index < range.endIndex; index += 1) {
    const block = range.parent.child(index)
    if (block.type.name !== 'paragraph') return null
    let offset = pos + 1
    for (const child of block.children) {
      if (child.type.name === 'image') images.push({ node: child, pos: offset })
      else if (!['softBreak', 'hardBreak'].includes(child.type.name) && child.text?.trim() !== '') return null
      offset += child.nodeSize
    }
    pos += block.nodeSize
  }
  return images.length > 1 ? { from: range.start, to: range.end, images } : null
}

function imageElement(view: EditorView, pos: number): HTMLImageElement | null {
  const dom = view.nodeDOM(pos)
  return dom instanceof HTMLElement ? dom.querySelector('img') : null
}

/** Finds images that can share a row and starts loading the deferred ones, whose sizes are needed next. */
export function prepareImageRow(view: EditorView, from: number, to: number): ImageGroup | null {
  const group = imageGroup(view.state.doc, from, to)
  for (const { pos } of group?.images ?? []) {
    const image = imageElement(view, pos)
    if (!image || (image.complete && !image.naturalWidth)) return null
    image.loading = 'eager'
  }
  return group
}

function spaceWidth(element: Element): number {
  const style = getComputedStyle(element)
  const context = document.createElement('canvas').getContext('2d')!
  context.font = style.font
  return context.measureText(' ').width + (parseFloat(style.letterSpacing) || 0) + (parseFloat(style.wordSpacing) || 0)
}

/** Puts the images on one line with explicit widths that give them the same height. */
export function arrangeImages(view: EditorView, from: number, to: number): boolean {
  const { doc, schema, tr } = view.state
  const group = imageGroup(doc, from, to)
  const row = group && view.nodeDOM(group.from)
  if (!group || !(row instanceof HTMLElement)) return false
  const sizes = group.images.map(({ pos }) => {
    const image = imageElement(view, pos)
    return { width: image?.naturalWidth ?? 0, height: image?.naturalHeight ?? 0 }
  })
  if (sizes.some(size => !size.width || !size.height)) return false

  const available = row.clientWidth - sizes.length * imageMargin - (sizes.length - 1) * spaceWidth(row)
  const ratios = sizes.map(size => size.width / size.height)
  // Fill the line without enlarging any image.
  const height = Math.min(available / ratios.reduce((sum, ratio) => sum + ratio, 0), ...sizes.map(size => size.height))
  const content = group.images.flatMap(({ node }, index) => {
    const width = Math.max(1, Math.floor(height * ratios[index]!))
    const image = node.type.create({ ...node.attrs, width, height: null }, null, node.marks)
    return index ? [schema.text(' '), image] : [image]
  })

  const paragraph = schema.nodes.paragraph!
  const blocks = [paragraph.create(null, content)]
  let caret = group.from + blocks[0]!.nodeSize - 1
  const $from = doc.resolve(group.from)
  const $to = doc.resolve(group.to)
  if ($from.depth === 0) {
    // A lone image is separated from text by a blank line implicitly, a row of images is not.
    if (!isBodyParagraphNode($from.nodeAfter) && isBodyParagraphNode($from.nodeBefore)) {
      blocks.unshift(paragraph.create())
      caret += 2
    }
    if (!isBodyParagraphNode($to.nodeBefore) && isBodyParagraphNode($to.nodeAfter)) blocks.push(paragraph.create())
  }
  tr.replaceWith(group.from, group.to, blocks)
  if (tr.doc.eq(doc)) return true
  tr.setSelection(TextSelection.create(tr.doc, caret))
  view.dispatch(closeHistory(tr))
  view.focus()
  return true
}
