export type EditorMode = 'wysiwyg' | 'readonly' | 'source'
export type EditorTheme = 'light' | 'dark'

export interface FrontmatterState {
  format: 'yaml' | 'toml'
  raw: string
  data: Readonly<Record<string, unknown>> | null
  error?: string
}

export interface FormattingState {
  bold: boolean
  italic: boolean
  strike: boolean
  inlineCode: boolean
  heading: number | null
  bulletList: boolean
  orderedList: boolean
  taskList: boolean
  blockquote: boolean
  codeBlock: boolean
  link: boolean
}

export interface EditorStateSnapshot {
  mode: EditorMode
  dirty: boolean
  docVersion: number
  isComposing: boolean
  formattingState: FormattingState
  selectionText: string
  canRoundtripSafely: boolean
  frontmatter: FrontmatterState | null
}

export interface LoadDocumentRequest {
  markdown: string
  draftMarkdown?: string
  baseUrl?: string
  mode?: EditorMode
  docVersion: number
}

export interface ExternalReloadRequest {
  markdown: string
  baseUrl?: string
  docVersion: number
  expectedDocVersion: number
  force?: boolean
}

export type ExternalReloadResult =
  | { applied: true }
  | { applied: false; reason: 'composing' | 'version-mismatch' | 'dirty' | 'not-ready' }

export interface HeadingItem {
  id: string
  level: number
  text: string
  index: number
}

export interface Outline {
  docVersion: number
  items: HeadingItem[]
}

export interface FindOptions {
  caseSensitive?: boolean
  beginsWith?: boolean
  wholeWord?: boolean
}

export interface FindResult {
  activeIndex: number
  total: number
}

export type EditorCommand =
  | 'bold'
  | 'italic'
  | 'strike'
  | 'inlineCode'
  | 'heading'
  | 'bulletList'
  | 'orderedList'
  | 'taskList'
  | 'clearList'
  | 'blockquote'
  | 'codeBlock'
  | 'horizontalRule'
  | 'link'
  | 'insertTable'
  | 'undo'
  | 'redo'

export interface CommandPayload {
  level?: number
  href?: string
  rows?: number
  columns?: number
}

export interface SelectionBookmark {
  docVersion: number
  mode: EditorMode
  from: number
  to: number
}

export type BookmarkAction =
  | { type: 'insertText'; text: string }
  | { type: 'insertLink'; href: string; text?: string }
  | { type: 'insertImage'; src: string; alt?: string; title?: string }

export interface TaroEditorBridge {
  loadDocument(request: LoadDocumentRequest): EditorStateSnapshot
  applyExternalReload(request: ExternalReloadRequest): ExternalReloadResult
  getMarkdown(): string
  markSaved(markdown: string, docVersion: number): boolean
  setAssetBaseUrl(baseUrl: string): void
  getState(): EditorStateSnapshot
  setMode(mode: EditorMode): EditorStateSnapshot
  setTheme(theme: EditorTheme): void
  setZoom(factor: number): void
  getOutline(): Outline
  scrollToHeading(index: number): boolean
  find(query: string, options?: FindOptions): FindResult
  findNext(): FindResult
  findPrev(): FindResult
  clearFind(): FindResult
  execCommand(command: EditorCommand, payload?: CommandPayload): boolean
  captureSelectionBookmark(): SelectionBookmark
  applyAtBookmark(bookmark: SelectionBookmark, action: BookmarkAction): boolean
}

export type NativeEvent = {
  [Type in keyof NativeEventPayloads]: {
    type: Type
    payload: NativeEventPayloads[Type]
  }
}[keyof NativeEventPayloads]

export interface NativeEventPayloads {
  ready: { version: 1 }
  compositionChanged: { docVersion: number; isComposing: boolean }
  dirtyChanged: { docVersion: number; dirty: boolean }
  contentChanged: { docVersion: number; dirty: boolean; markdown?: string }
  selectionChanged: {
    docVersion: number
    selectionText: string
    formattingState: FormattingState
  }
  outlineChanged: Outline
  modeChanged: { docVersion: number; mode: EditorMode }
  linkClicked: { docVersion: number; href: string; resolvedHref: string }
  contentError: { docVersion: number; mode: 'source'; message: string }
}

declare global {
  interface Window {
    __taroEditor: TaroEditorBridge
    webkit?: {
      messageHandlers?: {
        taroEditor?: { postMessage(message: NativeEvent): void }
      }
    }
  }
}

export function postToNative(message: NativeEvent): void {
  window.webkit?.messageHandlers?.taroEditor?.postMessage(message)
}
