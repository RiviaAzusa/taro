import { Extension, type Editor } from '@tiptap/core'
import { closeHistory } from '@tiptap/pm/history'
import { Fragment, type Node as ProseMirrorNode, type Schema } from '@tiptap/pm/model'
import { NodeSelection, Plugin, PluginKey, TextSelection, type EditorState } from '@tiptap/pm/state'
import type { EditorView } from '@tiptap/pm/view'
import {
  postToNative,
  type NativeEvent,
  type SlashConfig,
  type SlashExecutionRequest,
  type SlashMenuItem,
  type SlashMenuKey,
  type SlashSnippet,
} from './bridge/protocol.ts'

const slashPluginKey = new PluginKey<SlashPluginState>('taroSlashInsert')

const sourceBuiltInCommands = ['time', 'date', 'table', 'code', 'math', 'formula'] as const
type SourceBlockKind = 'table' | 'code' | 'math'
type SlashBlockKind = SourceBlockKind | 'mermaid' | 'hr'
type SlashWrapKind = 'blockquote' | 'taskList' | 'bulletList' | 'orderedList'

export interface SlashMatch {
  /** Offset of the leading slash inside the inspected line/block text. */
  start: number
  raw: string
  name: string
  format?: string
}

export type SlashAction =
  | { type: 'text'; text: string }
  | { type: 'block'; block: SourceBlockKind }

type RichSlashAction =
  | { type: 'reference' }
  | { type: 'text'; text: string }
  | { type: 'date'; format: string }
  | { type: 'time'; format: string }
  | { type: 'block'; block: SlashBlockKind }
  | { type: 'heading'; level: 1 | 2 | 3 | 4 | 5 | 6 }
  | { type: 'wrap'; node: SlashWrapKind }

interface CatalogEntry {
  id: string
  section: SlashMenuItem['section']
  command: string
  keywords: string[]
  action: Exclude<RichSlashAction, { type: 'text' } | { type: 'date' | 'time' }> | { type: 'date' } | { type: 'time' }
}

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

