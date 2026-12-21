import type { Editor } from '@tiptap/core'
import type { Node } from '@tiptap/pm/model'
import { normalizeLineEndings, rawOffsetAt, type MarkdownEnvelope } from './frontmatter.ts'

interface SourceBlock {
  start: number
  end: number
  raw: string
}

interface BlockMatch {
  block: number
  index: number
  size: number
}

interface MarkdownPart {
  raw: string
  kind: 'block' | 'gap'
  changed?: boolean
}

function sequence(matches: BlockMatch[]): BlockMatch[] {
  // Select the longest run in original order, so moving one block does not
  // turn every block it crosses into a replacement.
  const tails: number[] = []
  const links: number[] = []
  matches.forEach(({ block }, index) => {
    let low = 0
    let high = tails.length
    while (low < high) {
      const middle = (low + high) >>> 1
      if (matches[tails[middle]!]!.block < block) low = middle + 1
      else high = middle
    }
    links[index] = tails[low - 1] ?? -1
    tails[low] = index
  })
  const ordered: BlockMatch[] = []
  for (let index = tails.at(-1) ?? -1; index >= 0; index = links[index]!) {
    ordered.push(matches[index]!)
  }
  return ordered.reverse()
}

function keepListMarker(serialized: string, original: string, node: Node): string {
  if (!node.type.isInGroup('list')) return serialized
  if (node.type.name === 'orderedList') {
    const delimiter = /^ {0,3}\d{1,9}([.)])[ \t]/.exec(original)?.[1]
    return delimiter ? serialized.replace(/^(\d{1,9})[.)](?=[ \t])/gm, '$1' + delimiter) : serialized
  }
  const marker = /^ {0,3}([-+*])[ \t]/.exec(original)?.[1]
  return marker ? serialized.replace(/^[-+*](?=[ \t])/gm, marker) : serialized
}

function emptyParagraph(node: Node): boolean {
  return node.type.name === 'paragraph' && node.content.size === 0
}

function resizeGap(raw: string, delta: number, minimum: number, lineEnding: string): string {
  if (delta === 0 && minimum === 0) return raw
  const breaks = [...raw.matchAll(/\r\n|\n|\r/g)]
  if (delta >= 0) {
    const added = Math.max(0, minimum - breaks.length) + delta * 2
    return raw + (raw.endsWith('\r') && lineEnding === '\n' ? '\r' : lineEnding).repeat(added)
  }
  // Only remove blank lines from the end of the gap, after any definitions.
  const cutoff = breaks[Math.max(minimum, breaks.length + delta * 2)]?.index
  return cutoff !== undefined && !raw.slice(cutoff).trim() ? raw.slice(0, cutoff) : raw
}

function children(doc: Node): Node[] {
  return Array.from({ length: doc.childCount }, (_, index) => doc.child(index))
}

/** One lexer token is the smallest replaceable unit, even when it produces several nodes. */
export class MarkdownSource {
  private readonly nodes: Node[]
  private readonly blocks: SourceBlock[] = []
  private readonly gaps: string[] = []
  private readonly origins = new WeakMap<Node, number>()
  private readonly indexes = new Map<number, number>()

