import type { Editor } from '@tiptap/core'
import { TextSelection } from '@tiptap/pm/state'
import type {
  BookmarkAction,
  CommandPayload,
  EditorCommand,
  EditorMode,
  EditorStateSnapshot,
  EditorTheme,
  ExternalReloadRequest,
  ExternalReloadResult,
  FindOptions,
  FindResult,
  FormattingState,
  LoadDocumentRequest,
  NativeEvent,
  Outline,
  SelectionBookmark,
  TaroEditorBridge,
} from './bridge/protocol.ts'
import { postToNative } from './bridge/protocol.ts'
import { createEditor, validateRoundtrip } from './editor.ts'
import { clearFind, moveFind, setFind } from './find.ts'
import { markdownImageDestination } from './raw-nodes.ts'
import {
  hasUnsafeSourceEdges,
  parseMarkdownEnvelope,
  serializeMarkdownEnvelope,
  type MarkdownEnvelope,
} from './frontmatter.ts'

export interface EditorElements {
  editor: HTMLElement
  source: HTMLTextAreaElement
  frontmatter?: HTMLElement
}

const emptyFormattingState: FormattingState = {
  bold: false,
  italic: false,
  strike: false,
  inlineCode: false,
  heading: null,
  bulletList: false,
  orderedList: false,
  taskList: false,
  blockquote: false,
  codeBlock: false,
  link: false,
}

function headingSlug(text: string): string {
  const slug = text
    .normalize('NFKC')
    .trim()
    .toLowerCase()
    .replace(/[^\p{L}\p{N}\s-]/gu, '')
    .replace(/\s+/g, '-')
  return slug || 'section'
}

export class TaroEditorController implements TaroEditorBridge {
  private currentEditor: Editor
  private diskEnvelope: MarkdownEnvelope = parseMarkdownEnvelope('')
  private envelope: MarkdownEnvelope = this.diskEnvelope
  private cleanModelSnapshot = ''
  private mode: EditorMode = 'wysiwyg'
  private docVersion = 0
  private dirty = false
  private composing = false
  private roundtripSafe = true
  private baseUrl = ''
  private sourceEntryMarkdown = ''
  private lastOutlineJSON = ''
  private readonly abortController = new AbortController()

  constructor(
    private readonly elements: EditorElements,
    private readonly sendEvent: (event: NativeEvent) => void = postToNative,
  ) {
    this.currentEditor = createEditor('', elements.editor, { editable: false })
    this.cleanModelSnapshot = JSON.stringify(this.currentEditor.getJSON())
    this.bindDOMEvents()
    this.applyModeVisibility()
  }

  get editor(): Editor {
    return this.currentEditor
  }

  private bindDOMEvents(): void {
    const signal = this.abortController.signal
    this.elements.editor.addEventListener('compositionstart', () => {
      this.composing = true
    }, { signal })
    this.elements.editor.addEventListener('compositionend', () => {
      this.composing = false
    }, { signal })
    this.elements.editor.addEventListener('click', event => {
      const target = event.target as Element | null
      const anchor = target?.closest('a[href]')
      if (!anchor) return
      event.preventDefault()
      const href = anchor.getAttribute('href') ?? ''
      let resolvedHref = href
      try {
        resolvedHref = new URL(href, this.baseUrl || document.baseURI).href
      } catch {
        // Keep the original href when the host supplied an invalid base URL.
      }
      this.sendEvent({
        type: 'linkClicked',
        payload: { docVersion: this.docVersion, href, resolvedHref },
      })
    }, { signal })

    this.elements.source.addEventListener('compositionstart', () => {
      this.composing = true
    }, { signal })
    this.elements.source.addEventListener('compositionend', () => {
      this.composing = false
    }, { signal })
    this.elements.source.addEventListener('input', () => {
      if (this.mode !== 'source') return
      this.envelope = this.sourceEnvelope()
      const output = serializeMarkdownEnvelope(this.envelope, this.envelope.body)
      this.setDirty(output !== this.diskEnvelope.rawDiskMarkdown)
      this.renderFrontmatter()
    }, { signal })
    for (const eventName of ['select', 'keyup', 'click']) {
      this.elements.source.addEventListener(eventName, () => {
        if (this.mode === 'source') this.publishSelection()
      }, { signal })
    }
  }