function sourceCommandNames(config: SlashConfig): string[] {
  const names: string[] = [...sourceBuiltInCommands]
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

function sourceSlashCandidates(text: string): number[] {
  const positions: number[] = []
  for (let index = text.length - 1; index >= 0; index -= 1) {
    if (text[index] !== '/') continue
    if (!slashBoundary(text, index)) continue
    positions.push(index)
  }
  return positions
}

const commandPattern = /^\/([\p{L}][\p{L}\p{N}_-]*)(?::([^\s\r\n][^\r\n]*))?$/u

/** Finds a complete source-mode slash command ending at the caret. */
export function findSlashMatch(text: string, config: SlashConfig = {}): SlashMatch | null {
  const names = sourceCommandNames(config)
  for (const start of sourceSlashCandidates(text)) {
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

const block = (block: SlashBlockKind): CatalogEntry['action'] => ({ type: 'block', block })
const wrap = (node: SlashWrapKind): CatalogEntry['action'] => ({ type: 'wrap', node })

const catalog: CatalogEntry[] = [
  { id: 'date', section: 'datetime', command: 'date', keywords: ['date', '日期', 'riqi'], action: { type: 'date' } },
  { id: 'time', section: 'datetime', command: 'time', keywords: ['time', '时间', 'shijian'], action: { type: 'time' } },
  { id: 'table', section: 'blocks', command: 'table', keywords: ['table', '表格', 'biaoge'], action: block('table') },
  { id: 'code', section: 'blocks', command: 'code', keywords: ['code', 'code block', '代码', '代码块', 'daima'], action: block('code') },
  { id: 'math', section: 'blocks', command: 'math', keywords: ['math', 'formula', '数学', '数学公式', '公式', 'gongshi'], action: block('math') },
  { id: 'mermaid', section: 'blocks', command: 'mermaid', keywords: ['mermaid', 'diagram', '图表', '流程图', 'tu'], action: block('mermaid') },
  { id: 'hr', section: 'blocks', command: 'hr', keywords: ['hr', 'divider', 'horizontal rule', '分割线', '分隔线', '水平线', 'fengexian'], action: block('hr') },
  { id: 'quote', section: 'blocks', command: 'quote', keywords: ['quote', 'blockquote', 'block quote', '引用', '引用块', 'yinyong'], action: wrap('blockquote') },
  { id: 'task', section: 'blocks', command: 'task', keywords: ['task', 'todo', 'checklist', 'task list', '任务', '任务列表', '待办', 'renwu'], action: wrap('taskList') },
  { id: 'bullet', section: 'blocks', command: 'bullet', keywords: ['bullet', 'ul', 'bullet list', 'bulleted list', '无序列表', '项目符号列表', 'wuxu'], action: wrap('bulletList') },
  { id: 'number', section: 'blocks', command: 'number', keywords: ['number', 'ol', 'ordered list', 'numbered list', '有序列表', '编号列表', 'youxu'], action: wrap('orderedList') },
  { id: 'file', section: 'blocks', command: 'file', keywords: ['file', 'link', 'ref', '引用', '文件'], action: { type: 'reference' } },
  ...([1, 2, 3, 4, 5, 6] as const).map(level => ({
    id: `h${level}`,
    section: 'headings' as const,
    command: `h${level}`,
    keywords: [`h${level}`, `heading ${level}`, `heading${level}`, `标题 ${level}`, `标题${level}`, `heading`, '标题',
      `${['一', '二', '三', '四', '五', '六'][level - 1]}级标题`],
    action: { type: 'heading' as const, level },
  })),
]

const reservedSnippetNames = new Set([...catalog.map(entry => entry.command), 'formula'])

interface ResolvedSlashItem {
  item: SlashMenuItem
  action: RichSlashAction
}

function effectiveDateFormat(kind: 'date' | 'time', inline: string | undefined, config: SlashConfig): string {
  if (inline?.trim()) return inline
  const configured = (kind === 'date' ? config.dateFormat : config.timeFormat)?.trim()
  return configured || defaultSlashConfig[`${kind}Format`]
}

function snippetItems(config: SlashConfig): ResolvedSlashItem[] {
  const seen = new Set<string>()
  const result: ResolvedSlashItem[] = []
  for (const snippet of snippets(config)) {
    const name = snippet.name.toLowerCase()
    if (seen.has(name) || reservedSnippetNames.has(name)) continue
    seen.add(name)
    result.push({
      item: {
        id: `snippet:${snippet.name}`,
        section: 'snippets',
        command: snippet.name,
        snippetName: snippet.name,
        preview: snippet.text.split(/\r\n|\r|\n/, 1)[0],
      },
      action: { type: 'text', text: snippet.text },
    })
  }
  return result
}

function matchingSlashItems(query: string, config: SlashConfig, now: Date): ResolvedSlashItem[] | null {
  const formatMatch = /^\/([^\s:/]+):(\S*)$/u.exec(query)
  if (formatMatch) {
    const kind = formatMatch[1]!.toLowerCase()
    if (kind !== 'date' && kind !== 'time') return []
    const entry = catalog.find(item => item.id === kind)!
    const format = effectiveDateFormat(kind, formatMatch[2]!, config)
    return [{
      item: { id: kind, section: 'datetime', command: kind, preview: formatSlashDate(now, format), format },
      action: { type: kind, format },
    }]
  }
  if (!/^\/[\p{L}\p{N}_-]*$/u.test(query)) return null
  const needle = query.slice(1).toLowerCase()
  const builtin = catalog.filter(entry => !needle || entry.keywords.some(keyword => keyword.toLowerCase().startsWith(needle)))
    .map(entry => {
      if (entry.action.type === 'date' || entry.action.type === 'time') {
        const format = effectiveDateFormat(entry.action.type, undefined, config)
        return {
          item: {
            id: entry.id, section: entry.section, command: entry.command,
            preview: formatSlashDate(now, format), format,
          },
          action: { type: entry.action.type, format },
        }
      }
      return {
        item: { id: entry.id, section: entry.section, command: entry.command, preview: `/${entry.command}` },
        action: entry.action,
      }
    })
  const custom = snippetItems(config).filter(({ item }) => {
    const name = item.snippetName!.toLowerCase()
    return !needle || name.startsWith(needle) || item.command.toLowerCase().startsWith(needle)
  })
  const rows = [...builtin, ...custom]
  return (['datetime', 'snippets', 'blocks', 'headings'] as const)
    .flatMap(section => rows.filter(({ item }) => item.section === section))
}

/** Returns the native-menu rows for a query, including the leading slash. */
export function slashMenuItems(query: string, config: SlashConfig = {}, now: Date = new Date()): SlashMenuItem[] {
  return matchingSlashItems(query, config, now)?.map(({ item }) => item) ?? []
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

interface SlashSession {
  from: number
  to: number
  query: string
  resolved: ResolvedSlashItem[]
}

function slashSession(state: EditorState): SlashSession | null {
  const info = textBeforeCaret(state)
  if (!info || info.head !== state.selection.to) return null
  const $head = state.selection.$head
  if ($head.parent.type.spec.code || $head.parent.type.name === 'codeBlock') return null

  for (let start = 0; start < info.text.length; start += 1) {
    if (info.text[start] !== '/') continue
    const query = info.text.slice(start)
    const resolved = matchingSlashItems(query, {}, new Date())
    if (resolved === null) continue
    const from = info.head - (info.text.length - start)
    if (from < info.blockStart || state.doc.textBetween(from, info.head, '\n', '\ufffc') !== query) continue
    const slashNode = state.doc.resolve(from).nodeAfter
    if (slashNode?.marks.some(mark => mark.type.name === 'code')) return null
    return { from, to: info.head, query, resolved }
  }
  return null
}

function configuredSlashSession(session: SlashSession, config: SlashConfig): SlashSession | null {
  const resolved = matchingSlashItems(session.query, config, new Date())
  return resolved?.length ? { ...session, resolved } : null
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

function blockNode(schema: Schema, kind: SlashBlockKind): ProseMirrorNode | null {
  if (kind === 'table') return tableNode(schema)
  if (kind === 'code') return schema.nodes.codeBlock?.create(null, []) ?? null
  if (kind === 'math') return schema.nodes.mathBlock?.create({ raw: '$$\n\n$$' }) ?? null
  if (kind === 'mermaid') return schema.nodes.mermaidOrMathFence?.create({ raw: '```mermaid\n\n```' }) ?? null
  return schema.nodes.horizontalRule?.create() ?? null
}

function insertRichBlock(view: EditorView, from: number, to: number, kind: SlashBlockKind): boolean {
  const { state } = view
  const block = blockNode(state.schema, kind)
  if (!block) return false
  const tr = closeHistory(state.tr)
  tr.delete(from, to)
  const $caret = tr.doc.resolve(from)
  const parent = $caret.parent
  const depth = $caret.depth
  if (!depth) return false
  const blockStart = $caret.before(depth)
  const emptyParagraph = parent.type.name === 'paragraph' && parent.content.size === 0
  const grand = $caret.node(depth - 1)
  const index = $caret.index(depth - 1)
  let insertPos: number
  if (emptyParagraph) {
    if (!grand.canReplaceWith(index, index + 1, block.type)) return false
    tr.replaceWith(blockStart, blockStart + parent.nodeSize, block)
    insertPos = blockStart
  } else {
    if (!grand.canReplaceWith(index + 1, index + 1, block.type)) return false
    insertPos = $caret.after(depth)
    tr.insert(insertPos, block)
  }
  if (kind === 'math' || kind === 'mermaid' || kind === 'hr') {
    tr.setSelection(NodeSelection.create(tr.doc, insertPos))
  } else if (kind === 'table') {
    tr.setSelection(TextSelection.near(tr.doc.resolve(insertPos + 1), 1))
  } else {
    tr.setSelection(TextSelection.create(tr.doc, insertPos + 1))
  }
  view.dispatch(tr.scrollIntoView())
  view.focus()
  return true
}

function insertRichText(view: EditorView, from: number, to: number, text: string): boolean {
  const { state } = view
  const tr = closeHistory(state.tr)
  if (text.includes('\n')) {
    tr.replaceWith(from, to, Fragment.from(literalNodes(state.schema, text)))
  } else {
    tr.insertText(text, from, to)
  }
  const caret = from + text.length
  tr.setSelection(TextSelection.near(tr.doc.resolve(caret), 1))
  view.dispatch(tr.scrollIntoView())
  view.focus()
  return true
}

function transformRichBlock(editor: Editor, from: number, to: number, action: Extract<RichSlashAction, { type: 'heading' | 'wrap' }>): boolean {
  let chain = editor.chain().focus().command(({ tr }) => {
    closeHistory(tr)
    tr.delete(from, to)
    return true
  })
  if (action.type === 'heading') chain = chain.setHeading({ level: action.level })
  else if (action.node === 'blockquote') chain = chain.wrapIn('blockquote')
  else chain = chain.wrapInList(action.node)
  return chain.scrollIntoView().run()
}

export interface SlashOptions {
  getConfig?: () => SlashConfig
  isComposing?: () => boolean
  getContext?: () => { docVersion: number; contentRevision: number; mode: 'wysiwyg' | 'readonly' | 'source' }
  onEvent?: (event: NativeEvent) => boolean | void
}

interface DismissedSlash {
  from: number
  rearmOnMovement: boolean
}

interface SlashPluginState {
  session: SlashSession | null
  dismissed: DismissedSlash | null
}

interface SlashPublication {
  signature: string
  active: boolean
  docVersion: number
  contentRevision: number
  from?: number
  to?: number
  query?: string
}

const publications = new WeakMap<EditorView, SlashPublication>()
const dismissMeta = 'taroSlashDismiss'

/** Publishes the current filtered menu after the controller's content revision is up to date. */
export function publishSlashMenu(view: EditorView): void {
  const state = slashPluginKey.getState(view.state)
  const options = slashOptions.get(view)
  if (!state || !options) return
  const context = options.getContext!()
  const previous = publications.get(view)
  const session = context.mode === 'wysiwyg' && view.editable && !options.isComposing!() && !view.composing
    ? state.session : null
  if (!session) {
    if (!previous?.active) return
    const payload = {
      docVersion: context.docVersion,
      contentRevision: context.contentRevision,
      active: false as const,
      from: previous.from,
      to: previous.to,
      query: previous.query,
    }
    const delivered = options.onEvent!({ type: 'slashMenuUpdated', payload }) !== false
    publications.set(view, {
      signature: JSON.stringify(payload), active: false,
      docVersion: context.docVersion, contentRevision: context.contentRevision,
      from: previous.from, to: previous.to, query: previous.query,
    })
    if (!delivered) publications.delete(view)
    return
  }

  const coords = view.coordsAtPos(session.to)
  const payload = {
    docVersion: context.docVersion,
    contentRevision: context.contentRevision,
    active: true as const,
    from: session.from,
    to: session.to,
    query: session.query,
    rect: { x: coords.left, y: coords.top, width: coords.right - coords.left, height: coords.bottom - coords.top },
    items: session.resolved.map(({ item }) => item),
  }
  const signature = JSON.stringify(payload)
  if (previous?.active && previous.signature === signature) return
  const delivered = options.onEvent!({ type: 'slashMenuUpdated', payload }) !== false
  publications.set(view, {
    signature, active: delivered,
    docVersion: context.docVersion, contentRevision: context.contentRevision,
    from: session.from, to: session.to, query: session.query,
  })
}

/** Closes the menu; mode changes may keep it suppressed across caret restoration. */
export function dismissSlashMenu(view: EditorView, rearmOnMovement = true): void {
  view.dispatch(view.state.tr.setMeta(dismissMeta, { rearmOnMovement }))
}

export function executeSlashItem(editor: Editor, request: SlashExecutionRequest): boolean {
  const { view } = editor
  const options = slashOptions.get(view)
  const state = slashPluginKey.getState(view.state)
  const context = options?.getContext?.()
  if (!options || !state?.session || !context || context.mode !== 'wysiwyg' || !view.editable ||
      view.composing || options.isComposing?.() || request.docVersion !== context.docVersion ||
      request.contentRevision !== context.contentRevision) return false
  const { session } = state
  if (request.from !== session.from || request.to !== session.to) return false
  const found = session.resolved.find(({ item }) => item.id === request.itemId && item.format === request.format)
  if (!found) return false
  const { action } = found
  if (action.type === 'reference') return false
  if (action.type === 'date' || action.type === 'time') {
    return insertRichText(view, session.from, session.to, formatSlashDate(new Date(), action.format))
  }
  if (action.type === 'text') return insertRichText(view, session.from, session.to, action.text)
  if (action.type === 'block') return insertRichBlock(view, session.from, session.to, action.block)
  return transformRichBlock(editor, session.from, session.to, action)
}

const slashOptions = new WeakMap<EditorView, Required<SlashOptions>>()

export const SlashInsertion = Extension.create<SlashOptions>({
  name: 'slashInsertion',
  priority: 1500,

  addOptions() {
    return {
      getConfig: () => ({}),
      isComposing: () => false,
      getContext: () => ({ docVersion: 0, contentRevision: 0, mode: 'wysiwyg' }),
      onEvent: postToNative,
    }
  },

  addProseMirrorPlugins() {
    const options: Required<SlashOptions> = {
      getConfig: this.options.getConfig ?? (() => ({})),
      isComposing: this.options.isComposing ?? (() => false),
      getContext: this.options.getContext ?? (() => ({ docVersion: 0, contentRevision: 0, mode: 'wysiwyg' })),
      onEvent: this.options.onEvent ?? postToNative,
    }
    const getConfig = () => options.getConfig()
    const isComposing = () => options.isComposing()
    const getContext = () => options.getContext()
    const candidateFor = (state: EditorState) => {
      if (getContext().mode !== 'wysiwyg' || isComposing() || state.selection.$head.parent.type.spec.code) return null
      return slashSession(state)
    }
    const sessionFor = (state: EditorState) => {
      const candidate = candidateFor(state)
      return candidate ? configuredSlashSession(candidate, getConfig()) : null
    }
    return [new Plugin<SlashPluginState>({
      key: slashPluginKey,
      state: {
        init(_, state) {
          return { session: sessionFor(state), dismissed: null }
        },
        apply(tr, previous, oldState, state) {
          let dismissed = previous.dismissed
          const candidate = candidateFor(state)
          const found = sessionFor(state)
          const dismissal = tr.getMeta(dismissMeta) as { rearmOnMovement: boolean } | undefined
          if (dismissal) {
            dismissed = previous.session
              ? { from: previous.session.from, rearmOnMovement: dismissal.rearmOnMovement }
              : dismissed
          } else if (dismissed && getContext().mode === 'wysiwyg' &&
              (!candidate || candidate.from !== dismissed.from ||
               (dismissed.rearmOnMovement && !tr.docChanged && oldState.selection.head !== state.selection.head))) {
            dismissed = null
          }
          return {
            session: dismissed && found?.from === dismissed.from ? null : found,
            dismissed,
          }
        },
      },
      view(view) {
        slashOptions.set(view, options)
        return {
          destroy() {
            slashOptions.delete(view)
            publications.delete(view)
          },
        }
      },
      props: {
        handleDOMEvents: {
          compositionstart(view) {
            dismissSlashMenu(view)
            return false
          },
          scroll(view) {
            dismissSlashMenu(view)
            return false
          },
        },
        handleKeyDown(view, event) {
          const state = slashPluginKey.getState(view.state)
          const publication = publications.get(view)
          const context = getContext()
          if (!state?.session || !publication?.active ||
              publication.docVersion !== context.docVersion || publication.contentRevision !== context.contentRevision ||
              publication.from !== state.session.from || publication.to !== state.session.to ||
              publication.query !== state.session.query ||
              event.keyCode === 229 || event.isComposing || view.composing || isComposing() ||
              event.shiftKey || event.altKey || event.ctrlKey || event.metaKey) return false
          const keys: Record<string, SlashMenuKey | undefined> = {
            ArrowUp: 'up', ArrowDown: 'down', ArrowLeft: 'left', ArrowRight: 'right',
            Enter: 'enter', Tab: 'tab', Escape: 'escape',
          }
          const key = keys[event.key]
          if (!key) return false
          if (key === 'escape') {
            dismissSlashMenu(view)
            return true
          }
          return options.onEvent({
            type: 'slashMenuKey',
            payload: {
              docVersion: context.docVersion,
              contentRevision: context.contentRevision,
              from: state.session.from,
              to: state.session.to,
              key,
            },
          }) === true
        },
      },
    })]
  },
})

function sourceBlock(kind: SourceBlockKind): { text: string; caretOffset: number } {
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