  constructor(private readonly editor: Editor, private readonly envelope: MarkdownEnvelope, doc = editor.state.doc) {
    this.nodes = children(doc)
    const manager = editor.markdown!
    const { body, rawBody } = envelope
    let nodeIndex = 0
    let offset = 0
    let rawOffset = 0
    let previousEnd = 0
    for (const token of manager.instance.lexer(body)) {
      let consumed = token.raw
      let from = body.indexOf(consumed, offset)
      if (from < 0) {
        // Marked can synthesize a final newline after a whitespace-only list item.
        const syntax = consumed.trimEnd()
        from = body.indexOf(syntax, offset)
        if (from < 0 || body.slice(from + syntax.length).trim()) {
          throw new Error('Markdown token cannot be located in the source')
        }
        consumed = body.slice(from)
      }
      const rawFrom = rawOffsetAt(rawBody, from - offset, rawOffset)
      offset = from + consumed.length
      rawOffset = rawOffsetAt(rawBody, consumed.length, rawFrom)
      if (token.type === 'space' || token.type === 'def') continue
      const blockText = consumed.replace(/(?:\n[ \t]*)+$/, '')
      if (!blockText) continue
      const lineTail = /^[ \t]*/.exec(body.slice(from + blockText.length))?.[0] ?? ''
      const syntax = blockText + lineTail
      const rawTo = rawOffsetAt(rawBody, syntax.length, rawFrom)
      const parsed = manager.parse(syntax).content ?? []
      if (parsed.length) {
        const matches = () => parsed.every((node, index) => this.nodes[nodeIndex + index]?.type.name === node.type)
        while (this.nodes[nodeIndex] && emptyParagraph(this.nodes[nodeIndex]!) &&
               (parsed[0]?.type !== 'paragraph' || parsed[0].content?.length)) nodeIndex += 1
        if (!matches()) throw new Error('Markdown token cannot be matched to an editor block')
        this.gaps.push(rawBody.slice(previousEnd, rawFrom))
        this.origins.set(this.nodes[nodeIndex]!, this.blocks.length)
        this.indexes.set(nodeIndex, this.blocks.length)
        this.blocks.push({ start: nodeIndex, end: nodeIndex + parsed.length, raw: rawBody.slice(rawFrom, rawTo) })
        nodeIndex += parsed.length
        previousEnd = rawTo
      }
    }
    if (this.nodes.slice(nodeIndex).some(node => !emptyParagraph(node))) {
      // Tiptap displays source with no rendered tokens (such as a lone link
      // definition) as a literal paragraph.
      if (this.blocks.length || this.nodes.length !== 1) {
        throw new Error('Markdown source has unmatched editor blocks')
      }
      const raw = rawBody.replace(/(?:(?:\r\n|\r|\n)[ \t]*)+$/, '')
      this.gaps.push('')
      this.origins.set(this.nodes[0]!, 0)
      this.indexes.set(0, 0)
      this.blocks.push({ start: 0, end: 1, raw })
      previousEnd = raw.length
    }
    this.gaps.push(rawBody.slice(previousEnd))
  }

  serialize(): string {
    const current = children(this.editor.state.doc)
    const matches: BlockMatch[] = []
    for (let index = 0; index < current.length; index += 1) {
      const node = current[index]!
      // Identity survives ordinary edits. Equality also recognizes a block restored by undo.
      const aligned = current.length === this.nodes.length ? this.indexes.get(index) : undefined
      const original = this.origins.get(node) ?? aligned
      if (original === undefined) continue
      const block = this.blocks[original]!
      const size = block.end - block.start
      if (!this.nodes.slice(block.start, block.end).every((old, relative) => {
        const next = current[index + relative]
        return next && old.eq(next)
      })) continue
      matches.push({ block: original, index, size })
      index += size - 1
    }

    const parts: MarkdownPart[] = []
    const anchors = sequence(matches)
    let previousMatch = 0
    let previousBlock = -1
    let previousEnd = 0
    for (const anchor of anchors) {
      const { block, index, size } = anchor
      const moved: BlockMatch[] = []
      while (matches[previousMatch] !== anchor) moved.push(matches[previousMatch++]!)
      previousMatch += 1
      parts.push(...this.replace(previousBlock + 1, block, current, previousEnd, index, moved))
      parts.push({ kind: 'block', raw: this.blocks[block]!.raw })
      previousBlock = block
      previousEnd = index + size
    }
    parts.push(...this.replace(previousBlock + 1, this.blocks.length, current, previousEnd, current.length, matches.slice(previousMatch)))
    return parts.map((part, index) => this.join(part, parts[index - 1], parts[index + 1])).join('')
  }

  private join(gap: MarkdownPart, left?: MarkdownPart, right?: MarkdownPart): string {
    if (gap.kind !== 'gap' || !left || !right || !(gap.changed || left.changed || right.changed)) return gap.raw
    const normalized = normalizeLineEndings(gap.raw)
    if (!/^\n?$/.test(normalized)) return gap.raw
    const lexer = (raw: string) => this.editor.markdown!.instance.lexer(normalizeLineEndings(raw))
      .filter(token => token.type !== 'space').map(token => token.type).join(' ')
    const expected = [lexer(left.raw), lexer(right.raw)].join(' ')
    return lexer(left.raw + gap.raw + right.raw) === expected
      ? gap.raw
      : gap.raw + this.envelope.lineEnding.repeat(2 - normalized.length)
  }

