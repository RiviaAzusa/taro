import type { Editor } from '@tiptap/core'
import type { Node } from '@tiptap/pm/model'
import { collapseParagraphJSON, isBodyParagraphNode, markdownBlocks } from './line-breaks.ts'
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

function isParagraph(node?: Node): boolean {
  return isBodyParagraphNode(node)
}

function resizeGap(raw: string, delta: number, minimum: number, lineEnding: string): string {
  if (delta === 0 && minimum === 0) return raw
  const breaks = [...raw.matchAll(/\r\n|\n|\r/g)]
  if (delta >= 0) {
    const added = Math.max(0, minimum - breaks.length) + delta
    return raw + (raw.endsWith('\r') && lineEnding === '\n' ? '\r' : lineEnding).repeat(added)
  }
  // Only remove blank lines from the end of the gap, after any definitions.
  const cutoff = breaks[Math.max(minimum, breaks.length + delta)]?.index
  return cutoff !== undefined && !raw.slice(cutoff).trim() ? raw.slice(0, cutoff) : raw
}

function gapNewlineCount(
  leftIsPara: boolean | null,
  rightIsPara: boolean | null,
  emptyCount: number,
): number {
  if (leftIsPara === null && rightIsPara === null) return Math.max(0, emptyCount - 1)
  if (leftIsPara === null) return rightIsPara ? emptyCount : emptyCount ? emptyCount + 1 : 0
  if (rightIsPara === null) return leftIsPara ? emptyCount : emptyCount ? emptyCount + 1 : 0
  if (leftIsPara && rightIsPara) return emptyCount + 1
  if (leftIsPara || rightIsPara) return emptyCount + 2
  return emptyCount ? emptyCount + 3 : 2
}

/** One lexer token is the smallest replaceable unit, even when it produces several nodes. */
export class MarkdownSource {
  private readonly nodes: Node[]
  private readonly blocks: SourceBlock[] = []
  private readonly gaps: string[] = []
  private readonly origins = new WeakMap<Node, number>()
  private readonly indexes = new Map<number, number>()

