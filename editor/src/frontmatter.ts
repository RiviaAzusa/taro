import { parse as parseToml } from 'smol-toml'
import { isMap, isScalar, parseDocument, stringify, visit } from 'yaml'
import type { FrontmatterEntry, FrontmatterState } from './bridge/protocol.ts'

export interface MarkdownEnvelope {
  rawDiskMarkdown: string
  bom: string
  body: string
  rawBody: string
  frontmatter: FrontmatterState | null
  frontmatterSeparator: string
  lineEnding: '\n' | '\r\n' | '\r'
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

function frontmatterValue(value: unknown): string {
  if (value == null) return '—'
  return typeof value === 'object'
    ? stringify(value, { collectionStyle: 'flow', lineWidth: 0 }).trimEnd()
    : String(value)
}

function formatEntries(data: Readonly<Record<string, unknown>> | null): FrontmatterEntry[] {
  return Object.entries(data ?? {}).map(([key, value]) => {
    if (Array.isArray(value) && value.length) return { key, values: value.map(frontmatterValue) }
    if (value == null || value === '' || Array.isArray(value)) return { key, value: '—', isEmpty: true }
    return { key, value: frontmatterValue(value) }
  })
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
      let entries: FrontmatterEntry[] = []
      let error: string | undefined
      try {
        data = metadataRecord(format === 'yaml' ? parseYaml(metadataSource) : parseToml(metadataSource))
        entries = formatEntries(data)
      } catch (cause) {
        error = cause instanceof Error ? cause.message : String(cause)
      }
      const remainder = source.slice(nextLineStart)
      const separator = /^(?:[ \t]*(?:\r\n|\n|\r))+/.exec(remainder)?.[0] ?? ''
      return {
        frontmatter: { format, raw, data, entries, ...(error ? { error } : {}) },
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

// Resolve on demand against the same normalized text shown by the textarea.
export function propertyLine(frontmatter: FrontmatterState, key: string | null): number {
  const lines = normalizeLineEndings(frontmatter.raw).trimEnd().split('\n').slice(1, -1)
  const body = lines.join('\n')
  if (frontmatter.format === 'yaml') {
    const doc = parseDocument(body)
    const issue = doc.errors[0] ?? doc.warnings[0]
    if (issue) return Math.min(lines.length, issue.linePos?.[0].line ?? 1)
    if (isMap(doc.contents)) {
      for (const pair of doc.contents.items) {
        if (isScalar(pair.key) && pair.key.value === key && pair.key.range) {
          return body.slice(0, pair.key.range[0]).split('\n').length
        }
      }
    }
  } else if (key !== null) {
    const index = lines.findIndex(line => {
      const name = line.trim().replace(/^\[+/, '').split(/[=.\]]/, 1)[0]!.trim()
      return name === key || name === JSON.stringify(key) || name === "'" + key + "'"
    })
    if (index >= 0) return index + 1
  } else {
    try { parseToml(body) } catch (error) {
      if (error instanceof Error && 'line' in error && typeof error.line === 'number') {
        return Math.min(lines.length, error.line)
      }
    }
  }
  return 1
}

export function normalizeLineEndings(source: string): string {
  return source.replace(/\r\n?/g, '\n')
}

function dominantLineEnding(source: string): MarkdownEnvelope['lineEnding'] {
  const counts = new Map<MarkdownEnvelope['lineEnding'], number>()
  for (const ending of source.match(/\r\n|\r|\n/g) ?? []) {
    const style = ending as MarkdownEnvelope['lineEnding']
    counts.set(style, (counts.get(style) ?? 0) + 1)
  }
  let dominant: MarkdownEnvelope['lineEnding'] = '\n'
  let count = 0
  // In a tie, use the first authored newline.
  for (const [ending, occurrences] of counts) {
    if (occurrences <= count) continue
    dominant = ending
    count = occurrences
  }
  return dominant
}

export function rawOffsetAt(source: string, offset: number, start = 0): number {
  while (offset > 0 && start < source.length) {
    start += source[start] === '\r' && source[start + 1] === '\n' ? 2 : 1
    offset -= 1
  }
  return start
}

export function applySourceEdit(
  raw: string,
  value: string,
  lineEnding: MarkdownEnvelope['lineEnding'],
  selection?: readonly [number, number],
): string {
  const previous = normalizeLineEndings(raw)
  value = normalizeLineEndings(value)
  let start = 0
  let oldEnd = previous.length
  let newEnd = value.length
  if (selection && value.startsWith(previous.slice(0, selection[0])) &&
      value.endsWith(previous.slice(selection[1])) &&
      value.length >= selection[0] + previous.length - selection[1]) {
    start = selection[0]
    oldEnd = selection[1]
    newEnd -= previous.length - oldEnd
  } else {
    while (start < oldEnd && start < newEnd && previous[start] === value[start]) start += 1
    while (oldEnd > start && newEnd > start && previous[oldEnd - 1] === value[newEnd - 1]) {
      oldEnd -= 1
      newEnd -= 1
    }
  }
  const from = rawOffsetAt(raw, start)
  const to = rawOffsetAt(raw, oldEnd - start, from)
  const inserted = value.slice(start, newEnd)
  const breaks = raw.slice(from, to).match(/\r\n|\r|\n/g)
  const keepBreaks = breaks && breaks.length === inserted.match(/\n/g)?.length
  let index = 0
  return raw.slice(0, from) + inserted.replaceAll('\n', () => keepBreaks ? breaks[index++]! : lineEnding) + raw.slice(to)
}

export function parseMarkdownEnvelope(markdown: string): MarkdownEnvelope {
  const bom = markdown.startsWith('\uFEFF') ? '\uFEFF' : ''
  const withoutBom = bom ? markdown.slice(1) : markdown
  const { frontmatter, separator, body, unclosed } = parseFrontmatter(withoutBom)
  return {
    rawDiskMarkdown: markdown,
    bom,
    body: normalizeLineEndings(body),
    rawBody: body,
    frontmatter,
    frontmatterSeparator: separator,
    lineEnding: dominantLineEnding(markdown),
    trailingNewline: /(?:\r\n|\r|\n)$/.test(markdown),
    hasUnclosedFrontmatter: unclosed,
  }
}

export function wrapMarkdownBody(envelope: MarkdownEnvelope, body: string): string {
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
  body = body.replaceAll('\n', envelope.lineEnding)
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
