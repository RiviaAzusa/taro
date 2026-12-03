import { afterEach, describe, expect, it, vi } from 'vitest'
import { mermaidFence } from '../src/mermaid/fence.ts'
import { usesBeautifiedLayout } from '../src/mermaid/render.ts'
import { diagramPalette } from '../src/mermaid/theme.ts'
import { appendToLastTextblock, controllerFixture } from './helpers.ts'

afterEach(() => {
  delete window.__taroMermaid
})

describe('Mermaid fences', () => {
  it('preserves the info string, delimiter, whitespace and CRLF on replacement', () => {
    const raw = '  ~~~~ Mermaid custom\r\n  graph LR\r\n    A --> B\r\n  ~~~~~ \t'
    const fence = mermaidFence(raw)!
    expect(fence.source).toBe('graph LR\n  A --> B')
    expect(fence.replaceSource(fence.source)).toBe(raw)
    expect(fence.replaceSource('graph TD\n  A --> C')).toBe(raw.replace('LR', 'TD').replace('B', 'C'))
    expect(mermaidFence('```math\nB\n```')).toBeNull()
    expect(mermaidFence('$$\nx\n$$')).toBeNull()
  })

  it('extends both fences when edited source contains a matching closing run', () => {
    const fence = mermaidFence('````mermaid\ngraph LR\n````')!
    const source = 'graph LR\n`````\nA --> B'
    const next = fence.replaceSource(source)
    expect(next).toBe('``````mermaid\n' + source + '\n``````')
    expect(mermaidFence(next)?.source).toBe(source)
  })

  it('renders a nested four-backtick fence without changing CRLF or the math blocks', async () => {
    const render = vi.fn(async () => '<svg xmlns="http://www.w3.org/2000/svg"><text>diagram</text></svg>')
    window.__taroMermaid = { render }
    const markdown = [
      '> - ````mermaid',
      '>   graph LR',
      '>     A --> B',
      '>   ````',
      '',
      '```math',
      'x = 2',
      '```',
      '',
      '$$',
      'y = 3',
      '$$',
      '',
      'Ending paragraph.',
      '',
    ].join('\r\n')
    const { editor, controller, events } = controllerFixture(markdown)
    await vi.waitFor(() => expect(editor.querySelector('.mermaid-preview svg')).not.toBeNull())
    expect(render).toHaveBeenCalledExactlyOnceWith('graph LR\n  A --> B', expect.any(HTMLElement), expect.any(AbortSignal))
    expect(editor.querySelectorAll('pre[data-code-language*="math"]:not([hidden])')).toHaveLength(2)
    expect(controller.getMarkdown()).toBe(markdown)
    expect(controller.getState().dirty).toBe(false)
    expect(events.map(event => event.type)).not.toContain('contentChanged')

    appendToLastTextblock(controller, ' Edited.')
    expect(controller.getMarkdown()).toBe(markdown.replace('Ending paragraph.', 'Ending paragraph. Edited.'))
  })

  it('replaces only the edited block and undoes the replacement in one step', () => {
    window.__taroMermaid = { render: async () => '<svg></svg>' }
    const markdown = 'Before\r\n\r\n~~~~mermaid\r\ngraph LR\r\nA --> B\r\n~~~~\r\n\r\nAfter\r\n'
    const { editor, controller } = controllerFixture(markdown)
    editor.querySelector<HTMLButtonElement>('.mermaid-edit')!.click()
    const input = editor.querySelector('textarea')!
    expect(input.value).toBe('graph LR\nA --> B')
    input.value = 'graph LR\nA --> C'
    editor.querySelector<HTMLButtonElement>('.mermaid-actions button:last-child')!.click()
    expect(controller.getMarkdown()).toBe(markdown.replace('A --> B', 'A --> C'))
    expect(controller.getState().dirty).toBe(true)
    expect(controller.execCommand('undo')).toBe(true)
    expect(controller.getMarkdown()).toBe(markdown)
    expect(controller.getState().dirty).toBe(false)
  })

  it('Mermaid 源码框有焦点时格式命令不会修改正文或移走焦点', () => {
    window.__taroMermaid = { render: async () => '<svg></svg>' }
    const markdown = '# Before\n\n```mermaid\ngraph LR\nA --> B\n```'
    const { editor, controller } = controllerFixture(markdown)
    editor.querySelector<HTMLButtonElement>('.mermaid-edit')!.click()
    const input = editor.querySelector('textarea[data-mermaid-source]')!
    expect(document.activeElement).toBe(input)

    expect(controller.execCommand('heading', { level: 0 })).toBe(false)
    expect(controller.execCommand('horizontalRule')).toBe(false)
    expect(controller.getMarkdown()).toBe(markdown)
    expect(document.activeElement).toBe(input)
  })

  it('keeps a Mermaid fence directly after list item text when editing elsewhere', () => {
    window.__taroMermaid = { render: async () => '<svg></svg>' }
    const markdown = '- Diagram\r\n  ```mermaid\r\n  graph LR\r\n  ```\r\n\r\nTail.\r\n'
    const { controller } = controllerFixture(markdown)

    appendToLastTextblock(controller, ' Edited.')
    expect(controller.getMarkdown()).toBe(markdown.replace('Tail.', 'Tail. Edited.'))
  })
})

describe('Mermaid presentation', () => {
  it.each([
    ['%% comment\nflowchart LR\nA --> B', true],
    ['---\ntitle: Example\n---\ngraph TD\nA --> B', true],
    ['%%{init: {"layout":"beautified-flowchart"}}%%\nsequenceDiagram\nA->>B: Hi', false],
    ['classDiagram\nA <|-- B', false],
    ['erDiagram\nA ||--o{ B : has', false],
    ['stateDiagram-v2\n[*] --> A', false],
    ['gantt\ntitle Schedule', false],
    ['pie\n"A": 1', false],
  ])('routes %s', (source, beautified) => {
    expect(usesBeautifiedLayout(source)).toBe(beautified)
  })

  it('derives line contrast and surfaces from light, dark and custom theme tokens', () => {
    expect(diagramPalette([248, 244, 235], [36, 32, 26], [241, 236, 224], [105, 98, 86], [226, 221, 209], [217, 211, 197])).toMatchObject({
      canvas: '#f8f4eb',
      text: '#24201a',
      surface: '#f1ece0',
      line: '#706c65',
      cluster: '#f4f0e5',
      clusterBorder: '#ded9cc',
      clusterText: '#696256',
      grid: '#e2ddd1',
    })
    const dark = diagramPalette([28, 28, 28], [230, 230, 230], [38, 38, 38], [158, 158, 158], [59, 59, 59], [50, 50, 50])
    expect(dark.line).toBe('#9d9d9d')
    expect(dark.surface).toBe('#262626')
    expect(new Set(dark.categories).size).toBe(12)
  })
})
