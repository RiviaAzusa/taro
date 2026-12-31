import type { Node } from '@tiptap/pm/model'
import { Plugin, PluginKey } from '@tiptap/pm/state'
import { Decoration, DecorationSet } from '@tiptap/pm/view'

// Matches the minimum width of .taro-long-cell in base.css.
const longCellWidth = 14

function isLongCell(cell: Node): boolean {
  let hasImage = false
  const text = cell.textBetween(0, cell.content.size, '\n', leaf => {
    if (leaf.type.name === 'image') hasImage = true
    return leaf.type.name === 'softBreak' || leaf.type.name === 'hardBreak' ? '\n' : String(leaf.attrs.raw ?? '')
  })
  if (hasImage) return false
  return text.split('\n').some(line => {
    let width = 0
    // Approximate advance in em: full-width characters from the CJK blocks up, half-width below.
    for (const character of line) width += character.codePointAt(0)! >= 0x2e80 ? 1 : 0.55
    return width > longCellWidth
  })
}

function longCellDecorations(doc: Node): DecorationSet {
  const decorations: Decoration[] = []
  doc.descendants((node, pos) => {
    if (node.type.name !== 'tableCell' && node.type.name !== 'tableHeader') return !node.isTextblock
    if (isLongCell(node)) {
      decorations.push(Decoration.node(pos, pos + node.nodeSize, { class: 'taro-long-cell' }))
    }
    return false
  })
  return DecorationSet.create(doc, decorations)
}

const longCellKey = new PluginKey<DecorationSet>('taroLongTableCell')

export function createLongCellPlugin() {
  return new Plugin<DecorationSet>({
    key: longCellKey,
    state: {
      init: (_config, state) => longCellDecorations(state.doc),
      apply: (tr, decorations) => tr.docChanged ? longCellDecorations(tr.doc) : decorations,
    },
    props: { decorations: state => longCellKey.getState(state) },
  })
}
