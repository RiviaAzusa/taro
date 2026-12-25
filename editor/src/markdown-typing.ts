import { Extension, type Editor, type MarkdownToken } from '@tiptap/core'
import { closeHistory } from '@tiptap/pm/history'
import { Fragment, type Mark, type Node, type ResolvedPos } from '@tiptap/pm/model'
import { EditorState, Plugin, PluginKey, Selection, TextSelection, type Transaction } from '@tiptap/pm/state'
import { canJoin, canSplit, findWrapping } from '@tiptap/pm/transform'
import { isInTable } from '@tiptap/pm/tables'
import type { EditorView } from '@tiptap/pm/view'
import { explicitEscape, hasCodePadding } from './inline-code.ts'

type LexInline = (text: string) => MarkdownToken[]
type Range = { from: number; to: number }

interface InputRule {
  transform: Transaction
  firstStep: number
  selection: ReturnType<Selection['toJSON']>
  closer?: string
}

const typingKey = new PluginKey<InputRule | null>('markdownTyping')

function plain(node: Node): boolean {
  return node.isText && !node.marks.some(mark => mark.type.spec.code)
}

function escapedText(node: Node): string {
  const raw = node.marks.find(mark => mark.type.name === 'markdownEscape')?.attrs.raw
  return typeof raw === 'string' && explicitEscape.test(raw) && node.text?.split('').every(char => char === raw[1])
    ? raw : ''
}

function inlineSource($from: ResolvedPos, $to: ResolvedPos) {
  const parent = $from.parent
  let start = 0
  let end = parent.content.size
  parent.forEach((node, offset) => {
    if (plain(node)) return
    if (offset + node.nodeSize <= $from.parentOffset) start = offset + node.nodeSize
    else if (offset >= $to.parentOffset) end = Math.min(end, offset)
    else end = start
  })
  if (end <= start) return null

  let text = ''
  const startPos = $from.start()
  const positions = [startPos + start]
  const preserved = new Set<number>()
  parent.nodesBetween(start, end, (node, offset) => {
    const escape = escapedText(node)
    for (let i = 0; i < node.nodeSize; i += 1) {
      if (escape) {
        preserved.add(text.length)
        text += escape[0]
        positions.push(startPos + offset + i)
      }
      text += node.text![i]
      positions.push(startPos + offset + i + 1)
    }
  })
  return { text, positions, preserved }
}

