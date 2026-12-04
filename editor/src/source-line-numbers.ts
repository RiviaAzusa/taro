import type { SourceLayout } from './source-layout.ts'

export class SourceLineNumbers {
  private frame = 0
  private value: string | null = null
  private starts: number[] = []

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
    if (this.frame || this.gutter.hidden) return
    this.frame = requestAnimationFrame(() => {
      this.frame = 0
      if (!this.gutter.hidden) this.render()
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
    const { selectionStart, selectionEnd, selectionDirection, scrollTop, clientHeight } = this.source
    const head = selectionDirection === 'backward' ? selectionStart : selectionEnd
    const bottom = scrollTop + clientHeight
    const numbers = document.createDocumentFragment()

    // Locate the first visible logical line without walking the entire document on scroll.
    let low = 0
    let high = this.starts.length
    while (low < high) {
      const middle = (low + high) >>> 1
      if (this.layout.topAt(this.starts[middle]!) < scrollTop) low = middle + 1
      else high = middle
    }
    for (let index = Math.max(0, low - 1); index < this.starts.length; index += 1) {
      const offset = this.starts[index]!
      const top = this.layout.topAt(offset)
      if (top >= bottom) break
      const number = document.createElement('span')
      number.textContent = String(index + 1)
      number.style.top = `${top - scrollTop}px`
      number.classList.toggle('is-active', offset <= head && head < (this.starts[index + 1] ?? Infinity))
      numbers.append(number)
    }
    this.gutter.replaceChildren(numbers)
  }

  destroy(): void {
    if (this.frame) cancelAnimationFrame(this.frame)
  }
}
