import { Extension } from '@tiptap/core'
import { closeHistory } from '@tiptap/pm/history'
import { Fragment, type Node as ProseMirrorNode, type Schema } from '@tiptap/pm/model'
import { NodeSelection, Plugin, PluginKey, TextSelection, type EditorState } from '@tiptap/pm/state'
import { Decoration, DecorationSet, type EditorView } from '@tiptap/pm/view'
import type { SlashConfig, SlashSnippet } from './bridge/protocol.ts'

const slashPluginKey = new PluginKey('taroSlashInsert')

const builtInCommands = ['time', 'date', 'table', 'code', 'math', 'formula'] as const
type BlockKind = 'table' | 'code' | 'math'

export interface SlashMatch {
  /** Offset of the leading slash inside the inspected line/block text. */
  start: number
  raw: string
  name: string
  format?: string
}

export type SlashAction =
  | { type: 'text'; text: string }
  | { type: 'block'; block: BlockKind }

export const defaultSlashConfig: Required<Pick<SlashConfig, 'timeFormat' | 'dateFormat'>> & {
  snippets: SlashSnippet[]
} = {
  timeFormat: 'HH:mm',
  dateFormat: 'yyyy-MM-dd',
  snippets: [],
}

function formatNumber(value: number, width: number): string {
  return String(value).padStart(width, '0')
}

const weekdays = ['Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday']
const months = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September',
  'October', 'November', 'December']

/** Formats a local Date using yyyy/yy/MM/M/dd/d/HH/H/hh/h/mm/m/ss/s/SSS/EEE/EEEE/MMM/MMMM/a tokens. */
export function formatSlashDate(date: Date, format: string): string {
  const tokens: [string, string][] = [
    ['yyyy', formatNumber(date.getFullYear(), 4)],
    ['yy', formatNumber(date.getFullYear() % 100, 2)],
    ['MMMM', months[date.getMonth()] ?? ''],
    ['MMM', (months[date.getMonth()] ?? '').slice(0, 3)],
    ['MM', formatNumber(date.getMonth() + 1, 2)],
    ['M', String(date.getMonth() + 1)],
    ['EEEE', weekdays[date.getDay()] ?? ''],
    ['EEE', (weekdays[date.getDay()] ?? '').slice(0, 3)],
    ['dd', formatNumber(date.getDate(), 2)],
    ['d', String(date.getDate())],
    ['HH', formatNumber(date.getHours(), 2)],
    ['H', String(date.getHours())],
    ['hh', formatNumber(date.getHours() % 12 || 12, 2)],
    ['h', String(date.getHours() % 12 || 12)],
    ['mm', formatNumber(date.getMinutes(), 2)],
    ['m', String(date.getMinutes())],
    ['ss', formatNumber(date.getSeconds(), 2)],
    ['s', String(date.getSeconds())],
    ['SSS', formatNumber(date.getMilliseconds(), 3)],
    ['a', date.getHours() < 12 ? 'AM' : 'PM'],
  ]
  let output = ''
  for (let index = 0; index < format.length;) {
    const char = format[index]!
    if (char === "'") {
      if (format[index + 1] === "'") {
        output += "'"
        index += 2
        continue
      }
      const end = format.indexOf("'", index + 1)
      if (end < 0) {
        output += format.slice(index + 1)
        break
      }
      output += format.slice(index + 1, end)
      index = end + 1
      continue
    }
    const token = tokens.find(([name]) => format.startsWith(name, index))
    if (token) {
      output += token[1]
      index += token[0].length
      continue
    }
    output += char
    index += 1
  }
  return output
}

function snippets(config: SlashConfig): SlashSnippet[] {
  return (config.snippets ?? []).filter(snippet =>
    /^[\p{L}][\p{L}\p{N}_-]*$/u.test(snippet.name) && typeof snippet.text === 'string' && snippet.text.length > 0)
}

