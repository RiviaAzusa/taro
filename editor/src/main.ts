import './styles/base.css'
import sample from './sample.md?raw'
import { TaroEditorController } from './controller.ts'
import { postToNative } from './bridge/protocol.ts'

const hosted = window.webkit?.messageHandlers?.taroEditor !== undefined
if (!hosted) document.documentElement.dataset.browserPreview = 'true'

// Vite injects the base stylesheet while evaluating the import above. Keep
// the host-owned override slots after it so native theme edits always win.
for (const id of ['mdp-theme-overrides', 'mdp-reader-layout']) {
  const style = document.getElementById(id)
  if (style) document.head.append(style)
}

const controller = new TaroEditorController({
  editor: document.querySelector<HTMLElement>('#editor')!,
  source: document.querySelector<HTMLTextAreaElement>('#source')!,
  sourceGutter: document.querySelector<HTMLElement>('#source-gutter')!,
  frontmatter: document.querySelector<HTMLElement>('#frontmatter')!,
})
window.__taroEditor = controller
controller.setTheme(window.matchMedia('(prefers-color-scheme: dark)').matches ? 'dark' : 'light')
if (!hosted) {
  controller.loadDocument({
    markdown: sample,
    baseUrl: new URL('.', window.location.href).href,
    docVersion: 1,
    mode: 'wysiwyg',
  })
}
postToNative({ type: 'ready', payload: { version: 1 } })
