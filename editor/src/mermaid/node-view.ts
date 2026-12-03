import type { NodeViewRenderer } from '@tiptap/core'
import { editorStrings } from '../language.ts'
import { loadMermaid } from './bundle.ts'
import { mermaidFence } from './fence.ts'

export const openMermaidSource = 'taro-open-mermaid-source'
export const requestMermaidEdit = 'taro-request-mermaid-edit'

export function localizeMermaidEditButton(button: HTMLButtonElement): void {
  button.title = editorStrings().editDiagram
  button.setAttribute('aria-label', button.title)
}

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

export const mermaidNodeView: NodeViewRenderer = ({ node, editor, getPos }) => {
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
  edit.type = 'button'
  edit.innerHTML = `<svg viewBox="0 0 24 24" fill="none" stroke="currentColor"
    stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
    <path d="M12 5H5v14h14v-7M10 14l1-4 8-8 3 3-8 8-4 1z"/>
  </svg>`
  dom.append(preview, fallback, error, edit)
  preview.hidden = error.hidden = true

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

  function requestEdit(): void {
    const pos = getPos()
    if (!editor.isEditable || pos === undefined) return
    dom.dispatchEvent(new CustomEvent(requestMermaidEdit, { bubbles: true, detail: pos }))
  }

  edit.addEventListener('click', requestEdit)
  dom.addEventListener(openMermaidSource, requestEdit)
  dom.addEventListener('dblclick', event => {
    if (!editor.isEditable || edit.contains(event.target as Node)) return
    event.preventDefault()
    requestEdit()
  })
  preview.addEventListener('click', event => {
    if (!(event.target as Element).closest('a')) return
    event.preventDefault()
    event.stopPropagation()
  })

  localizeMermaidEditButton(edit)
  let mount: HTMLElement | null = null
  const observer = new MutationObserver(records => {
    const previousMode = mode
    mode = mount?.dataset.mode
    if (previousMode === 'source' || mode === 'source' || records.some(record => record.target !== mount)) queueRender()
  })
  let destroyed = false
  queueMicrotask(() => {
    if (destroyed || !dom.isConnected) return
    mount = dom.closest('.editor-mount')
    mode = mount?.dataset.mode
    if (mount) observer.observe(mount, { attributes: true, attributeFilter: ['data-mode'] })
    observer.observe(document.documentElement, { attributes: true, attributeFilter: ['data-mdp-color-scheme'] })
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
      queueRender()
      return true
    },
    stopEvent: event => edit.contains(event.target as Node),
    ignoreMutation: mutation => mutation.type !== 'selection',
    destroy() {
      destroyed = true
      render?.abort()
      observer.disconnect()
    },
  }
}