function convertInline(tr: Transaction, range: Range, lex: LexInline): string | undefined {
  const $from = tr.doc.resolve(range.from)
  const $to = tr.doc.resolve(range.to)
  if (!$from.sameParent($to) || $from.parent.type.spec.code) return
  if ($to.pos === $to.end() &&
      !/[!-/:-@\[-`{-~]/.test($to.parent.textBetween($from.parentOffset, $to.parentOffset))) return
  if (!/[*_~`\\]/.test($from.parent.textContent)) return

  const source = inlineSource($from, $to)
  if (!source) return
  const { text, positions, preserved } = source
  const { schema } = tr.doc.type
  const deletions: Range[] = []
  const marks: (Range & { mark: Mark })[] = []
  let closer: string | undefined
  const exit = new Set<Mark>()
  const touches = (from: number, to: number) =>
    positions[from]! < range.to && positions[to]! > range.from
  const remove = (from: number, to: number) => deletions.push({ from: positions[from]!, to: positions[to]! })

  function scan(tokens: MarkdownToken[], offset: number, nested = false) {
    for (const token of tokens) {
      const start = offset
      const raw = token.raw ?? ''
      offset += raw.length
      if (text.slice(start, offset) !== raw) return

      if (token.type === 'escape') {
        if (!preserved.has(start) && touches(start, offset) && explicitEscape.test(raw)) {
          remove(start, start + 1)
          marks.push({
            from: positions[start + 1]!, to: positions[offset]!,
            mark: schema.marks.markdownEscape!.create({ raw }),
          })
        }
        continue
      }

      // Short backtick runs after an unclosed opener may become code content.
      if (token.type === 'text' && raw.includes('`')) return

      const character = raw[0]
      const name = token.type === 'codespan' ? 'code' : token.type === 'em' ? 'italic'
        : token.type === 'strong' ? 'bold' : token.type === 'del' ? 'strike' : null
      if (!name || !character) continue
      const width = name === 'code' ? /^\x60+/.exec(raw)![0].length : name === 'italic' ? 1 : 2
      const bodyStart = start + width
      const bodyEnd = offset - width
      const body = text.slice(bodyStart, bodyEnd)

      // Marked may use part of a longer run. Typing waits for the complete
      // pair while still accepting nested runs inside a complete outer pair.
      let before = start - 1
      while (text[before - 1] === '\\') before -= 1
      const sameBefore = text[start - 1] === character && (start - 1 - before) % 2 === 0
      const partial = !nested && (sameBefore || text[offset] === character)
      const valid = bodyEnd > bodyStart && !partial &&
        (name === 'code' || (name !== 'strike' || raw.startsWith('~~')) && !/^\s|\s$/u.test(body))
      const touched = nested || touches(start, bodyStart) || touches(bodyEnd, offset) ||
        (positions[bodyStart]! <= range.from && range.to <= positions[bodyEnd]!)
      if (!valid || !touched) {
        if (name !== 'code' && token.tokens) scan(token.tokens, bodyStart)
        continue
      }

      // Provenance denotes a literal character outside code. Do not move an
      // existing escape into a code span, where its backslash would be lost.
      if (name === 'code' && [...preserved].some(pos => pos >= bodyStart && pos < bodyEnd)) continue

      const pad = name === 'code' && hasCodePadding(body) ? 1 : 0
      const mark = schema.marks[name]!.create(character === '_' ? { delimiter: '_' } : null)
      remove(start, bodyStart + pad)
      remove(bodyEnd - pad, offset)
      marks.push({ from: positions[bodyStart + pad]!, to: positions[bodyEnd - pad]!, mark })
      if (tr.selection.head > positions[bodyEnd]!) exit.add(mark)
      if (!nested && tr.selection.head === positions[offset]) closer = character
      if (name !== 'code' && token.tokens) scan(token.tokens, bodyStart, true)
    }
  }

  scan(lex(text), 0)
  const mapFrom = tr.steps.length
  for (const { from, to } of deletions.sort((left, right) => right.from - left.from)) tr.delete(from, to)
  const mapping = tr.mapping.slice(mapFrom)
  for (const { from, to, mark } of marks) tr.addMark(mapping.map(from, 1), mapping.map(to, -1), mark)
  for (const mark of exit) tr.removeStoredMark(mark.type)
  return closer
}

const headingMarker = /^ {0,3}(#{1,6}) /
const taskMarker = /^\[([ xX])\] /
const listMarker = /^ {0,3}(?:([-+*])|(\d{1,9})([.)])) /
const lineBreaks = new Set(['hardBreak', 'softBreak'])

function convertTaskItem(tr: Transaction, $caret: ResolvedPos, length: number, checked: boolean): boolean {
  const taskList = tr.doc.type.schema.nodes.taskList!
  const taskItem = tr.doc.type.schema.nodes.taskItem!
  const depth = $caret.depth - 2
  if (depth < 1 || $caret.index(depth + 1) !== 0) return false
  const list = $caret.node(depth)
  if (list.type.name !== 'bulletList') return false

  const index = $caret.index(depth)
  const marker = list.attrs.marker
  const item = list.child(index)
  const paragraph = $caret.parent.cut(length)
  const content = item.content.replaceChild(0, paragraph)
  if (!taskItem.validContent(content)) return false

  const children = (node: Node) => Array.from({ length: node.childCount }, (_, i) => node.child(i))
  const items = children(list)
  const parent = $caret.node(depth - 1)
  const listIndex = $caret.index(depth - 1)
  let before = $caret.before(depth)
  let after = $caret.after(depth)
  let first = listIndex
  let last = listIndex + 1
  const replacement: Node[] = []
  const tasks: Node[] = []
  const previous = parent.maybeChild(listIndex - 1)
  const next = parent.maybeChild(listIndex + 1)

  if (index) replacement.push(list.copy(Fragment.from(items.slice(0, index))))
  else if (previous?.type === taskList && previous.attrs.marker === marker) {
    tasks.push(...children(previous))
    before -= previous.nodeSize
    first -= 1
  }

  const offset = replacement.reduce((size, node) => size + node.nodeSize, 0) +
    tasks.reduce((size, node) => size + node.nodeSize, 0)
  tasks.push(taskItem.create({ checked }, content))

  if (index === items.length - 1 && next?.type === taskList && next.attrs.marker === marker) {
    tasks.push(...children(next))
    after += next.nodeSize
    last += 1
  }

  replacement.push(taskList.create({ marker }, tasks))
  if (index + 1 < items.length) replacement.push(list.copy(Fragment.from(items.slice(index + 1))))
  const fragment = Fragment.from(replacement)
  if (!parent.canReplace(first, last, fragment)) return false
  tr.replaceWith(before, after, fragment)
  tr.setSelection(TextSelection.create(tr.doc, before + offset + 3 + Math.max(0, $caret.parentOffset - length)))
  return true
}

// Replace a break by a paragraph boundary, preserving positions in the text on either side.
function splitAtBreak(tr: Transaction, pos: number): boolean {
  if (!canSplit(tr.doc, pos)) return false
  tr.delete(pos, pos + 1).split(pos)
  return true
}

function convertBlock(tr: Transaction, range: Range, enter: boolean): number {
  const { selection } = tr
  if (!(selection instanceof TextSelection) || !selection.empty || selection.head !== range.to) return 0
  const { $head } = selection
  const block = $head.parent
  const start = $head.start()
  if (range.from < start) return 0

  if (block.type.name === 'heading' && !enter) {
    const marker = /^(#{1,6}) /.exec(block.textBetween(0, Math.min(7, block.content.size), '', '\ufffc'))
    if (!marker || range.from >= start + marker[0].length ||
        block.rangeHasMark(0, marker[0].length, tr.doc.type.schema.marks.markdownEscape!) ||
        block.rangeHasMark(0, marker[0].length, tr.doc.type.schema.marks.code!)) return 0
    tr.delete(start, start + marker[0].length)
    tr.setNodeMarkup(start - 1, block.type, { ...block.attrs, level: marker[1]!.length })
    return marker[0].length
  }

  if (block.type.name !== 'paragraph') return 0
  const { node, index, offset } = block.childBefore($head.parentOffset)
  if (!node?.isText || node.marks.length) return 0
  if (!index) {
    if (!enter && headingMarker.test(node.text!)) {
      if (block.children.some(child => lineBreaks.has(child.type.name))) return 0
    } else {
      if (block.childCount !== 1) return 0
      const listPrefix = listMarker.exec(node.text!)
      const leadingTask = !enter && (
        ($head.node(-1).type.name === 'listItem' && taskMarker.test(node.text!)) ||
        (Boolean(listPrefix && !listPrefix[2]) && taskMarker.test(node.text!.slice(listPrefix![0].length)))
      )
      if ($head.parentOffset !== block.content.size && !leadingTask) return 0
    }
    return convertParagraph(tr, range, enter)
  }

  const next = block.maybeChild(index + 1)
  if (!lineBreaks.has(block.child(index - 1).type.name) || (next && !lineBreaks.has(next.type.name)) ||
      range.from < start + offset || (enter && $head.parentOffset !== offset + node.nodeSize)) return 0
  if (!enter && !node.text!.includes(' ') && node.text !== '—-') return 0

  // Commit the splits only when the existing block rule accepts this visual line.
  const draft = EditorState.create({ doc: tr.doc, selection }).tr
  if (next && !splitAtBreak(draft, start + offset + node.nodeSize)) return 0
  if (!splitAtBreak(draft, start + offset - 1)) return 0
  draft.setSelection(TextSelection.create(draft.doc, selection.head + 1))
  const length = convertParagraph(draft, { from: range.from + 1, to: range.to + 1 }, enter)
  if (length) {
    for (const step of draft.steps) tr.step(step)
    tr.setSelection(draft.selection.getBookmark().resolve(tr.doc))
  }
  return length
}

function convertParagraph(tr: Transaction, range: Range, enter: boolean): number {
  const { $head } = tr.selection
  const block = $head.parent
  const caret = $head.pos
  const text = block.textContent
  const start = $head.start()
  const end = $head.end()
  const touched = (length: number) => enter || start + length > range.from
  const { nodes } = tr.doc.type.schema
  const parent = $head.node(-1)
  const index = $head.index(-1)

  const fence = /^( {0,3})(`{3,}|~{3,})([A-Za-z0-9][A-Za-z0-9_+.#-]*)?( |$)/.exec(text)
  const rule = /^ {0,3}(?:(?:-[ ]*){3,}|(?:\*[ ]*){3,}|(?:_[ ]*){3,})$/.test(text)
  const smartRule = text === '—-' && range.from === caret - 1
  if ((rule && (enter || text.endsWith(' '))) || smartRule) {
    const type = nodes.horizontalRule!
    if (!touched(text.length) || !parent.canReplaceWith(index, index + 1, type)) return 0
    const blocks = [type.create()]
    if (index + 1 === parent.childCount && parent.canReplace(index, index + 1,
      Fragment.from([...blocks, nodes.paragraph!.create()]))) blocks.push(nodes.paragraph!.create())
    tr.replaceWith(start - 1, end + 1, blocks)
    tr.setSelection(Selection.near(tr.doc.resolve(start), 1))
    return text.length
  }
  if (fence && (fence[4] || enter) && touched(fence[0].length) &&
      parent.canReplaceWith(index, index + 1, nodes.codeBlock!)) {
    const [, indent = '', marker = '', info = ''] = fence
    const body = text.slice(fence[0].length)
    tr.replaceWith(start - 1, end + 1, nodes.codeBlock!.create({
      language: info || null, fence: { indent, marker, info, closing: indent + marker },
    }, body ? tr.doc.type.schema.text(body) : null))
    tr.setSelection(TextSelection.create(tr.doc, start + Math.max(0, $head.parentOffset - fence[0].length)))
    return fence[0].length
  }
  if (enter) return 0

  const heading = headingMarker.exec(text)
  if (heading && touched(heading[0].length) && parent.canReplaceWith(index, index + 1, nodes.heading!)) {
    tr.delete(start, start + heading[0].length).setNodeMarkup(start - 1, nodes.heading, { level: heading[1]!.length })
    return heading[0].length
  }

  const quote = /^ {0,3}> /.exec(text)
  const list = listMarker.exec(text)
  const task = !list?.[2] && taskMarker.exec(text.slice(list?.[0].length ?? 0))
  if (task && !list && parent.type.name === 'listItem') {
    return touched(task[0].length) &&
      convertTaskItem(tr, $head, task[0].length, task[1] !== ' ') ? task[0].length : 0
  }
  if (task && !list && $head.depth !== 1) return 0

  const length = quote?.[0].length ?? (list?.[0].length ?? 0) + (task ? task[0].length : 0)
  if (!length || !touched(length)) return 0
  const type = (quote ? nodes.blockquote : task ? nodes.taskList : list?.[2] ? nodes.orderedList : nodes.bulletList)!
  const attrs = list?.[2] ? { start: Number(list[2]), delimiter: list[3] === ')' ? ')' : null }
    : { marker: list?.[1] && list[1] !== '-' ? list[1] : null }
  const wrapping = findWrapping($head.blockRange()!, type, attrs)
  if (!wrapping) return 0

  tr.delete(start, start + length)
  const $pos = tr.doc.resolve(start)
  if (task) wrapping.find(wrapper => wrapper.type === nodes.taskItem)!.attrs = { checked: task[1] !== ' ' }
  tr.wrap($pos.blockRange()!, wrapping)
  if (!quote) {
    const before = tr.selection.$head.before($head.depth)
    if (joinsLists(tr, before)) tr.join(before)
    const after = tr.selection.$head.after($head.depth)
    if (joinsLists(tr, after)) tr.join(after)
  }
  return length
}

function joinsLists(tr: Transaction, position: number): boolean {
  const { nodeBefore: left, nodeAfter: right } = tr.doc.resolve(position)
  return Boolean(left && right && left.type === right.type && left.attrs.marker === right.attrs.marker &&
    (left.type.name !== 'orderedList' || left.attrs.delimiter === right.attrs.delimiter &&
      left.attrs.start + left.childCount === right.attrs.start) && canJoin(tr.doc, position))
}

function recordRule(tr: Transaction, firstStep: number, selection: Selection, closer?: string) {
  if (tr.steps.length > firstStep) {
    const rule: InputRule = { transform: tr, firstStep, selection: selection.toJSON(), closer }
    tr.setMeta(typingKey, rule)
  }
}

export function applyMarkdownTyping(tr: Transaction, range: Range, lex: LexInline, enter = false) {
  const initial = tr.selection
  const firstStep = tr.steps.length
  while (convertBlock(tr, range, enter)) {
    const to = tr.selection.head
    const length = Math.min(range.to - range.from, tr.selection.$head.parentOffset)
    range = { from: to - length, to }
    if (!length || enter) break
  }
  const closer = !enter && range.to > range.from ? convertInline(tr, range, lex) : undefined
  recordRule(tr, firstStep, initial, closer)
}

export function typingLexer(editor: Editor): LexInline {
  return text => {
    const { Lexer, Tokenizer } = editor.markdown!.instance
    const tokenizer = new Tokenizer({ gfm: true })
    // These constructs stay editable text while typing. Their delimiters
    // must not hide ordinary escapes or emphasis elsewhere in the input.
    tokenizer.link = tokenizer.reflink = tokenizer.tag = tokenizer.autolink = tokenizer.url = () => undefined
    return Lexer.lexInline(text, { gfm: true, tokenizer })
  }
}

function bodyParagraph(pos: ResolvedPos): boolean {
  return pos.depth === 1 && pos.parent.type.name === 'paragraph'
}

function splitLine(view: EditorView): boolean {
  const { state } = view
  const { $from, $to } = state.selection
  if (!bodyParagraph($from) || !bodyParagraph($to)) return false
  const tr = state.tr.deleteSelection()
  const pos = tr.selection.from
  if (!canSplit(tr.doc, pos)) return false
  tr.split(pos)
  view.dispatch(tr.scrollIntoView())
  return true
}

function deleteLineBreak(view: EditorView, back: boolean): boolean {
  const { state } = view
  const { $from, empty } = state.selection
  if (!empty || !bodyParagraph($from)) return false
  const adjacent = back ? $from.nodeBefore : $from.nodeAfter
  if (!adjacent || !lineBreaks.has(adjacent.type.name)) return false
  const pos = back ? $from.pos - 1 : $from.pos
  view.dispatch(state.tr.delete(pos, pos + 1).scrollIntoView())
  return true
}

function exitMarks(view: EditorView, space: boolean): boolean {
  const { state } = view
  const { selection, storedMarks } = state
  if (!(selection instanceof TextSelection) || !selection.empty) return false
  const { $head } = selection
  const before = $head.nodeBefore
  const after = $head.nodeAfter
  if (!before?.isText || space && after) return false
  const active = storedMarks ?? $head.marks()
  const ending = active.filter(mark => mark.isInSet(before.marks) &&
    !mark.isInSet(after?.marks ?? []) && mark.type.spec.inclusive !== false)
  if (!ending.length) return false

  const tr = state.tr.setStoredMarks(active.filter(mark => !ending.includes(mark)))
  if (space) tr.insertText(' ')
  view.dispatch(tr)
  if (!space && !after && view.hasFocus() && !tr.storedMarks?.length) {
    const { node, offset } = view.domAtPos($head.pos)
    view.dom.ownerDocument.getSelection()?.collapse(node, offset)
  }
  return space || !after
}

function restoreInput(tr: Transaction, rule: InputRule) {
  const { transform } = rule
  for (let i = transform.steps.length - 1; i >= rule.firstStep; i -= 1) {
    tr.step(transform.steps[i]!.invert(transform.docs[i]!))
  }
  return tr.setSelection(Selection.fromJSON(tr.doc, rule.selection))
}

interface Composition {
  doc: Node
  selection: TextSelection
  id?: number
  ended: boolean
}

export const MarkdownTyping = Extension.create({
  name: 'markdownTyping',
  priority: 1050,

  addProseMirrorPlugins() {
    const editor = this.editor
    const lex = typingLexer(editor)
    let composition: Composition | null = null

    function handleTextInput(view: EditorView, from: number, to: number, text: string) {
      if (!view.editable || view.composing || composition || !text || /[\r\n]/.test(text)) return false
      const { state } = view
      const $from = state.doc.resolve(from)
      if (!$from.parent.isTextblock || $from.parent.type.spec.code) return false
      if (text === ' ' && from === to && state.selection.head === from && exitMarks(view, true)) return true
      if ((state.storedMarks ?? $from.marks()).some(mark => mark.type.spec.code)) return false

      const previous = typingKey.getState(state)
      if (text === previous?.closer && from === to && from === state.selection.head) {
        const tr = restoreInput(state.tr, previous)
        const start = tr.selection.from
        tr.insertText(text)
        applyMarkdownTyping(tr, { from: start, to: start + text.length }, lex)
        view.dispatch(tr.scrollIntoView())
        return true
      }

      const input = state.tr.insertText(text, from, to)
      input.setSelection(TextSelection.create(input.doc, from + text.length))
      const draft = EditorState.create({ doc: input.doc, selection: input.selection })
      const tr = draft.tr
      applyMarkdownTyping(tr, { from, to: from + text.length }, lex)
      if (!tr.docChanged) return false
      view.dispatch(input)
      if (view.state.doc.eq(tr.before)) {
        view.dispatch(closeHistory(tr).scrollIntoView())
      } else if (view.state.selection.eq(draft.selection) &&
          view.state.doc.textBetween(from, from + text.length) === text) {
        // Autolink can add marks to the inserted text before we apply
        // the conversion. Replan against the committed document.
        const updated = view.state.tr
        applyMarkdownTyping(updated, { from, to: from + text.length }, lex)
        if (updated.docChanged) view.dispatch(closeHistory(updated).scrollIntoView())
      }
      return true
    }

    return [new Plugin({
      key: typingKey,
      state: {
        init: () => null,
        apply(tr, previous) {
          if (composition) {
            const id = tr.getMeta('composition')
            if (id != null) {
              if (composition.id == null) closeHistory(tr)
              composition.id = id
            } else if (tr.docChanged || tr.selectionSet) {
              composition = null
            }
          }
          return tr.getMeta(typingKey) ?? (tr.docChanged || tr.selectionSet ? null : previous)
        },
      },
      props: {
        handleTextInput,
        handleKeyDown(view, event) {
          if (!view.editable || view.composing || event.isComposing || event.shiftKey ||
              event.altKey || event.ctrlKey || event.metaKey) return false
          const { state } = view
          if (event.key === 'ArrowRight') return exitMarks(view, false)
          const previous = typingKey.getState(state)
          if (event.key === 'Backspace' && previous) {
            view.dispatch(restoreInput(closeHistory(state.tr), previous).scrollIntoView())
            return true
          }
          if (!(state.selection instanceof TextSelection)) return false
          if (event.key === 'Backspace' || event.key === 'Delete') {
            return deleteLineBreak(view, event.key === 'Backspace')
          }
          if (event.key !== 'Enter') return false
          if (!state.selection.empty) return splitLine(view)
          const { $head } = state.selection
          const tr = state.tr
          if ($head.parent.type.name === 'paragraph' && !$head.nodeAfter && $head.nodeBefore?.text?.endsWith('\\') &&
              !$head.nodeBefore.marks.some(mark => mark.type.spec.code || mark.type.name === 'markdownEscape') &&
              !isInTable(state)) {
            tr.replaceWith($head.pos - 1, $head.pos, state.schema.nodes.hardBreak!.create({ raw: '\\\n' }))
            recordRule(tr, 0, state.selection)
          } else {
            applyMarkdownTyping(tr, { from: $head.pos, to: $head.pos }, lex, true)
          }
          if (!tr.docChanged) return splitLine(view)
          view.dispatch(closeHistory(tr).scrollIntoView())
          return true
        },
        handleDOMEvents: {
          beforeinput(view, event) {
            // WebKit rewrites a trailing space to NBSP before ProseMirror reads the DOM.
            if (!event.cancelable || event.isComposing || event.inputType !== 'insertText' ||
                event.data !== ' ') return false
            const { selection } = view.state
            if (!(selection instanceof TextSelection) || !selection.empty || selection.$head.nodeAfter ||
                !handleTextInput(view, selection.head, selection.head, event.data)) return false
            event.preventDefault()
            return true
          },
          blur() {
            composition = null
            return false
          },
          keydown(view, event) {
            // A system IME can leave composition without sending compositionend.
            if (composition && !composition.ended && !view.composing && !event.isComposing) composition = null
            return false
          },
          compositionstart(view) {
            const { doc, selection } = view.state
            composition = view.editable && selection instanceof TextSelection && selection.$from.sameParent(selection.$to)
              ? { doc, selection, ended: false } : null
            return false
          },
          compositionend(view, event) {
            const session = composition
            if (!session || session.ended) return false
            session.ended = true
            // ProseMirror schedules its pending DOM flush after this handler.
            queueMicrotask(() => queueMicrotask(() => {
              if (composition !== session) return
              composition = null
              if (view.isDestroyed || !view.editable || view.composing || !event.data) return
              const { state } = view
              const { selection } = state
              const { $from, $to } = session.selection
              if (!(selection instanceof TextSelection) || !selection.empty ||
                  selection.$head.start() !== $from.start() || session.doc.eq(state.doc) ||
                  $from.parent.type.spec.code) return

              const from = selection.head - event.data.length
              const actual = selection.$head.parent
              if (from < $from.start() ||
                  state.doc.textBetween(from, selection.head) !== event.data ||
                  !$from.parent.content.cut(0, from - $from.start()).eq(actual.content.cut(0, from - $from.start())) ||
                  !$to.parent.content.cut($to.parentOffset).eq(actual.content.cut(selection.$head.parentOffset))) return

              const tr = state.tr
              applyMarkdownTyping(tr, { from, to: selection.head }, lex)
              if (tr.docChanged) view.dispatch(tr.setMeta('composition', session.id))
            }))
            return false
          },
        },
      },
    })]
  },
})
