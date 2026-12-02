import { Extension, type Editor } from '@tiptap/core'
import type { Node as ProseMirrorNode } from '@tiptap/pm/model'
import { Plugin, PluginKey, type Transaction } from '@tiptap/pm/state'
import { Decoration, DecorationSet, type EditorView } from '@tiptap/pm/view'
import type { FindOptions, FindResult } from './bridge/protocol.ts'

interface FindRange {
  from: number
  to: number
}

interface FindPluginState {
  query: string
  options: FindOptions
  ranges: FindRange[]
  activeIndex: number
  decorations: DecorationSet
  needsRefresh: boolean
}

type FindMeta =
  | { type: 'set'; query: string; options: FindOptions }
  | { type: 'move'; direction: 1 | -1 }
  | { type: 'clear' }
  | { type: 'refresh' }

const emptyState: FindPluginState = {
  query: '',
  options: {},
  ranges: [],
  activeIndex: -1,
  decorations: DecorationSet.empty,
  needsRefresh: false,
}

export const findPluginKey = new PluginKey<FindPluginState>('taroFind')

function escapeRegExp(value: string): string {
  return value.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')
}

function makeDecorations(doc: ProseMirrorNode, ranges: FindRange[], activeIndex: number) {
  if (!ranges.length) return DecorationSet.empty
  return DecorationSet.create(doc, ranges.map((range, index) => Decoration.inline(
    range.from,
    range.to,
    {
      class: index === activeIndex ? 'taro-find-match taro-find-active' : 'taro-find-match',
      'data-find-index': String(index),
      ...(index === activeIndex ? { 'data-active': 'true' } : {}),
    },
  )))
}

function findMatcher(query: string, options: FindOptions): RegExp {
  const start = options.beginsWith ? '(?<![\\p{L}\\p{N}_])' : ''
  return new RegExp(`${start}${escapeRegExp(query)}`, 'giu')
}

export function findTextRanges(text: string, query: string, options: FindOptions): FindRange[] {
  if (!query) return []
  const ranges: FindRange[] = []
  for (const match of text.matchAll(findMatcher(query, options))) {
    ranges.push({ from: match.index, to: match.index + match[0].length })
    if (ranges.length === 5000) break
  }
  return ranges
}

function calculateRanges(doc: ProseMirrorNode, query: string, options: FindOptions): FindRange[] {
  if (!query) return []
  const ranges: FindRange[] = []
  const matcher = findMatcher(query, options)

  doc.descendants((node, position) => {
    if (!node.isTextblock) return true
    const segments: Array<{
      text: string
      textStart: number
      textEnd: number
      from: number
    }> = []
    let textLength = 0

    node.descendants((child, relativePosition) => {
      if (!child.isText) return
      const text = child.text ?? ''
      segments.push({
        text,
        textStart: textLength,
        textEnd: textLength + text.length,
        from: position + 1 + relativePosition,
      })
      textLength += text.length
    })

    const visibleText = segments.map(segment => segment.text).join('')
    matcher.lastIndex = 0
    let match: RegExpExecArray | null
    while ((match = matcher.exec(visibleText)) && ranges.length < 5000) {
      const startOffset = match.index
      const endOffset = startOffset + match[0].length
      const startSegment = segments.find(segment =>
        startOffset >= segment.textStart && startOffset < segment.textEnd,
      )
      const endSegment = segments.find(segment =>
        endOffset > segment.textStart && endOffset <= segment.textEnd,
      )
      if (startSegment && endSegment) {
        ranges.push({
          from: startSegment.from + startOffset - startSegment.textStart,
          to: endSegment.from + endOffset - endSegment.textStart,
        })
      }
      if (match[0].length === 0) matcher.lastIndex += 1
    }
    return false
  })
  return ranges
}

function result(state: FindPluginState | undefined): FindResult {
  return { activeIndex: state?.activeIndex ?? -1, total: state?.ranges.length ?? 0 }
}

