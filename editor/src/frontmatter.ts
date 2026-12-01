import { parse as parseToml } from 'smol-toml'
import { parse as parseYaml } from 'yaml'
import type { FrontmatterState } from './bridge/protocol.ts'

export interface MarkdownEnvelope {
  rawDiskMarkdown: string
  bom: string
  body: string
  frontmatter: FrontmatterState | null
  lineEnding: '\n' | '\r\n'
  trailingNewline: boolean
  hasUnclosedFrontmatter: boolean
}

function deepFreeze(value: unknown): unknown {
  if (value && typeof value === 'object' && !Object.isFrozen(value)) {
    Object.freeze(value)
    Object.values(value).forEach(deepFreeze)
  }
  return value
}

function metadataRecord(value: unknown): Readonly<Record<string, unknown>> | null {
  if (value === null || value === undefined) return null
  if (typeof value === 'object' && !Array.isArray(value)) {
    return deepFreeze(value) as Readonly<Record<string, unknown>>
  }
  return deepFreeze({ value }) as Readonly<Record<string, unknown>>
}

function readLineEnd(source: string, start: number): number {
  if (source[start] === '\r' && source[start + 1] === '\n') return start + 2
  return start + 1
}

export function parseFrontmatter(
  source: string,
): { frontmatter: FrontmatterState | null; body: string; unclosed: boolean } {
  const opening = /^(---|\+\+\+)(\r\n|\n|\r)/.exec(source)
  if (!opening) return { frontmatter: null, body: source, unclosed: false }

  const delimiter = opening[1]!
  const openingLength = opening[0].length
  const closingDelimiters = delimiter === '---' ? ['---', '...'] : ['+++']
  let lineStart = openingLength

  while (lineStart <= source.length) {
    let lineEnd = lineStart
    while (lineEnd < source.length && source[lineEnd] !== '\n' && source[lineEnd] !== '\r') {
      lineEnd += 1
    }
    const line = source.slice(lineStart, lineEnd)
    const nextLineStart = lineEnd < source.length ? readLineEnd(source, lineEnd) : lineEnd

    if (closingDelimiters.includes(line.trim())) {
      const raw = source.slice(0, nextLineStart)
      const metadataSource = source
        .slice(openingLength, lineStart)
        .replace(/\r\n?/g, '\n')
      const format = delimiter === '---' ? 'yaml' : 'toml'
      let data: Readonly<Record<string, unknown>> | null = null
      let error: string | undefined
      try {
        data = metadataRecord(format === 'yaml' ? parseYaml(metadataSource) : parseToml(metadataSource))
      } catch (cause) {
        error = cause instanceof Error ? cause.message : String(cause)
      }
      return {
        frontmatter: { format, raw, data, ...(error ? { error } : {}) },
        body: source.slice(nextLineStart),
        unclosed: false,
      }
    }

    if (lineEnd === source.length) break
    lineStart = nextLineStart
  }

  return { frontmatter: null, body: source, unclosed: true }
}

export function parseMarkdownEnvelope(markdown: string): MarkdownEnvelope {
  const bom = markdown.startsWith('\uFEFF') ? '\uFEFF' : ''
  const withoutBom = bom ? markdown.slice(1) : markdown
  const { frontmatter, body, unclosed } = parseFrontmatter(withoutBom)
  return {
    rawDiskMarkdown: markdown,
    bom,
    body: body.replace(/\r\n?/g, '\n'),
    frontmatter,
    lineEnding: /\r\n/.test(markdown) ? '\r\n' : '\n',
    trailingNewline: /(?:\r\n|\r|\n)$/.test(markdown),
    hasUnclosedFrontmatter: unclosed,
  }
}

export function serializeMarkdownEnvelope(
  envelope: MarkdownEnvelope,
  bodyMarkdown: string,
): string {
  let body = bodyMarkdown.replace(/\r\n?/g, '\n')
  if (!body) return `${envelope.bom}${envelope.frontmatter?.raw ?? ''}`
  if (envelope.trailingNewline) {
    if (!body.endsWith('\n')) body += '\n'
  } else {
    body = body.replace(/\n$/, '')
  }
  if (envelope.lineEnding === '\r\n') body = body.replace(/\n/g, '\r\n')
  return `${envelope.bom}${envelope.frontmatter?.raw ?? ''}${body}`
}

function outsideFencedCode(source: string): string {
  let fence = ''
  return source
    .split(/\r\n|\r|\n/)
    .filter(line => {
      const opening = /^[ \t]*(`{3,}|~{3,})/.exec(line)
      if (!opening) return !fence
      const marker = opening[1]!.charAt(0)
      if (fence && marker === fence) fence = ''
      else if (!fence) fence = marker
      return false
    })
    .join('\n')
}

export function hasUnsafeSourceEdges(source: string): boolean {
  const outsideCode = outsideFencedCode(source)
  const blockMathDelimiters = (outsideCode.match(/\$\$/g) ?? []).length
  const squareMathDelimiters = (
    outsideCode.match(/\\\[[\s\S]*?\\\]/g) ?? []
  ).length
  const comments = (outsideCode.match(/<!--/g) ?? []).length
  const commentEnds = (outsideCode.match(/-->/g) ?? []).length
  return blockMathDelimiters % 2 !== 0
    || squareMathDelimiters % 2 !== 0
    || comments !== commentEnds
}
