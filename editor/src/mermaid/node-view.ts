import type { NodeViewRenderer } from '@tiptap/core'
import { closeHistory } from '@tiptap/pm/history'
import { editorStrings } from '../language.ts'
import { loadMermaid } from './bundle.ts'
import { mermaidFence } from './fence.ts'

export const openMermaidSource = 'taro-open-mermaid-source'

function element<K extends keyof HTMLElementTagNameMap>(tag: K, className: string) {
  const result = document.createElement(tag)
  result.className = className
  return result
}

function errorMessage(error: unknown): string {
  const message = String(error instanceof Error ? error.message : error)
  const first = message.split(/\r?\n/, 1)[0] ?? ''
  return first.replace(/:\s*$/, '').slice(0, 180)
}

export const mermaidNodeView: NodeViewRenderer = ({ node, editor, getPos, view }) => {
  let current = node
  let raw = String(node.attrs.raw)
  let fence = mermaidFence(raw)
  const fallback = element('pre', 'raw-source-block')
  fallback.dataset.rawKind = node.type.name
  fallback.dataset.codeLanguage = fence ? 'mermaid' : 'mermaid / math'
  const code = document.createElement('code')
  code.textContent = raw
  fallback.append(code)
  // ProseMirror recreates this static view when the math node's raw attribute changes.
  if (!fence) return { dom: fallback }

  const dom = element('div', 'mermaid-block')
  dom.contentEditable = 'false'
  const preview = element('div', 'mermaid-preview')
  const error = element('p', 'mermaid-error')
  error.setAttribute('role', 'status')
  const edit = element('button', 'mermaid-edit')
  const panel = element('div', 'mermaid-source')
  const input = document.createElement('textarea')
  input.dataset.mermaidSource = ''
  input.spellcheck = false
  input.rows = 7
  const actions = element('div', 'mermaid-actions')
  const cancel = document.createElement('button')
  const apply = document.createElement('button')
  edit.type = cancel.type = apply.type = 'button'
  actions.append(cancel, apply)
  panel.append(input, actions)
  dom.append(preview, fallback, error, edit, panel)
  preview.hidden = error.hidden = panel.hidden = true

  let mode: string | undefined
  let render: AbortController | undefined
  function queueRender() {
    render?.abort()
    render = undefined
    if (!dom.isConnected || mode === 'source' || !fence) return
    render = new AbortController()
    const { signal } = render
    const source = fence.source
    void loadMermaid()
      .then(renderer => renderer.render(source, dom, signal))
      .then(svg => {
        if (signal.aborted) return
        preview.innerHTML = svg
        const diagram = preview.querySelector('svg')
        // Mermaid's responsive SVGs record their measured width in max-width.
        // Use that width as the intrinsic size so the viewport can scroll.
        if (diagram?.style.maxWidth.endsWith('px')) {
          diagram.style.width = diagram.style.maxWidth
          diagram.style.removeProperty('max-width')
        }
        preview.hidden = false
        fallback.hidden = error.hidden = true
      }, reason => {
        if (signal.aborted) return
        error.textContent = `Mermaid · ${errorMessage(reason)}`
        error.hidden = false
      })
  }

  function updateLabels() {
    const labels = editorStrings()
    edit.textContent = labels.editDiagram
    input.setAttribute('aria-label', labels.diagramSource)
    cancel.textContent = labels.cancel
    apply.textContent = labels.apply
  }

  function showSource(): void {
    if (!editor.isEditable || !fence || !panel.hidden) return
    input.value = fence.source
    panel.hidden = false
    edit.hidden = true
    input.focus()
  }

  function closeSource(focusEditor = true): void {
    panel.hidden = true
    edit.hidden = false
    if (focusEditor) view.focus()
  }

  function applySource(): void {
    const pos = getPos()
    if (!editor.isEditable || panel.hidden || !fence || pos === undefined || view.state.doc.nodeAt(pos) !== current) return
    const next = fence.replaceSource(input.value)
    closeSource()
    if (next !== raw) {
      view.dispatch(closeHistory(view.state.tr.setNodeMarkup(pos, undefined, { ...current.attrs, raw: next })))
    }
  }

  edit.addEventListener('click', showSource)
  cancel.addEventListener('click', () => closeSource())
  apply.addEventListener('click', applySource)
  input.addEventListener('keydown', event => {
    if (event.isComposing) return
    if (event.key === 'Escape') closeSource()
    else if (event.key === 'Enter' && (event.metaKey || event.ctrlKey)) applySource()
    else return
    event.preventDefault()
    event.stopPropagation()
  })
  dom.addEventListener(openMermaidSource, showSource)
  dom.addEventListener('dblclick', event => {
    if (panel.contains(event.target as Node)) return
    if (editor.isEditable) event.preventDefault()
    showSource()
  })
  preview.addEventListener('click', event => {
    if (!(event.target as Element).closest('a')) return
    event.preventDefault()
    event.stopPropagation()
  })

  updateLabels()
  let mount: HTMLElement | null = null
  const observer = new MutationObserver(records => {
    const previousMode = mode
    mode = mount?.dataset.mode
    if (!editor.isEditable && !panel.hidden) closeSource(false)
    if (records.some(record => record.attributeName === 'lang')) updateLabels()
    if (previousMode === 'source' || mode === 'source' || records.some(record =>
      record.target !== mount && record.attributeName !== 'lang')) queueRender()
  })
  let destroyed = false
  queueMicrotask(() => {
    if (destroyed || !dom.isConnected) return
    mount = dom.closest('.editor-mount')
    mode = mount?.dataset.mode
    if (mount) observer.observe(mount, { attributes: true, attributeFilter: ['data-mode'] })
    observer.observe(document.documentElement, { attributes: true, attributeFilter: ['data-mdp-color-scheme', 'lang'] })
    const overrides = document.getElementById('mdp-theme-overrides')
    if (overrides) observer.observe(overrides, { childList: true, characterData: true, subtree: true })
    queueRender()
  })

  return {
    dom,
    update(updated) {
      if (updated.type !== current.type) return false
      const updatedRaw = String(updated.attrs.raw)
      const updatedFence = mermaidFence(updatedRaw)
      if (!updatedFence) return false
      current = updated
      if (updatedRaw === raw) return true
      raw = updatedRaw
      fence = updatedFence
      code.textContent = raw
      if (!panel.hidden) closeSource(false)
      queueRender()
      return true
    },
    stopEvent: event => edit.contains(event.target as Node) || panel.contains(event.target as Node),
    ignoreMutation: mutation => mutation.type !== 'selection' || panel.contains(mutation.target),
    destroy() {
      destroyed = true
      render?.abort()
      observer.disconnect()
    },
  }
}
