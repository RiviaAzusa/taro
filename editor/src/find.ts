import { Extension, type Editor } from '@tiptap/core'
import type { Node as ProseMirrorNode } from '@tiptap/pm/model'
import { Plugin, PluginKey } from '@tiptap/pm/state'
import { Decoration, DecorationSet } from '@tiptap/pm/view'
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
}

type FindMeta =
  | { type: 'set'; query: string; options: FindOptions }
  | { type: 'move'; direction: 1 | -1 }
  | { type: 'clear' }

const emptyState: FindPluginState = {
  query: '',
  options: {},
  ranges: [],
  activeIndex: -1,
  decorations: DecorationSet.empty,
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
  const start = options.wholeWord || options.beginsWith ? '(?<![\\p{L}\\p{N}_])' : ''
  const end = options.wholeWord ? '(?![\\p{L}\\p{N}_])' : ''
  return new RegExp(`${start}${escapeRegExp(query)}${end}`, options.caseSensitive ? 'gu' : 'giu')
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

const findPlugin = new Plugin<FindPluginState>({
  key: findPluginKey,
  state: {
    init: () => emptyState,
    apply(transaction, previous) {
      const meta = transaction.getMeta(findPluginKey) as FindMeta | undefined
      if (meta?.type === 'clear') return emptyState
      if (meta?.type === 'set') {
        const ranges = calculateRanges(transaction.doc, meta.query, meta.options)
        const activeIndex = ranges.length ? 0 : -1
        return {
          query: meta.query,
          options: meta.options,
          ranges,
          activeIndex,
          decorations: makeDecorations(transaction.doc, ranges, activeIndex),
        }
      }
      if (meta?.type === 'move') {
        if (!previous.ranges.length) return previous
        const activeIndex = (previous.activeIndex + meta.direction + previous.ranges.length)
          % previous.ranges.length
        return {
          ...previous,
          activeIndex,
          decorations: makeDecorations(transaction.doc, previous.ranges, activeIndex),
        }
      }
      if (transaction.docChanged && previous.query) {
        const ranges = calculateRanges(transaction.doc, previous.query, previous.options)
        const activeIndex = ranges.length
          ? Math.min(Math.max(previous.activeIndex, 0), ranges.length - 1)
          : -1
        return {
          ...previous,
          ranges,
          activeIndex,
          decorations: makeDecorations(transaction.doc, ranges, activeIndex),
        }
      }
      return previous
    },
  },
  props: {
    decorations: state => findPluginKey.getState(state)?.decorations ?? DecorationSet.empty,
  },
})

export const Find = Extension.create({
  name: 'taroFind',
  addProseMirrorPlugins: () => [findPlugin],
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
