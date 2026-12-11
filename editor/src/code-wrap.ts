import type { Node } from '@tiptap/pm/model'

const encoder = new TextEncoder()
const fingerprints = new WeakMap<Node, string>()

function fingerprint(node: Node): string {
  const cached = fingerprints.get(node)
  if (cached !== undefined) return cached

  const language = typeof node.attrs.language === 'string' ? node.attrs.language : ''
  let hash = 0x811c9dc5
  for (const byte of encoder.encode(language + '\n' + node.textContent)) {
    hash = Math.imul(hash ^ byte, 0x01000193)
  }
  const key = (hash >>> 0).toString(16).padStart(8, '0')
  fingerprints.set(node, key)
  return key
}

export function codeWrapKeys(doc: Node): Map<number, string> {
  const occurrences = new Map<string, number>()
  const keys = new Map<number, string>()
  doc.descendants((node, pos) => {
    if (node.type.name !== 'codeBlock') return
    const hash = fingerprint(node)
    const occurrence = occurrences.get(hash) ?? 0
    occurrences.set(hash, occurrence + 1)
    keys.set(pos, `${hash}#${occurrence}`)
    return false
  })
  return keys
}