  constructor(private readonly editor: Editor, private readonly envelope: MarkdownEnvelope, doc = editor.state.doc) {
    this.nodes = markdownBlocks(doc)
    const manager = editor.markdown!
    const { body, rawBody } = envelope
    if (!body.trim()) return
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
      const parsed = collapseParagraphJSON(manager.parse(syntax).content ?? [])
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
    const current = markdownBlocks(this.editor.state.doc)
    if (!this.gaps.length) {
      const markdown = this.editor.markdown!.serialize({ type: 'doc', content: current.map(node => node.toJSON()) })
      return markdown.replaceAll('\n', this.envelope.lineEnding)
    }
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
    const joinSep = (leftPara: boolean, rightPara: boolean) => leftPara && rightPara ? lineEnding : separator
    const render = (content: Node[]) => {
      const markdown = this.editor.markdown!.serialize({ type: 'doc', content: content.map(node => node.toJSON()) })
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
    const leftNode = left ? this.nodes[oldStart - 1] : undefined
    const rightNode = right ? this.nodes[oldEnd] : undefined
    const leftIsPara = left ? isParagraph(leftNode) : null
    const rightIsPara = right ? isParagraph(rightNode) : null
    const oldEmptyCount = oldEnd - oldStart

    if (start === end && nodes.every(emptyParagraph)) {
      const newEmptyCount = nodes.length
      if (newEmptyCount === oldEmptyCount) return [gap(before)]
      const target = gapNewlineCount(leftIsPara, rightIsPara, newEmptyCount)
      const oldLogical = gapNewlineCount(leftIsPara, rightIsPara, oldEmptyCount)
      const actualBreaks = before.match(/\r\n|\n|\r/g)?.length ?? 0
      const delta = target - oldLogical
      if (delta >= 0) {
        const added = before.trim()
          ? delta
          : Math.max(0, target - actualBreaks)
        return [gap(resizeGap(before, added, 0, lineEnding), false)]
      }
      const minimum = left && right ? 2
        : left && !right && !leftIsPara && this.envelope.trailingNewline ? 1 : 0
      return [gap(resizeGap(before, delta, minimum, lineEnding), true)]
    }

    if (nodes.length === oldEmptyCount && moved.length === 0) {
      // Keep each gap when the replacement leaves its implicit blank paragraphs alone.
      let offset = oldStart
      const parts: MarkdownPart[] = []
      for (let index = start; index <= end; index += 1) {
        const original = index === end ? undefined : this.blocks[index]
        const gapEnd = original?.start ?? oldEnd
        const content = original && nodes.slice(original.start - oldStart, original.end - oldStart)
        if (!nodes.slice(offset - oldStart, gapEnd - oldStart).every(emptyParagraph) ||
            (content && (emptyParagraph(content[0]!) || emptyParagraph(content.at(-1)!)))) break
        parts.push(gap(this.gaps[index]!))
        if (!original || !content) return parts
        const rendered = render(content)
        parts.push(block(content.length === 1 ? keepListMarker(rendered, original.raw, content[0]!) : rendered))
        offset = original.end
      }
    }

    const terminalInsertion = start === end && left && !right
    let leading = terminalInsertion
      ? nodes.findIndex(node => !emptyParagraph(node))
      : start < end && first ? first.start - oldStart : 0
    let trailing = start < end && last ? oldEnd - last.end : 0
    if (start < end && first && last) {
      // The same line breaks stand for one more empty paragraph next to text than next to other blocks.
      const extra = (outer: boolean | null, old: Node, side: Node[], count: number) =>
        !isParagraph(old) && isParagraph(side.find(node => !emptyParagraph(node))) &&
        (outer || count > 0) && side.slice(0, count + 1).every(emptyParagraph) ? 1 : 0
      leading += extra(leftIsPara, this.nodes[first.start]!, nodes, leading)
      trailing += extra(rightIsPara, this.nodes[last.end - 1]!, nodes.slice().reverse(), trailing)
    }
    if (terminalInsertion) {
      while (emptyParagraph(nodes[nodes.length - 1 - trailing]!)) trailing += 1
    }
    const keepLeft = nodes.length >= leading && nodes.slice(0, leading).every(emptyParagraph)
    const keepRight = nodes.length >= trailing && nodes.slice(nodes.length - trailing).every(emptyParagraph)
    let actualLeading = 0
    while (actualLeading < nodes.length && emptyParagraph(nodes[actualLeading]!)) actualLeading += 1
    let actualTrailing = 0
    while (actualTrailing < nodes.length - actualLeading &&
      emptyParagraph(nodes[nodes.length - 1 - actualTrailing]!)) actualTrailing += 1
    const trimDefLeft = !terminalInsertion && start < end && !keepLeft && Boolean(before.trim())
    const trimDefRight = !terminalInsertion && start < end && !keepRight && Boolean(after.trim())
    const innerFrom = from + (keepLeft ? leading : trimDefLeft ? actualLeading : 0)
    const innerTo = to - (keepRight ? trailing : trimDefRight ? actualTrailing : 0)
    const chunkParts: { raw: string; firstPara: boolean; lastPara: boolean }[] = []
    let index = innerFrom
    for (const match of moved) {
      if (match.index > index) {
        const slice = current.slice(index, match.index)
        const prefix = render(slice)
        if (prefix) chunkParts.push({ raw: prefix, firstPara: isParagraph(slice[0]), lastPara: isParagraph(slice.at(-1)) })
      }
      const movedNodes = current.slice(match.index, match.index + match.size)
      chunkParts.push({
        raw: this.blocks[match.block]!.raw,
        firstPara: isParagraph(movedNodes[0]),
        lastPara: isParagraph(movedNodes.at(-1)),
      })
      index = match.index + match.size
    }
    if (innerTo > index) {
      const slice = current.slice(index, innerTo)
      const suffix = render(slice)
      if (suffix || slice.some(emptyParagraph)) {
        chunkParts.push({ raw: suffix, firstPara: isParagraph(slice[0]), lastPara: isParagraph(slice.at(-1)) })
      }
    }
    let replacement = ''
    for (let i = 0; i < chunkParts.length; i++) {
      const part = chunkParts[i]!
      const prev = chunkParts[i - 1]
      if (prev) replacement += joinSep(prev.lastPara, part.firstPara)
      replacement += part.raw
    }

    const firstInnerNode = current[innerFrom]
    const lastInnerNode = current[innerTo - 1]
    const leftEdgeSep = left ? joinSep(Boolean(leftIsPara), isParagraph(firstInnerNode)) : ''
    const rightEdgeSep = right ? joinSep(isParagraph(lastInnerNode), Boolean(rightIsPara)) : ''

    if (start === end) {
      if (right) {
        // The replacement already renders the implicit paragraphs in this gap.
        const stripped = gapNewlineCount(leftIsPara, rightIsPara, oldEmptyCount) -
          (left ? (leftIsPara && isParagraph(firstInnerNode) ? 1 : 2) : 0)
        const minBreaks = left ? (leftIsPara && isParagraph(firstInnerNode) ? 1 : 2) : 0
        const prefix = resizeGap(before, -stripped, minBreaks, lineEnding)
        return [gap(prefix), block(replacement), gap(rightEdgeSep, true)]
      }
      if (terminalInsertion) {
        const actualBreaks = before.match(/\r\n|\n|\r/g)?.length ?? 0
        const neededBreaks = gapNewlineCount(leftIsPara, isParagraph(firstInnerNode), leading)
        const minBreaks = leftIsPara && isParagraph(firstInnerNode) ? 1 : 2
        let prefix: string
        if (before.trim()) {
          const delta = Math.max(0, leading - Math.max(1, oldEmptyCount))
          prefix = resizeGap(before, delta, 0, lineEnding)
        } else if (neededBreaks >= actualBreaks) {
          prefix = resizeGap(before, neededBreaks - actualBreaks, 0, lineEnding)
        } else {
          prefix = resizeGap(before, neededBreaks - actualBreaks, minBreaks, lineEnding)
        }
        if (!/[\r\n]$/.test(prefix)) prefix += lineEnding
        const tailSep = trailing
          ? (isParagraph(lastInnerNode) ? lineEnding.repeat(trailing) : separator + lineEnding.repeat(trailing - 1))
          : ''
        return [gap(prefix, true), block(replacement), gap(tailSep)]
      }
      return [block(replacement), gap(this.envelope.trailingNewline && replacement ? lineEnding : '')]
    }
    const definitions = this.gaps.slice(start + 1, end).filter(raw => raw.trim()).join('')
    if (!replacement && innerFrom >= innerTo) {
      const prefix = right || before.trim() ? before : ''
      const suffix = !right || after.trim() ? after : ''
      return [gap(prefix + definitions + suffix, true)]
    }
    const leftGap = trimDefLeft
      ? resizeGap(before, actualLeading - leading, 2, lineEnding)
      : keepLeft || before.trim() ? before : leftEdgeSep
    let rightGap = trimDefRight
      ? resizeGap(after, actualTrailing - trailing, 2, lineEnding)
      : keepRight || after.trim() ? after : rightEdgeSep
    const coreDefinitions = definitions
      .replace(/^(?:[ \t]*(?:\r\n|\r|\n))+/, '')
      .replace(/(?:(?:\r\n|\r|\n)[ \t]*)+$/, '')
    if (coreDefinitions) {
      const trailingAfterDef = right && (rightGap.match(/\r\n|\n|\r/g)?.length ?? 0) < 2
        ? separator : rightGap
      rightGap = separator + coreDefinitions + trailingAfterDef
    }
    return [
      gap(leftGap),
      block(replacement),
      gap(rightGap),
    ]
  }
}
