import type { SourceLayout } from './source-layout.ts'

export class SourceLineNumbers {
  private frame = 0
  private value: string | null = null
  private starts: number[] = []
  private geometryDirty = true
  private firstVisible = 0
  private active: Element | null = null

  constructor(
    private readonly source: HTMLTextAreaElement,
    private readonly gutter: HTMLElement,
    private readonly layout: SourceLayout,
  ) {}

  setVisible(visible: boolean): void {
    if (visible) this.updateStarts()
    if (this.gutter.hidden === !visible) return
    this.gutter.hidden = !visible
    this.layout.invalidate()
    this.schedule()
  }

  schedule(): void {
    this.geometryDirty = true
    this.scheduleSelection()
  }

  scheduleSelection(): void {
    if (this.frame || this.gutter.hidden) return
    this.frame = requestAnimationFrame(() => {
      this.frame = 0
      if (this.gutter.hidden) return
      if (this.geometryDirty) this.render()
      this.updateActive()
    })
  }

  private updateStarts(): void {
    const value = this.source.value
    if (this.value === value) return
    this.value = value
    this.starts = [0]
    for (let newline = value.indexOf('\n'); newline !== -1; newline = value.indexOf('\n', newline + 1)) {
      this.starts.push(newline + 1)
    }
    const digits = Math.max(3, String(this.starts.length).length)
    this.gutter.style.setProperty('--source-line-digits', String(digits))
  }

  private render(): void {
    this.updateStarts()
    this.geometryDirty = false
    const padding = parseFloat(getComputedStyle(this.source).paddingTop) || 0
    const scrollTop = this.source.scrollTop - padding
    const bottom = scrollTop + this.source.clientHeight
    const numbers = document.createDocumentFragment()

    // Locate the first visible logical line without walking the entire document on scroll.
    let low = 0
    let high = this.starts.length
    while (low < high) {
      const middle = (low + high) >>> 1
      if (this.layout.topAt(this.starts[middle]!) < scrollTop) low = middle + 1
      else high = middle
    }
    this.firstVisible = Math.max(0, low - 1)
    for (let index = this.firstVisible; index < this.starts.length; index += 1) {
      const offset = this.starts[index]!
      const top = this.layout.topAt(offset)
      if (top >= bottom) break
      const number = document.createElement('span')
      number.textContent = String(index + 1)
      number.style.top = `${top - scrollTop}px`
      numbers.append(number)
    }
    this.gutter.replaceChildren(numbers)
    this.active = null
  }

  private updateActive(): void {
    const { selectionDirection, selectionStart, selectionEnd } = this.source
    const head = selectionDirection === 'backward' ? selectionStart : selectionEnd
    let low = 0
    let high = this.starts.length
    while (low < high) {
      const middle = (low + high) >>> 1
      if (this.starts[middle]! <= head) low = middle + 1
      else high = middle
    }
    const active = this.gutter.children.item(low - 1 - this.firstVisible)
    if (active === this.active) return
    this.active?.classList.remove('is-active')
    active?.classList.add('is-active')
    this.active = active
  }

  destroy(): void {
    if (this.frame) cancelAnimationFrame(this.frame)
  }
}