  private recreateEditor(body: string, editable: boolean): void {
    let ready = false
    const next = createEditor(body, null, {
      editable,
      onUpdate: () => {
        if (!ready) return
        this.setDirty(!this.isModelClean())
        this.publishSelection()
        this.publishOutline()
      },
      onSelectionUpdate: () => {
        if (ready) this.publishSelection()
      },
    })
    const staging = document.createElement('div')
    try {
      next.mount(staging)
    } catch (error) {
      next.destroy()
      throw error
    }
    const previous = this.currentEditor
    this.currentEditor = next
    previous.destroy()
    this.elements.editor.replaceChildren(...Array.from(staging.childNodes))
    ready = true
  }

  private isModelClean(): boolean {
    return JSON.stringify(this.currentEditor.getJSON()) === this.cleanModelSnapshot
  }

  private setDirty(dirty: boolean): void {
    if (dirty === this.dirty) return
    this.dirty = dirty
    this.sendEvent({
      type: 'dirtyChanged',
      payload: { docVersion: this.docVersion, dirty },
    })
  }

  private setBaseUrl(baseUrl = ''): void {
    this.baseUrl = baseUrl
    let base = document.querySelector<HTMLBaseElement>('base#taro-asset-base')
    if (!base) {
      base = document.createElement('base')
      base.id = 'taro-asset-base'
      document.head.prepend(base)
    }
    if (baseUrl) base.setAttribute('href', baseUrl)
    else base.removeAttribute('href')
  }

  private sourceEnvelope(): MarkdownEnvelope {
    const envelope = parseMarkdownEnvelope(this.elements.source.value)
    envelope.lineEnding = this.diskEnvelope.lineEnding
    envelope.trailingNewline = this.diskEnvelope.trailingNewline
    envelope.bom = this.diskEnvelope.bom
    if (envelope.lineEnding === '\r\n') {
      envelope.frontmatterSeparator = envelope.frontmatterSeparator
        .replace(/\r\n?/g, '\n')
        .replace(/\n/g, '\r\n')
    }
    if (envelope.frontmatter && envelope.lineEnding === '\r\n') {
      const raw = envelope.frontmatter.raw.replace(/\r\n?/g, '\n').replace(/\n/g, '\r\n')
      envelope.frontmatter = { ...envelope.frontmatter, raw }
    }
    return envelope
  }

  loadDocument(request: LoadDocumentRequest): EditorStateSnapshot {
    this.docVersion = request.docVersion
    this.setBaseUrl(request.baseUrl)
    this.diskEnvelope = parseMarkdownEnvelope(request.markdown)
    this.envelope = this.diskEnvelope
    this.mode = request.mode ?? 'wysiwyg'
    this.composing = false
    try {
      this.recreateEditor(this.envelope.body, this.mode === 'wysiwyg')
    } catch (error) {
      this.mode = 'source'
      this.recreateEditor('', false)
      this.cleanModelSnapshot = JSON.stringify(this.currentEditor.getJSON())
      this.roundtripSafe = false
      this.elements.source.value = request.markdown
      this.sourceEntryMarkdown = this.elements.source.value
      this.lastOutlineJSON = ''
      this.setDirty(false)
      this.applyModeVisibility()
      this.publishOutline()
      this.publishSelection()
      this.sendEvent({
        type: 'modeChanged',
        payload: { docVersion: this.docVersion, mode: 'source' },
      })
      this.notifyContentError(error)
      return this.getState()
    }
    this.cleanModelSnapshot = JSON.stringify(this.currentEditor.getJSON())
    this.setDirty(false)
    this.roundtripSafe = !this.envelope.hasUnclosedFrontmatter
      && !hasUnsafeSourceEdges(this.envelope.body)
      && validateRoundtrip(this.currentEditor)
    this.elements.source.value = request.markdown
    this.sourceEntryMarkdown = this.elements.source.value
    this.lastOutlineJSON = ''
    this.renderFrontmatter()
    this.applyModeVisibility()
    this.publishOutline()
    this.publishSelection()
    return this.getState()
  }

  private notifyContentError(error: unknown): void {
    this.sendEvent({
      type: 'contentError',
      payload: {
        docVersion: this.docVersion,
        mode: 'source',
        message: error instanceof Error ? error.message : String(error),
      },
    })
  }

