import { describe, expect, it, vi } from 'vitest'
import { appendToLastTextblock, controllerFixture } from './helpers.ts'

function imagePosition(controller: ReturnType<typeof controllerFixture>['controller']): number {
  let position = -1
  controller.editor.state.doc.descendants((node, pos) => {
    if (node.type.name === 'image') position = pos
  })
  return position
}

describe('image size', () => {
  it.each([
    ['alt|221', 'alt', 221, null, 'alt|221'],
    ['|10000', '', 10000, null, '|10000'],
    ['alt|221x140', 'alt', 221, 140, 'alt|221x140'],
    ['alt|1x10000', 'alt', 1, 10000, 'alt|1x10000'],
    ['alt|221X140', 'alt|221X140', null, null, 'alt|221X140'],
    ['alt|0', 'alt|0', null, null, String.raw`alt\|0`],
    ['alt|0221', 'alt|0221', null, null, String.raw`alt\|0221`],
    ['alt|221x10001', 'alt|221x10001', null, null, String.raw`alt\|221x10001`],
    ['a|b', 'a|b', null, null, 'a|b'],
    ['a|b|221', 'a|b', 221, null, String.raw`a\|b|221`],
    [String.raw`a\|221`, 'a|221', null, null, String.raw`a\|221`],
    [String.raw`a\|221x140`, 'a|221x140', null, null, String.raw`a\|221x140`],
    [String.raw`a\]b`, 'a]b', null, null, String.raw`a\]b`],
    [String.raw`a\\|221`, 'a\\', 221, null, String.raw`a\\|221`],
  ])('round-trips the label %s', (label, alt, width, height, savedLabel) => {
    const markdown = `![${label}](<img (1).png> "Title")\n\nBody`
    const { controller, editor } = controllerFixture(markdown)
    const pos = imagePosition(controller)
    const attrs = { alt, width, height, src: 'img (1).png', title: 'Title' }
    expect(controller.editor.state.doc.nodeAt(pos)?.attrs).toEqual(attrs)
    const image = editor.querySelector<HTMLImageElement>('.image-block > img')!
    expect(image.style.width).toBe(width === null ? '' : `${width}px`)
    expect(image.style.height).toBe(height === null ? '' : `${height}px`)
    expect(controller.getMarkdown()).toBe(markdown)

    appendToLastTextblock(controller, '!')
    const saved = `![${savedLabel}](<img (1).png> "Title")\n\nBody!`
    expect(controller.getMarkdown()).toBe(saved)
    controller.loadDocument({ markdown: saved, mode: 'wysiwyg', docVersion: 2 })
    expect(controller.editor.state.doc.nodeAt(pos)?.attrs).toEqual(attrs)
  })

  it('round-trips a sized image in a GFM table cell', () => {
    const markdown = String.raw`| Image |
| --- |
| ![a\|221x140](p.png) |` + '\n\nBody'
    const { controller } = controllerFixture(markdown)
    const pos = imagePosition(controller)
    expect(controller.editor.state.doc.nodeAt(pos)?.attrs).toMatchObject({ width: 221, height: 140 })
    appendToLastTextblock(controller, '!')
    const saved = controller.getMarkdown()
    expect(saved).toContain(String.raw`![a\|221x140](p.png)`)
    controller.loadDocument({ markdown: saved, mode: 'wysiwyg', docVersion: 2 })
    expect(controller.editor.state.doc.nodeAt(imagePosition(controller))?.attrs).toMatchObject({ width: 221, height: 140 })
  })

  it('preserves pristine source bytes across mode changes', () => {
    const markdown = '\uFEFF![a|b|221x140](./pic.png)\r\n\r\nBody\r\n'
    const { controller } = controllerFixture(markdown)
    controller.setMode('readonly')
    controller.setMode('source')
    controller.setMode('wysiwyg')
    expect(controller.getMarkdown()).toBe(markdown)
  })

  it('keeps valid sizes in the HTML clipboard representation', () => {
    const { controller } = controllerFixture('![a|221x140](p.png)')
    const html = controller.editor.getHTML()
    expect(html).toContain('width="221"')
    expect(html).toContain('height="140"')
    expect(controller.editor.commands.setContent(html)).toBe(true)
    expect(controller.editor.state.doc.nodeAt(imagePosition(controller))?.attrs).toMatchObject({ width: 221, height: 140 })
    controller.editor.commands.setContent('<p><img src="p.png" width="10px" height="0"></p>')
    expect(controller.editor.state.doc.nodeAt(imagePosition(controller))?.attrs).toMatchObject({ width: null, height: null })
  })

  it('guards precise input and updates the same DOM image, with one undo per change', () => {
    const markdown = '![a|221x140](p.png)\n\nBody'
    const { controller, editor, events } = controllerFixture(markdown)
    controller.setAssetBaseUrl('https://example.test/docs/')
    const pos = imagePosition(controller)
    const image = editor.querySelector<HTMLImageElement>('.image-block > img')!
    expect(image.getAttribute('srcset')).toBe('https://example.test/docs/p.png')
    events.length = 0
    for (const [version, position, width] of [
      [0, pos, 300], [1, -1, 300], [1, pos + 0.5, 300], [1, 0, 300],
      [1, pos, 0], [1, pos, 10001], [1, pos, NaN], [1, pos, 100.5],
    ] as const) expect(controller.setImageWidth(version, position, width)).toBe(false)
    expect(controller.setImageWidth(1, pos, 221)).toBe(true)
    expect(events.filter(event => event.type === 'contentChanged')).toHaveLength(0)
    expect(controller.getMarkdown()).toBe(markdown)

    expect(controller.setImageWidth(1, pos, 300)).toBe(true)
    expect(controller.getMarkdown()).toBe('![a|300](p.png)\n\nBody')
    expect(editor.querySelector('.image-block > img')).toBe(image)
    expect(image.getAttribute('srcset')).toBe('https://example.test/docs/p.png')
    expect(image.style.height).toBe('')
    expect(controller.setImageWidth(1, pos, null)).toBe(true)
    expect(controller.getMarkdown()).toBe('![a](p.png)\n\nBody')
    expect(controller.execCommand('undo')).toBe(true)
    expect(controller.getMarkdown()).toBe('![a|300](p.png)\n\nBody')
    expect(controller.execCommand('undo')).toBe(true)
    expect(controller.getMarkdown()).toBe(markdown)
    for (const mode of ['readonly', 'source'] as const) {
      controller.setMode(mode)
      expect(controller.setImageWidth(1, pos, 300)).toBe(false)
    }
  })

  it('converts a zoomed pointer delta and writes once on release', () => {
    const { controller, editor, events } = controllerFixture('![a|100](pic.png)')
    const workspace = document.createElement('div')
    workspace.className = 'workspace'
    const computed = getComputedStyle(workspace)
    Object.defineProperty(computed, 'zoom', { value: '1.5' })
    const getStyle = window.getComputedStyle.bind(window)
    const styleSpy = vi.spyOn(window, 'getComputedStyle').mockImplementation(element =>
      element === workspace ? computed : getStyle(element),
    )
    editor.append(workspace)
    workspace.append(controller.editor.view.dom)
    const image = editor.querySelector<HTMLImageElement>('.image-block > img')!
    vi.spyOn(image, 'getBoundingClientRect').mockReturnValue({ width: 150 } as DOMRect)
    Object.defineProperty(controller.editor.view.dom, 'clientWidth', { value: 600 })
    const handle = editor.querySelector('[data-corner="se"]')!
    Object.assign(handle, { setPointerCapture: vi.fn(), hasPointerCapture: () => true, releasePointerCapture: vi.fn() })
    const pointer = (type: string, clientX: number) => {
      const event = new MouseEvent(type, { bubbles: true, clientX })
      Object.defineProperty(event, 'pointerId', { value: 1 })
      handle.dispatchEvent(event)
    }
    events.length = 0
    pointer('pointerdown', 250)
    styleSpy.mockRestore()
    pointer('pointermove', 280)
    pointer('pointermove', 310)
    expect(image.style.width).toBe('140px')
    expect(controller.getMarkdown()).toBe('![a|100](pic.png)')
    expect(events.filter(event => event.type === 'contentChanged')).toHaveLength(0)
    pointer('pointerup', 310)
    expect(controller.getMarkdown()).toBe('![a|140](pic.png)')
    expect(events.filter(event => event.type === 'contentChanged')).toHaveLength(1)
  })
})