function commandNames(config: SlashConfig): string[] {
  const names: string[] = [...builtInCommands]
  for (const snippet of snippets(config)) {
    const name = snippet.name.toLowerCase()
    if (!names.includes(name)) names.push(name)
  }
  return names
}

function slashBoundary(text: string, index: number): boolean {
  if (index === 0) return true
  const previous = text[index - 1]!
  return /\s/.test(previous) || /[^\x00-\x7F]/.test(previous)
}

function slashCandidates(text: string): number[] {
  const positions: number[] = []
  for (let index = text.length - 1; index >= 0; index -= 1) {
    if (text[index] !== '/') continue
    if (!slashBoundary(text, index)) continue
    positions.push(index)
  }
  return positions
}

const commandPattern = /^\/([\p{L}][\p{L}\p{N}_-]*)(?::([^\s\r\n][^\r\n]*))?$/u

/** Finds a complete slash command ending at the caret. */
export function findSlashMatch(text: string, config: SlashConfig = {}): SlashMatch | null {
  const names = commandNames(config)
  for (const start of slashCandidates(text)) {
    const raw = text.slice(start)
    const match = commandPattern.exec(raw)
    if (!match) continue
    const name = match[1]!
    const lower = name.toLowerCase()
    if (!names.includes(lower)) continue
    const format = match[2]
    if (format !== undefined && lower !== 'time' && lower !== 'date') continue
    return { start, raw, name: lower, format }
  }
  return null
}

export function resolveSlashAction(
  match: SlashMatch,
  config: SlashConfig = {},
  now: Date = new Date(),
): SlashAction | null {
  const name = match.name.toLowerCase()
  if (name === 'time') {
    const format = (match.format ?? config.timeFormat)?.trim() || defaultSlashConfig.timeFormat
    return { type: 'text', text: formatSlashDate(now, format) }
  }
  if (name === 'date') {
    const format = (match.format ?? config.dateFormat)?.trim() || defaultSlashConfig.dateFormat
    return { type: 'text', text: formatSlashDate(now, format) }
  }
  if (name === 'table' || name === 'code' || name === 'math') {
    return { type: 'block', block: name }
  }
  if (name === 'formula') return { type: 'block', block: 'math' }
  const snippet = snippets(config).find(item => item.name.toLowerCase() === name)
  return snippet ? { type: 'text', text: snippet.text } : null
}

export interface SlashHint {
  start: number
  suffix: string
}

/** Returns inline ghost completion for a partially typed command. */
export function slashHint(text: string, config: SlashConfig = {}): SlashHint | null {
  for (const start of slashCandidates(text)) {
    const raw = text.slice(start)
    const match = /^\/([\p{L}\p{N}_-]*)?$/u.exec(raw)
    if (!match) continue
    const typed = (match[1] ?? '').toLowerCase()
    if (!typed) return { start, suffix: 'time  ·  date  ·  table  ·  code  ·  math' }
    const names = commandNames(config)
    const exact = names.find(name => name === typed)
    if (exact) return { start, suffix: '↵' }
    const matches = names.filter(name => name.startsWith(typed))
    if (matches.length === 1) {
      const name = matches[0]!
      return { start, suffix: name.slice(typed.length) }
    }
    return null
  }
  return null
}

function textBeforeCaret(state: EditorState): { text: string; head: number; blockStart: number } | null {
  const { selection } = state
  if (!(selection instanceof TextSelection) || !selection.empty) return null
  const { $head } = selection
  if (!$head.parent.isTextblock) return null
  const blockStart = $head.start()
  return {
    text: state.doc.textBetween(blockStart, $head.pos, '\n', '\ufffc'),
    head: $head.pos,
    blockStart,
  }
}

function literalNodes(schema: Schema, text: string): ProseMirrorNode[] {
  const nodes: ProseMirrorNode[] = []
  const lines = text.split('\n')
  lines.forEach((line, index) => {
    if (index > 0) nodes.push(schema.nodes.hardBreak!.create({ raw: '  \n' }))
    if (line) nodes.push(schema.text(line))
  })
  return nodes
}

