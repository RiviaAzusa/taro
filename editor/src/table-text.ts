import type { Node } from '@tiptap/pm/model'

const graphemes = new Intl.Segmenter(undefined, { granularity: 'grapheme' })
const wide = /^[\u1100-\u115f\u2e80-\u303e\u3041-\ua4cf\ua960-\ua97f\uac00-\ud7a3\uf900-\ufaff\ufe30-\ufe6f\uff01-\uff60\uffe0-\uffe6\u{1b000}-\u{1b2ff}\u{20000}-\u{3fffd}]|^\p{Emoji_Presentation}|\ufe0f/u

function textWidth(text: string): number {
  let width = 0
  for (const { segment } of graphemes.segment(text)) width += wide.test(segment) ? 2 : 1
  return width
}

function cellText(cell: Node): string {
  return cell.textBetween(0, cell.content.size, ' ', leaf => {
    if (leaf.type.name === 'image') return String(leaf.attrs.alt ?? '')
    if (leaf.type.name === 'htmlInline') return /^<br\b/i.test(leaf.attrs.raw) ? ' ' : ''
    return String(leaf.attrs.raw ?? ' ')
  }).replace(/\s+/g, ' ').trim()
}

/** Lay out a table for monospaced plain text, two columns per wide character. */
export function tableText(table: Node): string {
  const rows = table.children.map(row => row.children.map(cellText))
  const widths: number[] = []
  for (const row of rows) {
    row.forEach((text, column) => {
      widths[column] = Math.max(widths[column] ?? 0, textWidth(text))
    })
  }
  const lines = rows.map(row => row.map((text, column) =>
    text + ' '.repeat(widths[column]! - textWidth(text))).join('  ').trimEnd())
  lines.splice(1, 0, widths.map(width => '-'.repeat(width)).join('  '))
  return lines.join('\n')
}
