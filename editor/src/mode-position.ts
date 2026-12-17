import type { Node } from '@tiptap/pm/model'

const CONTEXT_LENGTH = 32

function nearestMatch(text: string, query: string, estimate: number): number {
  const before = text.lastIndexOf(query, estimate)
  const after = text.indexOf(query, estimate)
  if (before === -1) return after
  if (after === -1) return before
  return estimate - before <= after - estimate ? before : after
}

// Markdown syntax can interrupt the visible text. Use the longest literal run
// on either side of the caret and prefer the nearest occurrence when it repeats.
function correspondingOffset(from: string, offset: number, to: string): number {
  const estimate = Math.round(offset / Math.max(1, from.length) * to.length)
  for (let length = CONTEXT_LENGTH; length > 0; length -= 1) {
    let best: number | undefined
    for (const start of [offset - length, offset]) {
      if (start < 0 || start + length > from.length) continue
      const context = from.slice(start, start + length)
      if (!context.trim()) continue
      const shift = offset - start
      const match = nearestMatch(to, context, Math.max(0, estimate - shift))
      if (match < 0) continue
      const candidate = match + shift
      if (best === undefined || Math.abs(candidate - estimate) < Math.abs(best - estimate)) best = candidate
    }
    if (best !== undefined) return best
  }
  return estimate
}

export function correspondingRange(from: string, start: number, end: number, to: string): [number, number] {
  const first = correspondingOffset(from, start, to)
  if (start === end) return [first, first]

  const selected = from.slice(start, end)
  const last = Math.max(first, correspondingOffset(from, end, to))
  const match = nearestMatch(to, selected, first)
  // A contiguous selection can sit right next to delimiters that are absent
  // on the other side. Snap to the selected text if it agrees with the anchors.
  if (match >= 0 && Math.abs(match - first) <= 8 && Math.abs(match + selected.length - last) <= 8) {
    return [match, match + selected.length]
  }
  return [first, last]
}

export class VisibleText {
  readonly text: string
  private readonly runs: { position: number; offset: number; length: number }[] = []

  constructor(doc: Node) {
    const parts: string[] = []
    let offset = 0
    let end = 0
    doc.descendants((node, position) => {
      if (!node.isText || !node.text) return
      if (parts.length && end !== position) {
        parts.push('\n')
        offset += 1
      }
      this.runs.push({ position, offset, length: node.text.length })
      parts.push(node.text)
      offset += node.text.length
      end = position + node.nodeSize
    })
    this.text = parts.join('')
  }

  offsetAt(position: number): number {
    for (const run of this.runs) {
      if (position <= run.position + run.length) {
        return run.offset + Math.max(0, position - run.position)
      }
    }
    return this.text.length
  }

  positionAt(offset: number): number {
    for (const run of this.runs) {
      if (offset <= run.offset + run.length) {
        return run.position + Math.max(0, offset - run.offset)
      }
    }
    return 0
  }
}