function tableNode(schema: Schema): ProseMirrorNode | null {
  const table = schema.nodes.table
  const row = schema.nodes.tableRow
  const header = schema.nodes.tableHeader
  const cell = schema.nodes.tableCell
  const paragraph = schema.nodes.paragraph
  if (!table || !row || !header || !cell || !paragraph) return null
  const makeCell = (type: typeof cell) => type.create(null, paragraph.create())
  return table.create(null, [
    row.create(null, [makeCell(header), makeCell(header)]),
    row.create(null, [makeCell(cell), makeCell(cell)]),
  ])
}

function blockNode(schema: Schema, kind: BlockKind): ProseMirrorNode | null {
  if (kind === 'table') return tableNode(schema)
  if (kind === 'code') return schema.nodes.codeBlock?.create(null, []) ?? null
  return schema.nodes.mathBlock?.create({ raw: '$$\n\n$$' }) ?? null
}

function insertRichBlock(view: EditorView, from: number, to: number, kind: BlockKind): boolean {
  const { state } = view
  const block = blockNode(state.schema, kind)
  if (!block) return false
  const tr = closeHistory(state.tr)
  tr.delete(from, to)
  const $caret = tr.doc.resolve(from)
  const parent = $caret.parent
  const blockStart = $caret.before($caret.depth)
  const emptyParagraph = parent.type.name === 'paragraph' && parent.content.size === 0
  let insertPos: number
  if (emptyParagraph) {
    const grand = $caret.node($caret.depth - 1)
    const index = $caret.index($caret.depth - 1)
    if (!grand.canReplaceWith(index, index + 1, block.type)) return false
    tr.replaceWith(blockStart, blockStart + parent.nodeSize, block)
    insertPos = blockStart
  } else {
    if ($caret.depth !== 1) return false
    const after = $caret.after(1)
    if (!tr.doc.canReplaceWith($caret.index(0), $caret.index(0) + 1, block.type)) return false
    tr.insert(after, block)
    insertPos = after
  }
  if (kind === 'math') {
    tr.setSelection(NodeSelection.create(tr.doc, insertPos))
  } else if (kind === 'table') {
    tr.setSelection(TextSelection.near(tr.doc.resolve(insertPos + 1), 1))
  } else {
    tr.setSelection(TextSelection.create(tr.doc, insertPos + 1))
  }
  view.dispatch(tr.scrollIntoView())
  return true
}

function insertRichAction(view: EditorView, from: number, to: number, action: SlashAction): boolean {
  if (action.type === 'block') return insertRichBlock(view, from, to, action.block)
  const { state } = view
  const tr = closeHistory(state.tr)
  if (action.text.includes('\n')) {
    tr.replaceWith(from, to, Fragment.from(literalNodes(state.schema, action.text)))
  } else {
    tr.insertText(action.text, from, to)
  }
  const caret = from + action.text.length
  tr.setSelection(TextSelection.near(tr.doc.resolve(caret), 1))
  view.dispatch(tr.scrollIntoView())
  return true
}

function richSlashMatch(view: EditorView, config: SlashConfig): {
  match: SlashMatch
  from: number
  to: number
  action: SlashAction
} | null {
  if (!view.editable || view.composing) return null
  const info = textBeforeCaret(view.state)
  if (!info) return null
  const match = findSlashMatch(info.text, config)
  if (!match) return null
  const action = resolveSlashAction(match, config)
  if (!action) return null
  const from = info.head - (info.text.length - match.start)
  if (from < info.blockStart ||
      view.state.doc.textBetween(from, info.head, '\n', '\ufffc') !== match.raw) return null
  return { match, from, to: info.head, action }
}

export interface SlashOptions {
  getConfig?: () => SlashConfig
  isComposing?: () => boolean
}

