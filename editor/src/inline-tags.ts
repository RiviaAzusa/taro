import { Extension } from '@tiptap/core'
import type { Node } from '@tiptap/pm/model'
import { Plugin } from '@tiptap/pm/state'
import { Decoration, DecorationSet } from '@tiptap/pm/view'

const tag = /(?:^|[\s(（，,。])#([\p{L}\p{N}_][\p{L}\p{M}\p{N}_-]*(?:\/[\p{L}\p{N}_][\p{L}\p{M}\p{N}_-]*)*)/gu
const color = /^(?:[a-f\d]{3,4}|[a-f\d]{6}|[a-f\d]{8})$/i

function scan(paragraph: Node) {
  const tags: { from: number; name: string }[] = []
  paragraph.forEach((node, offset) => {
    if (!node.text || node.marks.some(mark => ['code', 'link'].includes(mark.type.name))) return
    for (const match of node.text.matchAll(tag)) {
      const name = match[1]!
      if (color.test(name)) continue
      const from = offset + match.index + match[0].indexOf('#')
      if (from && !match.index && match[0].startsWith('#') &&
          !/[\s(（，,。]/u.test(paragraph.textBetween(from - 1, from, '', '\n'))) continue
      tags.push({ from, name })
    }
  })
  return tags
}

export const InlineTags = Extension.create({
  name: 'inlineTags',
  addProseMirrorPlugins() {
    const cache = new WeakMap<Node, ReturnType<typeof scan>>()
    function decorate(doc: Node) {
      const decorations: Decoration[] = []
      doc.descendants((node, pos) => {
        if (node.type.name !== 'paragraph') return !node.isTextblock
        const tags = cache.get(node) ?? scan(node)
        cache.set(node, tags)
        for (const { from, name } of tags) {
          const start = pos + 1 + from
          decorations.push(Decoration.inline(start, start + 1 + name.length, { 'data-inline-tag': name }))
        }
        return false
      })
      return DecorationSet.create(doc, decorations)
    }
    return [new Plugin<DecorationSet>({
      state: {
        init: (_, state) => decorate(state.doc),
        apply: (tr, old) => tr.docChanged ? decorate(tr.doc) : old,
      },
      props: { decorations(state) { return this.getState(state) } },
    })]
  },
})
