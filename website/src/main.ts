import './style.css'
import { themeStrip } from './strip'
import { themes } from './themes'
const english = document.documentElement.lang === 'en'
const language = document.querySelector<HTMLAnchorElement>('#language')!
try {
  const choice = localStorage.getItem('taro-language')
  if (!english && !location.search && (choice ? choice === 'en' : !navigator.language.startsWith('zh'))) {
    location.replace('./en.html' + location.hash)
  }
  language.onclick = () => localStorage.setItem('taro-language', english ? 'zh' : 'en')
} catch {
  // The language links also work when storage is disabled.
}

const find = (selector: string) => document.querySelector<HTMLElement>(selector)!
const stage = find('#stage')
const reduced = matchMedia('(prefers-reduced-motion: reduce)')

function scrub() {
  const { top, height } = stage.getBoundingClientRect()
  const span = height - find('.scene').offsetHeight
  const progress = span > 0 ? Math.min(1, Math.max(0, -top / span)) : 0
  stage.style.setProperty('--p', progress.toFixed(4))
  stage.toggleAttribute('data-open', progress > .17)
}

window.addEventListener('scroll', scrub, { passive: true })
window.addEventListener('resize', scrub)
reduced.addEventListener('change', scrub)
scrub()
find('[data-show-window]').onclick = () => {
  if (reduced.matches) find('#quicklook').scrollIntoView()
  else window.scrollTo({ top: stage.offsetHeight - find(".scene").offsetHeight })
}

const space = find('.space')
const preview = find('#preview')
const file = find('.file')
function togglePreview() {
  const open = space.getAttribute('aria-expanded') !== 'true'
  space.setAttribute('aria-expanded', String(open))
  space.querySelector('span')!.textContent = english ? (open ? 'Close preview' : 'Open preview') : open ? '收起预览' : '打开预览'
  file.inert = open
  preview.inert = !open
  preview.setAttribute('aria-hidden', String(!open))
  space.classList.add('pressed')
  setTimeout(() => space.classList.remove('pressed'), 160)
}
file.inert = true
space.onclick = preview.onclick = file.onclick = togglePreview
document.addEventListener('keydown', event => {
  if (event.code !== 'Space' || event.target !== document.body || event.shiftKey) return
  const { top, bottom } = find('.peek-stage').getBoundingClientRect()
  if (top < 0 || bottom > innerHeight) return
  event.preventDefault()
  if (!event.repeat) togglePreview()
})

function switchImages(selector: string, container: string) {
  const buttons = document.querySelectorAll<HTMLButtonElement>(selector)
  const images = document.querySelectorAll<HTMLImageElement>(container + ' img')
  buttons.forEach((button, index) => {
    button.onclick = () => {
      buttons.forEach(item => item.setAttribute('aria-pressed', String(item === button)))
      images.forEach((image, i) => image.hidden = i !== index)
    }
  })
}
switchImages('[data-drawing]', '.chart')
switchImages('[data-mode]', '.edit-shot')

themeStrip(find('#strip'), find('#strip-note'), key => {
  const theme = themes.find(item => item.id + '-' + item.scheme === key)
  if (!theme) return
  const root = document.documentElement
  root.dataset.scheme = theme.scheme
  for (const name of ['page', 'text', 'accent'] as const) root.style.setProperty('--' + name, theme[name])
})