export const SlashInsertion = Extension.create<SlashOptions>({
  name: 'slashInsertion',
  priority: 1380,

  addOptions() {
    return { getConfig: () => ({}), isComposing: () => false }
  },

  addProseMirrorPlugins() {
    const getConfig = () => this.options.getConfig?.() ?? {}
    const isComposing = () => this.options.isComposing?.() ?? false
    return [new Plugin({
      key: slashPluginKey,
      props: {
        decorations(state) {
          const info = textBeforeCaret(state)
          if (!info || isComposing() || state.selection.$head.nodeAfter) return null
          const hint = slashHint(info.text, getConfig())
          if (!hint) return null
          return DecorationSet.create(state.doc, [Decoration.widget(info.head, view => {
            const span = view.dom.ownerDocument.createElement('span')
            span.className = 'taro-slash-hint'
            span.setAttribute('aria-hidden', 'true')
            span.dataset.hint = hint.suffix
            return span
          }, { side: 1, key: `taro-slash-hint-${hint.suffix}`, ignoreSelection: true })])
        },
        handleKeyDown(view, event) {
          if (event.key !== 'Enter' || event.keyCode === 229 || event.isComposing || view.composing ||
              isComposing() || event.shiftKey || event.altKey || event.ctrlKey || event.metaKey) return false
          const found = richSlashMatch(view, getConfig())
          if (!found) return false
          return insertRichAction(view, found.from, found.to, found.action)
        },
      },
    })]
  },
})

function sourceBlock(kind: BlockKind): { text: string; caretOffset: number } {
  if (kind === 'table') {
    return { text: '| Column 1 | Column 2 |\n| --- | --- |\n|  |  |', caretOffset: 4 }
  }
  if (kind === 'code') return { text: '```\n\n```', caretOffset: 4 }
  return { text: '$$\n\n$$', caretOffset: 3 }
}

function replaceSource(source: HTMLTextAreaElement, from: number, to: number, text: string, caretOffset: number): void {
  const selectionStart = source.selectionStart
  const selectionEnd = source.selectionEnd
  const selectionDirection = source.selectionDirection
  source.focus({ preventScroll: true })
  source.setSelectionRange(from, to)
  let inserted = false
  if (typeof document.execCommand === 'function') {
    try { inserted = document.execCommand('insertText', false, text) } catch { inserted = false }
  }
  if (!inserted) {
    source.setRangeText(text, from, to, 'end')
    source.dispatchEvent(new InputEvent('input', { bubbles: true, inputType: 'insertText', data: text }))
  }
  if (source.value.slice(from, from + text.length) === text) {
    source.setSelectionRange(from + caretOffset, from + caretOffset)
  } else {
    source.setSelectionRange(selectionStart, selectionEnd, selectionDirection)
  }
}

/** Applies a slash command on Enter in the source textarea. */
export function applySourceSlash(
  source: HTMLTextAreaElement,
  config: SlashConfig = {},
  now: Date = new Date(),
): boolean {
  if (source.selectionStart !== source.selectionEnd) return false
  const caret = source.selectionStart
  const lineStart = source.value.lastIndexOf('\n', caret - 1) + 1
  const lineBefore = source.value.slice(lineStart, caret)
  const match = findSlashMatch(lineBefore, config)
  if (!match) return false
  const action = resolveSlashAction(match, config, now)
  if (!action) return false
  const from = lineStart + match.start
  if (action.type === 'text') {
    replaceSource(source, from, caret, action.text, action.text.length)
    return true
  }
  const template = sourceBlock(action.block)
  let text = template.text
  let caretOffset = template.caretOffset
  const beforeOnLine = source.value.slice(lineStart, from)
  const lineEnd = source.value.indexOf('\n', caret)
  const afterOnLine = source.value.slice(caret, lineEnd < 0 ? source.value.length : lineEnd)
  if (beforeOnLine.trim()) {
    text = '\n' + text
    caretOffset += 1
  }
  if (afterOnLine.trim()) text += '\n'
  replaceSource(source, from, caret, text, caretOffset)
  return true
}
