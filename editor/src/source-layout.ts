const textLayoutProperties = [
  'direction', 'font-family', 'font-size', 'font-style', 'font-weight', 'font-stretch',
  'font-kerning', 'font-feature-settings', 'font-variant', 'line-height', 'letter-spacing',
  'word-spacing', 'text-indent', 'text-align', 'tab-size', 'white-space', 'overflow-wrap',
  'word-break',
]

export class SourceLayout {
  private mirror: HTMLDivElement | null = null
  private value: string | null = null
  private width = 0
  private origin = 0
  private scale = 1
  private tops = new Map<number, number>()

  constructor(private readonly source: HTMLTextAreaElement) {}

  invalidate(): void {
    this.value = null
  }

  topAt(offset: number): number {
    const source = this.source
    offset = Math.min(offset, source.value.length)
    const width = source.clientWidth
    const range = source.ownerDocument.createRange()
    if (!width || !range.getClientRects) {
      const lineHeight = Number.parseFloat(getComputedStyle(source).lineHeight) || 24
      return (source.value.slice(0, offset).split('\n').length - 1) * lineHeight
    }

    if (this.value !== source.value || this.width !== width) {
      const mirror = this.mirror ??= source.ownerDocument.createElement('div')
      const style = getComputedStyle(source)
      mirror.style.cssText = 'position: fixed; inset: 0 auto auto 0; visibility: hidden; pointer-events: none;'
      // Keep fractional widths at zoom levels where clientWidth rounds.
      const textWidth = Number.parseFloat(style.width) - (source.offsetWidth - width)
      mirror.style.width = `${textWidth}px`
      for (const property of textLayoutProperties) {
        mirror.style.setProperty(property, style.getPropertyValue(property))
      }
      // The sentinel gives the final empty line a measurable text box.
      mirror.textContent = source.value + '\u200b'
      if (!mirror.isConnected) source.after(mirror)
      this.value = source.value
      this.width = width
      this.scale = mirror.getBoundingClientRect().width / textWidth
      this.origin = this.measure(range, 0)
      this.tops.clear()
    }

    const cached = this.tops.get(offset)
    if (cached !== undefined) return cached
    const top = (this.measure(range, offset) - this.origin) / this.scale
    this.tops.set(offset, top)
    return top
  }

  caretRect(offset: number) {
    this.topAt(offset)
    const text = this.mirror?.firstChild
    if (!text) return
    const range = document.createRange()
    range.setStart(text, offset)
    range.setEnd(text, offset + 1)
    const rect = range.getBoundingClientRect()
    const bounds = this.source.getBoundingClientRect()
    const style = getComputedStyle(this.source)
    return {
      x: bounds.left + (parseFloat(style.paddingLeft) - this.source.scrollLeft) * this.scale + rect.left,
      y: bounds.top + (parseFloat(style.paddingTop) - this.source.scrollTop) * this.scale + rect.top,
      width: 1, height: rect.height,
    }
  }

  caretAt(x: number, y: number) {
    const source = this.source
    const bounds = source.getBoundingClientRect()
    if (x < bounds.left || x > bounds.right || y < bounds.top || y > bounds.bottom) return null
    this.topAt(0)
    const mirror = this.mirror
    if (!mirror?.firstChild) return null
    const style = getComputedStyle(source)
    const dx = bounds.left + (parseFloat(style.paddingLeft) + source.clientLeft - source.scrollLeft) * this.scale
    const dy = bounds.top + (parseFloat(style.paddingTop) + source.clientTop - source.scrollTop) * this.scale
    const range = source.ownerDocument.createRange()
    const rectAt = (offset: number) => {
      range.setStart(mirror.firstChild!, offset)
      range.setEnd(mirror.firstChild!, offset + 1)
      return range.getBoundingClientRect()
    }
    const lineHeight = parseFloat(style.lineHeight) || 24
    const line = Math.max(0, Math.floor((y - dy) / this.scale / lineHeight))
    let low = this.offsetAtOrBelow(line * lineHeight - 0.5)
    let high = Math.max(low, this.offsetAtOrBelow((line + 1) * lineHeight - 0.5) - 1)
    if (this.topAt(source.value.length) < (line + 1) * lineHeight - 0.5) high = source.value.length
    while (low < high) {
      const mid = (low + high) >>> 1
      const rect = rectAt(mid)
      if (dx + rect.left + rect.width / 2 < x) low = mid + 1
      else high = mid
    }
    const rect = rectAt(low)
    return { offset: low, x: dx + rect.left, y: dy + rect.top, height: rect.height }
  }

  offsetAtOrBelow(top: number): number {
    let low = 0
    let high = this.source.value.length
    while (low < high) {
      const middle = (low + high) >>> 1
      if (this.topAt(middle) < top) low = middle + 1
      else high = middle
    }
    return low
  }

  private measure(range: Range, offset: number): number {
    const text = this.mirror!.firstChild!
    range.setStart(text, offset)
    range.setEnd(text, offset + 1)
    return range.getClientRects()[0]?.top ?? range.getBoundingClientRect().top
  }

  destroy(): void {
    this.mirror?.remove()
  }
}
