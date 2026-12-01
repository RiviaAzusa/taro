import './styles/base.css'
import sample from './sample.md?raw'
import { TaroEditorController } from './controller.ts'
import { postToNative, type EditorMode, type NativeEvent } from './bridge/protocol.ts'

const mount = document.querySelector<HTMLElement>('#editor')!
const source = document.querySelector<HTMLTextAreaElement>('#source')!
const frontmatter = document.querySelector<HTMLElement>('#frontmatter')!
const title = document.querySelector<HTMLElement>('#document-title')!
const status = document.querySelector<HTMLElement>('#document-status')!
const modeLabel = document.querySelector<HTMLElement>('#mode-label')!
const dirtyLabel = document.querySelector<HTMLElement>('#dirty-label')!
const themeToggle = document.querySelector<HTMLButtonElement>('#theme-toggle')!
const modeButtons = Array.from(document.querySelectorAll<HTMLButtonElement>('[data-mode]'))

const modeNames: Record<EditorMode, string> = {
  wysiwyg: '所见即所得',
  readonly: '只读预览',
  source: 'Markdown 源码',
}

function syncChrome() {
  const state = controller.getState()
  const frontmatterTitle = state.frontmatter?.data?.title
  title.textContent = typeof frontmatterTitle === 'string' ? frontmatterTitle : 'Taro Editor'
  status.textContent = state.canRoundtripSafely ? 'Markdown · 保真编辑' : 'Markdown · 需复核源码'
  modeLabel.textContent = modeNames[state.mode]
  dirtyLabel.textContent = state.dirty ? '有未存储修改' : '所有修改已同步'
  dirtyLabel.classList.toggle('is-dirty', state.dirty)
  for (const button of modeButtons) {
    button.setAttribute('aria-pressed', String(button.dataset.mode === state.mode))
  }
}

function handleEvent(event: NativeEvent) {
  postToNative(event)
  if (event.type !== 'selectionChanged' && event.type !== 'outlineChanged') syncChrome()
}

const controller = new TaroEditorController({ editor: mount, source, frontmatter }, handleEvent)
window.__taroEditor = controller

for (const button of modeButtons) {
  button.addEventListener('click', () => controller.setMode(button.dataset.mode as EditorMode))
}

const initialTheme = window.matchMedia('(prefers-color-scheme: dark)').matches ? 'dark' : 'light'
controller.setTheme(initialTheme)
themeToggle.addEventListener('click', () => {
  controller.setTheme(document.documentElement.dataset.theme === 'dark' ? 'light' : 'dark')
})

const hosted = window.webkit?.messageHandlers?.taroEditor !== undefined
controller.loadDocument({
  markdown: hosted ? '' : sample,
  baseUrl: hosted ? undefined : new URL('.', window.location.href).href,
  docVersion: 1,
  mode: 'wysiwyg',
})
syncChrome()
postToNative({ type: 'ready', payload: { version: 1 } })