  private replace(
    start: number, end: number, current: Node[], from: number, to: number, moved: BlockMatch[],
  ): MarkdownPart[] {
    const nodes = current.slice(from, to)
    const lineEnding = this.envelope.lineEnding
    const separator = lineEnding.repeat(2)
    const gap = (raw: string, changed = false): MarkdownPart => ({ kind: 'gap', raw, changed })
    const block = (raw: string): MarkdownPart => ({ kind: 'block', raw, changed: true })
    const render = (content: Node[]) => {
      let markdown = this.editor.markdown!.serialize({ type: 'doc', content: content.map(node => node.toJSON()) })
      // Block renderers may add padding. The original gaps own the separators.
      const first = content[0]
      const last = content.at(-1)
      if (first && !emptyParagraph(first)) markdown = markdown.replace(/^\n+/, '')
      if (last && !emptyParagraph(last)) markdown = markdown.replace(/\n+$/, '')
      return markdown.replaceAll('\n', lineEnding)
    }
    const first = this.blocks[start]
    const last = this.blocks[end - 1]
    const oldStart = this.blocks[start - 1]?.end ?? 0
    const oldEnd = this.blocks[end]?.start ?? this.nodes.length
    const before = this.gaps[start]!
    const after = this.gaps[end]!
    const left = start > 0
    const right = end < this.blocks.length

    if (start === end && nodes.every(emptyParagraph)) {
      const delta = nodes.length - (oldEnd - oldStart)
      const minimum = delta >= 0 ? 0 : left && right ? 2 : left && this.envelope.trailingNewline ? 1 : 0
      return [gap(resizeGap(before, delta, minimum, lineEnding), delta < 0)]
    }

    if (nodes.length === oldEnd - oldStart && moved.length === 0) {
      // Keep each gap when the replacement leaves its implicit blank paragraphs alone.
      let offset = oldStart
      const parts: MarkdownPart[] = []
      for (let index = start; index <= end; index += 1) {
        const original = index === end ? undefined : this.blocks[index]
        const gapEnd = original?.start ?? oldEnd
        const content = original && nodes.slice(original.start - oldStart, original.end - oldStart)
        if (!nodes.slice(offset - oldStart, gapEnd - oldStart).every(emptyParagraph) ||
            (content && content.every(emptyParagraph))) break
        parts.push(gap(this.gaps[index]!))
        if (!original || !content) return parts
        const rendered = render(content)
        parts.push(block(content.length === 1 ? keepListMarker(rendered, original.raw, content[0]!) : rendered))
        offset = original.end
      }
    }

    const terminalInsertion = start === end && left && !right
    const leading = terminalInsertion
      ? nodes.findIndex(node => !emptyParagraph(node))
      : start < end && first ? first.start - oldStart : 0
    let trailing = start < end && last ? oldEnd - last.end : 0
    if (terminalInsertion) {
      while (emptyParagraph(nodes[nodes.length - 1 - trailing]!)) trailing += 1
    }
    const keepLeft = nodes.length >= leading && nodes.slice(0, leading).every(emptyParagraph)
    const keepRight = nodes.length >= trailing && nodes.slice(nodes.length - trailing).every(emptyParagraph)
    const innerFrom = from + (keepLeft ? leading : 0)
    const innerTo = to - (keepRight ? trailing : 0)
    const chunks: string[] = []
    let index = innerFrom
    for (const match of moved) {
      const prefix = render(current.slice(index, match.index))
      if (prefix) chunks.push(prefix)
      chunks.push(this.blocks[match.block]!.raw)
      index = match.index + match.size
    }
    const suffix = render(current.slice(index, innerTo))
    if (suffix) chunks.push(suffix)
    const replacement = chunks.join(separator)

    if (start === end) {
      if (right) {
        // The replacement already renders the implicit paragraphs in this gap.
        const prefix = resizeGap(before, oldStart - oldEnd, 0, lineEnding)
        return [gap(prefix), block(replacement), gap(separator, true)]
      }
      if (terminalInsertion) {
        // One trailing blank becomes the separator before the inserted block.
        const oldBlanks = Math.max(0, oldEnd - oldStart - 1)
        let prefix = resizeGap(before, leading - oldBlanks, 2, lineEnding)
        if (!/[\r\n]$/.test(prefix)) prefix += lineEnding
        const ending = this.envelope.trailingNewline
          ? /(?:\r\n|\n|\r)$/.exec(before)?.[0] ?? lineEnding
          : ''
        const tail = trailing ? separator.repeat(trailing) : ending
        return [gap(prefix, true), block(replacement), gap(tail)]
      }
      return [block(replacement), gap(this.envelope.trailingNewline && replacement ? lineEnding : '')]
    }
    const definitions = this.gaps.slice(start + 1, end).filter(raw => raw.trim()).join('')
    if (!replacement) {
      const prefix = right || before.trim() ? before : ''
      const suffix = !right || after.trim() ? after : ''
      return [gap(prefix + definitions + suffix, true)]
    }
    return [
      gap((keepLeft || before.trim() ? before : left ? separator : '') + definitions),
      block(replacement),
      gap(keepRight || after.trim() ? after : right ? separator : ''),
    ]
  }
}