  applyExternalReload(request: ExternalReloadRequest): ExternalReloadResult {
    if (this.composing) return { applied: false, reason: 'composing' }
    if (request.expectedDocVersion !== this.docVersion) {
      return { applied: false, reason: 'version-mismatch' }
    }
    if (this.dirty && !request.force) return { applied: false, reason: 'dirty' }
    this.loadDocument({
      markdown: request.markdown,
      baseUrl: request.baseUrl,
      docVersion: request.docVersion,
      mode: this.mode,
    })
    return { applied: true }
  }

  getMarkdown(): string {
    if (!this.dirty) return this.diskEnvelope.rawDiskMarkdown
    if (this.mode === 'source') {
      const envelope = this.sourceEnvelope()
      return serializeMarkdownEnvelope(envelope, envelope.body)
    }
    return serializeMarkdownEnvelope(this.envelope, this.currentEditor.getMarkdown())
  }

  getState(): EditorStateSnapshot {
    return {
      mode: this.mode,
      dirty: this.dirty,
      docVersion: this.docVersion,
      isComposing: this.composing,
      formattingState: this.formattingState(),
      selectionText: this.selectionText(),
      canRoundtripSafely: this.roundtripSafe,
      frontmatter: this.mode === 'source' && this.dirty
        ? this.sourceEnvelope().frontmatter
        : this.envelope.frontmatter,
    }
  }

  private formattingState(): FormattingState {
    if (this.mode === 'source') return { ...emptyFormattingState }
    const editor = this.currentEditor
    let heading: number | null = null
    for (let level = 1; level <= 6; level += 1) {
      if (editor.isActive('heading', { level })) heading = level
    }
    return {
      bold: editor.isActive('bold'),
      italic: editor.isActive('italic'),
      strike: editor.isActive('strike'),
      inlineCode: editor.isActive('code'),
      heading,
      bulletList: editor.isActive('bulletList'),
      orderedList: editor.isActive('orderedList'),
      taskList: editor.isActive('taskList'),
      blockquote: editor.isActive('blockquote'),
      codeBlock: editor.isActive('codeBlock'),
      link: editor.isActive('link'),
    }
  }

  private selectionText(): string {
    if (this.mode === 'source') {
      const source = this.elements.source
      return source.value.slice(source.selectionStart, source.selectionEnd)
    }
    const { from, to } = this.currentEditor.state.selection
    return this.currentEditor.state.doc.textBetween(from, to, ' ')
  }

  private publishSelection(): void {
    this.sendEvent({
      type: 'selectionChanged',
      payload: {
        docVersion: this.docVersion,
        selectionText: this.selectionText(),
        formattingState: this.formattingState(),
      },
    })
  }

  private publishOutline(): void {
    const outline = this.getOutline()
    const serialized = JSON.stringify(outline.items)
    if (serialized === this.lastOutlineJSON) return
    this.lastOutlineJSON = serialized
    this.sendEvent({ type: 'outlineChanged', payload: outline })
  }

  private renderFrontmatter(): void {
    const container = this.elements.frontmatter
    if (!container) return
    container.replaceChildren()
    const frontmatter = this.envelope.frontmatter
    container.hidden = !frontmatter || this.mode === 'source'
    if (!frontmatter) return

    const table = document.createElement('table')
    const body = document.createElement('tbody')
    const entries = Object.entries(frontmatter.data ?? {})
    if (frontmatter.error) entries.push(['解析错误', frontmatter.error])
    if (!entries.length) entries.push([frontmatter.format.toUpperCase(), null])

    for (const [key, value] of entries) {
      const row = document.createElement('tr')
      const heading = document.createElement('th')
      const cell = document.createElement('td')
      heading.scope = 'row'
      heading.textContent = key
      if (Array.isArray(value)) {
        for (const item of value) {
          const pill = document.createElement('span')
          pill.className = 'md-fm-pill'
          pill.textContent = typeof item === 'string' ? item : JSON.stringify(item)
          cell.append(pill)
        }
      } else if (value === null || value === undefined) {
        cell.className = 'md-fm-empty'
      } else {
        cell.textContent = typeof value === 'object' ? JSON.stringify(value) : String(value)
      }
      row.append(heading, cell)
      body.append(row)
    }
    table.append(body)
    container.append(table)
  }

