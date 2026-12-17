import { expect, it, vi } from 'vitest'
import { SourceLayout } from '../src/source-layout.ts'
import { SourceLineNumbers } from '../src/source-line-numbers.ts'

it('光标跨行只移动高亮，保留可见行号 DOM 和软换行几何', async () => {
  const source = document.createElement('textarea')
  const gutter = document.createElement('div')
  gutter.hidden = true
  source.value = '很长的软换行文本\n第二行\n第三行'
  Object.defineProperty(source, 'clientHeight', { value: 200 })
  const layout = new SourceLayout(source)
  const topAt = vi.spyOn(layout, 'topAt').mockImplementation(offset => offset === 0 ? 0 : 52 + offset)
  const numbers = new SourceLineNumbers(source, gutter, layout)
  try {
    source.setSelectionRange(0, 0)
    numbers.setVisible(true)
    await vi.waitFor(() => expect(gutter.querySelector('.is-active')?.textContent).toBe('1'))
    const original = [...gutter.children]
    topAt.mockClear()

    const second = source.value.indexOf('\n') + 1
    source.setSelectionRange(second, source.value.length, 'backward')
    numbers.scheduleSelection()
    await vi.waitFor(() => expect(gutter.querySelector('.is-active')?.textContent).toBe('2'))
    expect(topAt).not.toHaveBeenCalled()
    original.forEach((node, index) => expect(gutter.children[index]).toBe(node))
  } finally {
    numbers.destroy()
    layout.destroy()
  }
})
