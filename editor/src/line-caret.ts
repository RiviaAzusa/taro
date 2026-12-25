import type { EditorView } from '@tiptap/pm/view'

// WebKit paints a full line-height caret on subsequent lines of a paragraph.
// Use the text range for its geometry without splitting the editable text.
export function lineCaret(view: EditorView) {
  const root = view.dom
  const doc = root.ownerDocument
  let observed: HTMLElement | null = null

  function paint() {
    const selection = doc.getSelection()
    const node = selection?.anchorNode
    const paragraph = node?.parentElement?.closest('p')
    const firstBreak = paragraph?.querySelector('br:not(.ProseMirror-trailingBreak)')
    if (!selection?.isCollapsed || node?.nodeType !== Node.TEXT_NODE ||
        !paragraph || !root.contains(paragraph) || !view.editable || view.composing ||
        !firstBreak || paragraph.querySelector('.taro-break-caret')) {
      clear()
      return
    }

    const range = selection.getRangeAt(0)
    const rect = range.getBoundingClientRect()
    if (!rect.height || rect.top < firstBreak.getBoundingClientRect().bottom) {
      clear()
      return
    }

    if (observed !== paragraph) {
      clear()
      observed = paragraph
      resize?.observe(root)
      resize?.observe(paragraph)
    }
    const origin = root.getBoundingClientRect()
    const zoom = parseFloat(getComputedStyle(root).getPropertyValue('--editor-zoom')) || 1
    root.style.setProperty('--caret-x', (rect.left - origin.left) / zoom + 'px')
    root.style.setProperty('--caret-y', (rect.top - origin.top) / zoom + 'px')
    root.style.setProperty('--caret-height', rect.height / zoom + 'px')
    root.classList.add('has-line-caret')
  }

  function clear() {
    if (!observed) return
    resize?.disconnect()
    observed = null
    root.classList.remove('has-line-caret')
  }

  const resize = typeof ResizeObserver === 'undefined' ? null : new ResizeObserver(paint)
  let composeTimer: ReturnType<typeof setTimeout> | null = null
  function onCompositionEnd() {
    paint()
    if (composeTimer !== null) clearTimeout(composeTimer)
    composeTimer = setTimeout(() => {
      composeTimer = null
      paint()
    }, 30)
  }
  doc.addEventListener('selectionchange', paint)
  root.addEventListener('blur', clear)
  root.addEventListener('focus', paint)
  root.addEventListener('compositionstart', clear)
  root.addEventListener('compositionend', onCompositionEnd)
  return {
    update: paint,
    destroy() {
      if (composeTimer !== null) clearTimeout(composeTimer)
      clear()
      doc.removeEventListener('selectionchange', paint)
      root.removeEventListener('blur', clear)
      root.removeEventListener('focus', paint)
      root.removeEventListener('compositionstart', clear)
      root.removeEventListener('compositionend', onCompositionEnd)
    },
  }
}