  private applyModeVisibility(): void {
    const sourceMode = this.mode === 'source'
    this.elements.editor.hidden = sourceMode
    this.elements.source.hidden = !sourceMode
    this.currentEditor.setEditable(this.mode === 'wysiwyg')
    this.elements.editor.dataset.mode = this.mode
    this.elements.source.dataset.mode = this.mode
    this.renderFrontmatter()
  }

  setMode(mode: EditorMode): EditorStateSnapshot {
    if (mode === this.mode) return this.getState()
    const previousMode = this.mode

    if (mode === 'source') {
      clearFind(this.currentEditor)
      this.elements.source.value = this.getMarkdown()
      this.sourceEntryMarkdown = this.elements.source.value
      this.mode = 'source'
      this.applyModeVisibility()
      this.elements.source.focus()
    } else if (previousMode === 'source') {
      if (this.elements.source.value !== this.sourceEntryMarkdown) {
        const nextEnvelope = this.sourceEnvelope()
        try {
          this.recreateEditor(nextEnvelope.body, mode === 'wysiwyg')
        } catch (error) {
          this.envelope = nextEnvelope
          this.roundtripSafe = false
          this.setDirty(
            serializeMarkdownEnvelope(nextEnvelope, nextEnvelope.body)
              !== this.diskEnvelope.rawDiskMarkdown,
          )
          this.notifyContentError(error)
          this.publishSelection()
          return this.getState()
        }
        this.envelope = nextEnvelope
        this.roundtripSafe = !nextEnvelope.hasUnclosedFrontmatter
          && !hasUnsafeSourceEdges(nextEnvelope.body)
          && validateRoundtrip(this.currentEditor)
        this.setDirty(!this.isModelClean())
        this.lastOutlineJSON = ''
      }
      this.mode = mode
      this.applyModeVisibility()
      this.publishOutline()
    } else {
      this.mode = mode
      this.applyModeVisibility()
    }

    this.sendEvent({ type: 'modeChanged', payload: { docVersion: this.docVersion, mode } })
    this.publishSelection()
    return this.getState()
  }

  setTheme(theme: EditorTheme): void {
    document.documentElement.dataset.mdpColorScheme = theme
    delete document.documentElement.dataset.theme
    document.documentElement.style.colorScheme = theme
  }

  setZoom(factor: number): void {
    const zoom = Number.isFinite(factor) ? Math.min(3, Math.max(0.5, factor)) : 1
    document.documentElement.style.setProperty('--editor-zoom', String(zoom))
  }

  private headingEntries() {
    const entries: Array<{ id: string; level: number; text: string; index: number; position: number }> = []
    const identifiers = new Map<string, number>()
    this.currentEditor.state.doc.descendants((node, position) => {
      if (node.type.name !== 'heading') return
      const text = node.textContent
      const base = `heading-${headingSlug(text)}`
      const occurrence = (identifiers.get(base) ?? 0) + 1
      identifiers.set(base, occurrence)
      const id = occurrence === 1 ? base : `${base}-${occurrence}`
      const index = entries.length
      entries.push({ id, level: Number(node.attrs.level), text, index, position })
      const dom = this.currentEditor.view.nodeDOM(position)
      if (dom instanceof HTMLElement) {
        dom.id = id
        dom.dataset.headingId = id
      }
    })
    return entries
  }

  getOutline(): Outline {
    return {
      docVersion: this.docVersion,
      items: this.headingEntries().map(({ id, level, text, index }) => ({ id, level, text, index })),
    }
  }

  scrollToHeading(index: number): boolean {
    const entry = this.headingEntries()[index]
    if (!entry) return false
    const dom = this.currentEditor.view.nodeDOM(entry.position)
    if (dom instanceof HTMLElement) dom.scrollIntoView?.({ block: 'start', behavior: 'smooth' })
    return true
  }

  find(query: string, options: FindOptions = {}): FindResult {
    if (this.mode === 'source') return { activeIndex: -1, total: 0 }
    if (!query) return clearFind(this.currentEditor)
    return setFind(this.currentEditor, query, options)
  }

