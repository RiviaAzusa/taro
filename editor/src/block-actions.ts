import { editorStrings } from './language.ts'

const icons = {
  wrapCode: '<path d="M2.5 4.5h13M2.5 8.5h9.5a3 3 0 0 1 0 6H8m2.5-2.5L8 14.5l2.5 2.5M2.5 12.5h2.5"/>',
  copyCode: '<rect x="3" y="5.5" width="9" height="10" rx="2"/><path d="M6 5.5v-1A2 2 0 0 1 8 2.5h5a2 2 0 0 1 2 2v6a2 2 0 0 1-2 2h-1"/>',
  diagramMenu: '<g fill="currentColor" stroke="none"><circle cx="4" cy="9" r="1.4"/><circle cx="9" cy="9" r="1.4"/><circle cx="14" cy="9" r="1.4"/></g>',
  expandDiagram: '<path d="M10.5 7.5 15 3m-4.5 0H15v4.5M7.5 10.5 3 15m0-4.5V15h4.5"/>',
}

type BlockAction = keyof typeof icons

function localizeBlockAction(button: HTMLButtonElement): void {
  const labels = editorStrings()
  const action = button.dataset.blockAction as BlockAction
  const label = button.hasAttribute('data-copied') ? labels.copied : labels[action]
  button.title = label
  button.setAttribute('aria-label', label)
}

export function localizeBlockActions(root: HTMLElement): void {
  root.querySelectorAll<HTMLButtonElement>('button[data-block-action]').forEach(localizeBlockAction)
}

export function blockAction(action: BlockAction, className: string): HTMLButtonElement {
  const button = document.createElement('button')
  button.type = 'button'
  button.className = className
  button.dataset.blockAction = action
  const isCopy = action === 'copyCode'
  button.innerHTML = `<svg viewBox="0 0 18 18" fill="none" stroke="currentColor"
    stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
    <g class="block-action-icon">${icons[action]}</g>
    ${isCopy ? '<path class="block-action-check" d="m4 9 3.5 3.5 6.5-7"/>' : ''}
  </svg>`
  localizeBlockAction(button)
  button.addEventListener('mousedown', event => event.preventDefault())
  return button
}

export function bindCopyAction(button: HTMLButtonElement, copy: () => boolean | Promise<boolean>): void {
  let timer: ReturnType<typeof setTimeout> | undefined
  button.addEventListener('click', async () => {
    try {
      if (!await copy() || !button.isConnected) return
      clearTimeout(timer)
      button.dataset.copied = 'true'
      localizeBlockAction(button)
      timer = setTimeout(() => {
        delete button.dataset.copied
        localizeBlockAction(button)
      }, 1500)
    } catch {
      // A denied clipboard request leaves the action available for another attempt.
    }
  })
}
