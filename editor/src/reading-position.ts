import type { ReadingPosition } from './bridge/protocol.ts'

interface Heading { level: number; text: string; position: number }

// Store only numeric fingerprints. Equal paths under the same parent are ambiguous.
function fingerprint(text: string): number {
  let hash = 2166136261
  for (const char of text.normalize().trim()) hash = Math.imul(hash ^ char.codePointAt(0)!, 16777619)
  return hash >>> 0
}

export class ReadingIndex {
  private sections = [{ path: '', start: 0 }]

  constructor(private blocks: number[], headings: Heading[]) {
    const path: number[] = []
    let start = 0
    for (const heading of headings) {
      while (start < blocks.length && blocks[start]! < heading.position) start++
      path.length = heading.level - 1
      path.push(fingerprint(heading.text))
      this.sections.push({ path: path.join('/'), start })
    }
  }

  capture(top: (offset: number) => number, scroll: number, height: number, range: number): ReadingPosition {
    let low = 0
    let high = this.blocks.length
    while (low < high) {
      const mid = (low + high) >>> 1
      if (top(this.blocks[mid]!) <= scroll + height * 0.15) low = mid + 1
      else high = mid
    }
    const index = Math.max(0, low - 1)
    let i = this.sections.length - 1
    while (i && this.sections[i]!.start > index) i--
    const section = this.sections[i]!
    return { path: section.path, paragraph: index - section.start,
      fraction: (top(this.blocks[index] ?? 0) - scroll) / Math.max(1, height),
      progress: scroll / Math.max(1, range) }
  }

  resolve(position: ReadingPosition): number | undefined {
    const matches = this.sections.filter(item => item.path === position.path)
    if (matches.length !== 1) return
    const section = matches[0]!
    const index = section.start + position.paragraph
    if (index >= (this.sections[this.sections.indexOf(section) + 1]?.start ?? this.blocks.length)) return
    return this.blocks[index]
  }
}