  findNext(): FindResult {
    if (this.mode === 'source') return { activeIndex: -1, total: 0 }
    return moveFind(this.currentEditor, 1)
  }

  findPrev(): FindResult {
    if (this.mode === 'source') return { activeIndex: -1, total: 0 }
    return moveFind(this.currentEditor, -1)
  }

  clearFind(): FindResult {
    return clearFind(this.currentEditor)
  }

  execCommand(command: EditorCommand, payload: CommandPayload = {}): boolean {
    if (this.mode !== 'wysiwyg') return false
    const editor = this.currentEditor
    if (command === 'undo') return editor.commands.undo()
    if (command === 'redo') return editor.commands.redo()
    const chain = editor.chain().focus()
    switch (command) {
      case 'bold': return chain.toggleBold().run()
      case 'italic': return chain.toggleItalic().run()
      case 'strike': return chain.toggleStrike().run()
      case 'inlineCode': return chain.toggleCode().run()
      case 'heading': {
        const level = payload.level
        if (!level || level < 1 || level > 6) return false
        return chain.toggleHeading({ level: level as 1 | 2 | 3 | 4 | 5 | 6 }).run()
      }
      case 'bulletList': return chain.toggleBulletList().run()
      case 'orderedList': return chain.toggleOrderedList().run()
      case 'taskList': return chain.toggleTaskList().run()
      case 'blockquote': return chain.toggleBlockquote().run()
      case 'codeBlock': return chain.toggleCodeBlock().run()
      case 'horizontalRule': return chain.setHorizontalRule().run()
      case 'link': return payload.href
        ? chain.extendMarkRange('link').setLink({ href: payload.href }).run()
        : chain.extendMarkRange('link').unsetLink().run()
      case 'insertTable': return chain.insertTable({
        rows: Math.max(1, payload.rows ?? 3),
        cols: Math.max(1, payload.columns ?? 3),
        withHeaderRow: true,
      }).run()
      default: return false
    }
  }

  captureSelectionBookmark(): SelectionBookmark {
    if (this.mode === 'source') {
      return {
        docVersion: this.docVersion,
        mode: this.mode,
        from: this.elements.source.selectionStart,
        to: this.elements.source.selectionEnd,
      }
    }
    const { from, to } = this.currentEditor.state.selection
    return { docVersion: this.docVersion, mode: this.mode, from, to }
  }

  applyAtBookmark(bookmark: SelectionBookmark, action: BookmarkAction): boolean {
    if (bookmark.docVersion !== this.docVersion || bookmark.mode !== this.mode) return false
    if (this.mode === 'source') {
      const source = this.elements.source
      const selected = source.value.slice(bookmark.from, bookmark.to)
      let replacement = ''
      if (action.type === 'insertText') replacement = action.text
      if (action.type === 'insertLink') replacement = `[${action.text ?? (selected || action.href)}](${action.href})`
      if (action.type === 'insertImage') {
        const title = action.title ? ` "${action.title.replace(/(["\\])/g, '\\$1')}"` : ''
        replacement = `![${action.alt ?? ''}](${markdownImageDestination(action.src)}${title})`
      }
      source.setRangeText(replacement, bookmark.from, bookmark.to, 'select')
      source.dispatchEvent(new Event('input', { bubbles: true }))
      source.focus()
      return true
    }

    const maximum = this.currentEditor.state.doc.content.size
    const from = Math.min(Math.max(0, bookmark.from), maximum)
    const to = Math.min(Math.max(from, bookmark.to), maximum)
    const range = { from, to }
    const chain = this.currentEditor.chain().focus().setTextSelection(range)
    if (action.type === 'insertText') return chain.insertContent(action.text).run()
    if (action.type === 'insertImage') {
      return chain.insertContent({
        type: 'image',
        attrs: { src: action.src, alt: action.alt ?? '', title: action.title ?? null },
      }).run()
    }
    if (action.text || from === to) {
      return chain.insertContent({
        type: 'text',
        text: action.text ?? action.href,
        marks: [{ type: 'link', attrs: { href: action.href } }],
      }).run()
    }
    return chain.extendMarkRange('link').setLink({ href: action.href }).run()
  }

  destroy(): void {
    this.abortController.abort()
    this.currentEditor.destroy()
  }
}
