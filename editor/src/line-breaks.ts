import type { Editor, JSONContent } from '@tiptap/core'
import { Fragment, type Node } from '@tiptap/pm/model'

interface MarkedToken {
  type?: string
  raw?: string
  text?: string
  tokens?: MarkedToken[]
}

function emptyParagraphNode(node: Node): boolean {
  return node.type.name === 'paragraph' && node.content.size === 0
}

function emptyParagraphJSON(node: JSONContent): boolean {
  return node.type === 'paragraph' && !node.content?.length
}

export function isBodyParagraphNode(node?: Node | null): boolean {
  if (!node || node.type.name !== 'paragraph') return false
  return !(node.childCount === 1 && node.firstChild?.type.name === 'image')
}

export function isBodyParagraphJSON(node?: JSONContent): boolean {
  if (!node || node.type !== 'paragraph') return false
  return !(node.content?.length === 1 && node.content[0]?.type === 'image')
}

function countNewlines(raw: string): number {
  return raw.replace(/\r\n?/g, '\n').match(/\n/g)?.length ?? 0
}

function trailingSpaceRaw(raw: string): string {
  return /(?:(?:\r\n|\r|\n)[ \t]*)+$/.exec(raw)?.[0] ?? ''
}

function emptyCountForGap(
  leftIsPara: boolean | null,
  rightIsPara: boolean | null,
  lines: number,
  hasDef: boolean,
  afterDefLines: number,
): number {
  if (hasDef) {
    if (leftIsPara === true && rightIsPara === true) return Math.max(1, afterDefLines - 1)
    return 0
  }
  if (leftIsPara === null && rightIsPara === null) return lines ? lines + 1 : 0
  if (leftIsPara === null) return rightIsPara ? lines : Math.max(0, lines - 1)
  if (rightIsPara === null) return leftIsPara ? lines : Math.max(0, lines - 1)
  if (leftIsPara && rightIsPara) return Math.max(0, lines - 1)
  if (leftIsPara || rightIsPara) return Math.max(0, lines - 2)
  return Math.max(0, lines - 3)
}

function makeEmptyParagraphs(count: number): JSONContent[] {
  return Array.from({ length: count }, () => ({ type: 'paragraph', content: [] }))
}

// Adjacent non-empty top-level paragraphs represent single-newline lines of one
// logical Markdown paragraph. Join them before matching original Markdown blocks.
export function markdownBlocks(doc: Node): Node[] {
  const nodes: Node[] = []
  for (let i = 0; i < doc.childCount; i++) {
    const node = doc.child(i)
    if (!isBodyParagraphNode(node) || emptyParagraphNode(node)) {
      nodes.push(node)
      continue
    }
    const next = doc.maybeChild(i + 1)
    if (!isBodyParagraphNode(next) || emptyParagraphNode(next!)) {
      nodes.push(node)
      continue
    }
    const content = [...node.children]
    while (i + 1 < doc.childCount) {
      const candidate = doc.child(i + 1)
      if (!isBodyParagraphNode(candidate) || emptyParagraphNode(candidate)) break
      content.push(doc.type.schema.nodes.softBreak!.create(), ...candidate.children)
      i += 1
    }
    nodes.push(node.copy(Fragment.fromArray(content)))
  }
  return nodes
}

export function collapseParagraphJSON(nodes: JSONContent[]): JSONContent[] {
  const result: JSONContent[] = []
  for (let i = 0; i < nodes.length; i++) {
    const node = nodes[i]!
    if (!isBodyParagraphJSON(node) || emptyParagraphJSON(node)) {
      result.push(node)
      continue
    }
    const next = nodes[i + 1]
    if (!isBodyParagraphJSON(next) || emptyParagraphJSON(next!)) {
      result.push(node)
      continue
    }
    const content: JSONContent[] = [...(node.content ?? [])]
    while (i + 1 < nodes.length) {
      const candidate = nodes[i + 1]!
      if (!isBodyParagraphJSON(candidate) || emptyParagraphJSON(candidate)) break
      content.push({ type: 'softBreak' }, ...(candidate.content ?? []))
      i += 1
    }
    result.push({ ...node, content })
  }
  return result
}

