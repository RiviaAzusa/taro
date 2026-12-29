const NARROW = 6
/** A band leans right by this much at the top and left by as much at the bottom. */
const SLANT = 5

/** One window cut into slanted bands, one theme each. The hovered band opens up. */
export function themeStrip(root: HTMLElement, note: HTMLElement, pick: (key: string) => void): void {
  const bands = [...root.querySelectorAll<HTMLElement>('[data-strip]')]
  const last = bands.length - 1
  const touch = matchMedia('(hover: none)').matches
  const hint = document.documentElement.lang === 'en'
    ? touch ? 'Tap to change the theme' : 'Hover to preview · Click to change the theme'
    : touch ? '轻点你喜欢的主题，整页一起换色' : '悬停预览，点一下让整页换色'

  const layout = (open: number) => {
    let edge = 0
    bands.forEach((band, index) => {
      const { width, start } = band.dataset
      const size = open < 0 ? Number(width) : index === open ? 100 - NARROW * last : NARROW
      // A closed band slides its picture so the text column starts at the cut.
      const shift = index === open || !start ? 0 : edge + SLANT - Number(start)
      band.style.setProperty('--shift', `${shift}%`)
      // The outer bands reach past the frame so their slanted edges never show.
      band.style.setProperty('--from', `${index === 0 ? -SLANT : edge}%`)
      edge += size
      band.style.setProperty('--to', `${index === last ? 100 + SLANT : edge}%`)
    })
    note.textContent = bands[open]?.dataset.note ?? hint
  }

  bands.forEach((band, index) => {
    band.addEventListener('pointerenter', () => layout(index))
    band.addEventListener('focus', () => layout(index))
    band.addEventListener('click', () => pick(band.dataset.strip!))
  })
  // Touch also leaves on finger up, which would close the band just tapped.
  root.addEventListener('pointerleave', event => {
    if (event.pointerType === 'mouse') layout(-1)
  })
  root.addEventListener('focusout', event => {
    if (!root.contains(event.relatedTarget as Node | null)) layout(-1)
  })
  layout(-1)
}
