import { vi } from 'vitest'

if (!globalThis.requestAnimationFrame) {
  vi.stubGlobal('requestAnimationFrame', (callback: FrameRequestCallback) => (
    setTimeout(() => callback(performance.now()), 0) as unknown as number
  ))
  vi.stubGlobal('cancelAnimationFrame', (handle: number) => clearTimeout(handle))
}

if (!HTMLElement.prototype.scrollIntoView) {
  HTMLElement.prototype.scrollIntoView = vi.fn()
}

if (!Range.prototype.getClientRects) {
  Range.prototype.getClientRects = () => ({
    length: 0,
    item: () => null,
    [Symbol.iterator]: [][Symbol.iterator],
  }) as DOMRectList
}

if (!Range.prototype.getBoundingClientRect) {
  Range.prototype.getBoundingClientRect = () => new DOMRect()
}