export function installMarkdownLines(editor: Editor, manager: NonNullable<Editor['markdown']>) {
  const internal = manager as unknown as {
    parseTokens(tokens: MarkedToken[], parseImplicitEmptyParagraphs?: boolean): JSONContent[]
    parseToken(token: MarkedToken, parseImplicitEmptyParagraphs?: boolean): JSONContent | JSONContent[] | null
  }
  const baseParseTokens = internal.parseTokens.bind(manager)
  const baseParseToken = internal.parseToken.bind(manager)
  let depth = 0

  function parseParagraphLines(token: MarkedToken): JSONContent[] {
    const inline = token.tokens
    if (!Array.isArray(inline) || !inline.some(child => child.type === 'softBreak')) {
      const parsed = baseParseToken(token, false)
      return !parsed ? [] : Array.isArray(parsed) ? parsed : [parsed]
    }
    const groups: MarkedToken[][] = [[]]
    for (const child of inline) {
      if (child.type === 'softBreak') groups.push([])
      else groups[groups.length - 1]!.push(child)
    }
    const nodes: JSONContent[] = []
    for (const group of groups) {
      if (!group.length) {
        nodes.push({ type: 'paragraph', content: [] })
        continue
      }
      const lineToken: MarkedToken = {
        ...token,
        tokens: group,
        text: group.map(item => item.raw ?? item.text ?? '').join(''),
      }
      const parsed = baseParseToken(lineToken, false)
      if (!parsed) continue
      if (Array.isArray(parsed)) nodes.push(...parsed)
      else nodes.push(parsed)
    }
    return nodes
  }

  internal.parseTokens = (tokens, parseImplicitEmptyParagraphs = false) => {
    if (!parseImplicitEmptyParagraphs || depth > 0) {
      return baseParseTokens(tokens, parseImplicitEmptyParagraphs)
    }
    depth += 1
    try {
      const output: JSONContent[] = []
      let leftIsPara: boolean | null = null
      let gapLines = 0
      let hasDef = false
      let afterDefLines = 0

      for (const token of tokens) {
        if (token.type === 'space') {
          const lines = countNewlines(token.raw ?? '')
          gapLines += lines
          if (hasDef) afterDefLines += lines
          continue
        }
        if (token.type === 'def') {
          const tail = trailingSpaceRaw(token.raw ?? '')
          hasDef = true
          afterDefLines = countNewlines(tail)
          continue
        }

        const parsed = token.type === 'paragraph'
          ? parseParagraphLines(token)
          : (() => {
              const res = baseParseToken(token, false)
              return !res ? [] : Array.isArray(res) ? res : [res]
            })()

        if (!parsed.length) {
          const tail = trailingSpaceRaw(token.raw ?? '')
          const lines = countNewlines(tail)
          gapLines += lines
          if (hasDef) afterDefLines += lines
          continue
        }

        const rightIsPara = isBodyParagraphJSON(parsed[0])
        const blanks = emptyCountForGap(leftIsPara, rightIsPara, gapLines, hasDef, afterDefLines)
        if (blanks) output.push(...makeEmptyParagraphs(blanks))
        output.push(...parsed)

        leftIsPara = isBodyParagraphJSON(parsed.at(-1))
        const tail = trailingSpaceRaw(token.raw ?? '')
        gapLines = countNewlines(tail)
        hasDef = false
        afterDefLines = 0
      }

      const trailingBlanks = emptyCountForGap(leftIsPara, null, gapLines, hasDef, afterDefLines)
      if (trailingBlanks) output.push(...makeEmptyParagraphs(trailingBlanks))
      return output
    } finally {
      depth -= 1
    }
  }

  const baseSerialize = manager.serialize.bind(manager)
  manager.serialize = doc => {
    if (!doc || Array.isArray(doc) || doc.type !== 'doc') return baseSerialize(doc)
    const content = doc.content ?? []
    if (!content.length) return ''
    const blocks = collapseParagraphJSON(content)
    if (blocks.every(emptyParagraphJSON)) {
      return '\n'.repeat(Math.max(0, blocks.length - 1))
    }
    let result = ''
    for (let i = 0; i < blocks.length; i++) {
      const node = blocks[i]!
      const prev = blocks[i - 1]
      if (prev) {
        result += isBodyParagraphJSON(prev) && isBodyParagraphJSON(node) ? '\n' : '\n\n'
      }
      if (emptyParagraphJSON(node)) continue
      const rendered = baseSerialize({ type: 'doc', content: [node] })
      result += isBodyParagraphJSON(node) ? rendered : rendered.replace(/^\n+|\n+$/g, '')
    }
    return result
  }

  editor.getMarkdown = () => manager.serialize({
    type: 'doc', content: markdownBlocks(editor.state.doc).map(node => node.toJSON()),
  })
}