function applyFind(transaction: Transaction, previous: FindPluginState, composing: boolean): FindPluginState {
  const meta = transaction.getMeta(findPluginKey) as FindMeta | undefined
  if (meta?.type === 'clear') return emptyState
  if (meta?.type === 'set') {
    return calculateMatches(transaction.doc, meta.query, meta.options, 0)
  }
  if (meta?.type === 'move') {
    if (!previous.ranges.length || previous.needsRefresh) return previous
    const activeIndex = (previous.activeIndex + meta.direction + previous.ranges.length)
      % previous.ranges.length
    return {
      ...previous,
      activeIndex,
      decorations: makeDecorations(transaction.doc, previous.ranges, activeIndex),
    }
  }
  if (!previous.query) return previous
  if (transaction.docChanged && (previous.needsRefresh || composing || transaction.getMeta('composition') != null)) {
    return {
      ...previous,
      decorations: previous.decorations.map(transaction.mapping, transaction.doc),
      needsRefresh: true,
    }
  }
  if (transaction.docChanged || (meta?.type === 'refresh' && previous.needsRefresh)) {
    return calculateMatches(transaction.doc, previous.query, previous.options, previous.activeIndex)
  }
  return previous
}

function calculateMatches(doc: ProseMirrorNode, query: string, options: FindOptions, index: number): FindPluginState {
  const ranges = calculateRanges(doc, query, options)
  const activeIndex = ranges.length ? Math.min(Math.max(index, 0), ranges.length - 1) : -1
  return { query, options, ranges, activeIndex, decorations: makeDecorations(doc, ranges, activeIndex), needsRefresh: false }
}

function createFindPlugin(editor: Editor): Plugin<FindPluginState> {
  let refreshTimer: ReturnType<typeof setTimeout> | undefined
  function scheduleRefresh(view: EditorView): void {
    if (refreshTimer !== undefined || !findPluginKey.getState(view.state)?.needsRefresh) return
    // ProseMirror applies the final DOM changes after handling compositionend.
    refreshTimer = setTimeout(() => {
      refreshTimer = undefined
      if (view.composing || !findPluginKey.getState(view.state)?.needsRefresh) return
      view.dispatch(view.state.tr.setMeta(findPluginKey, { type: 'refresh' }))
    }, 0)
  }

  return new Plugin<FindPluginState>({
    key: findPluginKey,
    state: {
      init: () => emptyState,
      apply: (transaction, previous) => applyFind(transaction, previous, editor.view.composing),
    },
    props: {
      decorations: state => findPluginKey.getState(state)?.decorations ?? DecorationSet.empty,
      handleDOMEvents: {
        compositionend(view) {
          scheduleRefresh(view)
          return false
        },
      },
    },
    view: () => ({
      update(view) {
        if (!view.composing) scheduleRefresh(view)
      },
      destroy() {
        clearTimeout(refreshTimer)
        refreshTimer = undefined
      },
    }),
  })
}

export const Find = Extension.create({
  name: 'taroFind',
  addProseMirrorPlugins() {
    return [createFindPlugin(this.editor)]
  },
})

export function setFind(editor: Editor, query: string, options: FindOptions = {}): FindResult {
  editor.view.dispatch(editor.state.tr.setMeta(findPluginKey, { type: 'set', query, options }))
  const active = editor.view.dom.querySelector('.taro-find-active') as HTMLElement | null
  active?.scrollIntoView?.({ block: 'center' })
  return result(findPluginKey.getState(editor.state))
}

export function moveFind(editor: Editor, direction: 1 | -1): FindResult {
  editor.view.dispatch(editor.state.tr.setMeta(findPluginKey, { type: 'move', direction }))
  const state = findPluginKey.getState(editor.state)
  const active = editor.view.dom.querySelector('.taro-find-active') as HTMLElement | null
  active?.scrollIntoView?.({ block: 'center', behavior: 'smooth' })
  return result(state)
}

export function clearFind(editor: Editor): FindResult {
  editor.view.dispatch(editor.state.tr.setMeta(findPluginKey, { type: 'clear' }))
  return result(findPluginKey.getState(editor.state))
}
