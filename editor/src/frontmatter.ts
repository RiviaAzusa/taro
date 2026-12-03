import { parse as parseToml } from 'smol-toml'
import { isMap, isScalar, parseDocument, visit } from 'yaml'
import type { FrontmatterState } from './bridge/protocol.ts'

export interface MarkdownEnvelope {
  rawDiskMarkdown: string
  bom: string
  body: string
  frontmatter: FrontmatterState | null
  frontmatterSeparator: string
  lineEnding: '\n' | '\r\n'
  trailingNewline: boolean
  hasUnclosedFrontmatter: boolean
}

function deepFreeze(value: unknown): unknown {
  if (value && typeof value === 'object' && !Object.isFrozen(value)) {
    Object.freeze(value)
    if (value instanceof Map) {
      for (const [key, entry] of value) {
        deepFreeze(key)
        deepFreeze(entry)
      }
    } else {
      Object.values(value).forEach(deepFreeze)
    }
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

function parseYaml(source: string): unknown {
  const doc = parseDocument(source, { intAsBigInt: true })
  const issue = doc.errors[0] ?? doc.warnings[0]
  if (issue) throw issue
  if (doc.contents === null) return null
  if (!isMap(doc.contents) || doc.contents.items.some(({ key }) => !isScalar(key) || typeof key.value !== 'string')) {
    throw new Error('Expected a YAML mapping with text keys.')
  }
  visit(doc, {
    Scalar(_key, scalar) {
      const value = scalar.value
      if (typeof value === 'bigint' && Number.isSafeInteger(Number(value))) scalar.value = Number(value)
    },
  })
  return Object.fromEntries(doc.toJS({ mapAsMap: true }) as Map<string, unknown>)
}

function readLineEnd(source: string, start: number): number {
  if (source[start] === '\r' && source[start + 1] === '\n') return start + 2
  return start + 1
}

export function parseFrontmatter(
  source: string,
): { frontmatter: FrontmatterState | null; separator: string; body: string; unclosed: boolean } {
  const opening = /^(---|\+\+\+)(\r\n|\n|\r)/.exec(source)
  if (!opening) return { frontmatter: null, separator: '', body: source, unclosed: false }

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

    if (closingDelimiters.includes(delimiter === '---' ? line.trimEnd() : line.trim())) {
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
      const remainder = source.slice(nextLineStart)
      const separator = /^(?:[ \t]*(?:\r\n|\n|\r))+/.exec(remainder)?.[0] ?? ''
      return {
        frontmatter: { format, raw, data, ...(error ? { error } : {}) },
        separator,
        body: remainder.slice(separator.length),
        unclosed: false,
      }
    }

    if (lineEnd === source.length) break
    lineStart = nextLineStart
  }

  return { frontmatter: null, separator: '', body: source, unclosed: true }
}

export function parseMarkdownEnvelope(markdown: string): MarkdownEnvelope {
  const bom = markdown.startsWith('\uFEFF') ? '\uFEFF' : ''
  const withoutBom = bom ? markdown.slice(1) : markdown
  const { frontmatter, separator, body, unclosed } = parseFrontmatter(withoutBom)
  return {
    rawDiskMarkdown: markdown,
    bom,
    body: body.replace(/\r\n?/g, '\n'),
    frontmatter,
    frontmatterSeparator: separator,
    lineEnding: /\r\n/.test(markdown) ? '\r\n' : '\n',
    trailingNewline: /(?:\r\n|\r|\n)$/.test(markdown),
    hasUnclosedFrontmatter: unclosed,
  }
}

function wrapMarkdownBody(envelope: MarkdownEnvelope, body: string): string {
  const raw = envelope.frontmatter?.raw ?? ''
  const separator = envelope.frontmatterSeparator
    || (body && raw && !/[\r\n]$/.test(raw) ? envelope.lineEnding : '')
  return `${envelope.bom}${raw}${separator}${body}`
}

export function serializeMarkdownEnvelope(envelope: MarkdownEnvelope, bodyMarkdown: string): string {
  let body = bodyMarkdown.replace(/\r\n?/g, '\n')
  if (!body) return wrapMarkdownBody(envelope, '')
  if (envelope.trailingNewline) {
    if (!body.endsWith('\n')) body += '\n'
  } else {
    body = body.replace(/\n$/, '')
  }
  if (envelope.lineEnding === '\r\n') body = body.replace(/\n/g, '\r\n')
  return wrapMarkdownBody(envelope, body)
}

function stripContainerPrefixes(line: string): string {
  let rest = line
  for (let depth = 0; depth < 12; depth += 1) {
    const quote = /^[ \t]*>[ \t]?/.exec(rest)
    if (quote) {
      rest = rest.slice(quote[0].length)
      continue
    }
    const list = /^[ \t]*(?:[-+*]|\d+[.)])[ \t]+/.exec(rest)
    if (list) {
      rest = rest.slice(list[0].length)
      continue
    }
    break
  }
  return rest
}

function outsideFencedCode(source: string): string {
  let marker = ''
  let fenceLength = 0
  return source
    .split(/\r\n|\r|\n/)
    .filter(line => {
      const candidate = stripContainerPrefixes(line)
      const fence = /^[ \t]*(`{3,}|~{3,})(.*)$/.exec(candidate)
      if (marker) {
        if (
          fence
          && fence[1]!.charAt(0) === marker
          && fence[1]!.length >= fenceLength
          && !fence[2]!.trim()
        ) {
          marker = ''
          fenceLength = 0
        }
        return false
      }
      if (!fence) return true
      marker = fence[1]!.charAt(0)
      fenceLength = fence[1]!.length
      return false
    })
    .join('\n')
}

export function hasUnsafeSourceEdges(source: string): boolean {
  const outsideCode = outsideFencedCode(source)
  const blockMathDelimiters = (outsideCode.match(/\$\$/g) ?? []).length
  const squareMathOpen = (outsideCode.match(/\\\[/g) ?? []).length
  const squareMathClose = (outsideCode.match(/\\\]/g) ?? []).length
  const comments = (outsideCode.match(/<!--/g) ?? []).length
  const commentEnds = (outsideCode.match(/-->/g) ?? []).length
  return blockMathDelimiters % 2 !== 0
    || squareMathOpen !== squareMathClose
    || comments !== commentEnds
}
