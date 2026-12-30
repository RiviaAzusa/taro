import { NodeSelection } from '@tiptap/pm/state'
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
    const { editor, controller, events } = controllerFixture(markdown)
    editor.querySelector('.mermaid-block')!.dispatchEvent(new Event('taro-open-mermaid-source'))
    const event = events.find(event => event.type === 'mermaidEditClicked')!
    const { target, source } = event.payload
    expect(source).toBe('graph LR\nA --> B')
    expect(controller.applyAtNodeTarget(target, { kind: 'mermaid', source })).toBe(true)
    expect(controller.getMarkdown()).toBe(markdown)
    expect(controller.getState().dirty).toBe(false)
    expect(events.some(event => event.type === 'contentChanged')).toBe(false)
    expect(controller.execCommand('undo')).toBe(false)

    expect(controller.applyAtNodeTarget(target, { kind: 'mermaid', source: 'graph LR\nA --> C' })).toBe(true)
    expect(controller.getMarkdown()).toBe(markdown.replace('A --> B', 'A --> C'))
    expect(controller.getState().dirty).toBe(true)
    expect(controller.execCommand('undo')).toBe(true)
    expect(controller.getMarkdown()).toBe(markdown)
    expect(controller.getState().dirty).toBe(false)
  })

  it('guards Mermaid changes by document version, mode and node position', () => {
    window.__taroMermaid = { render: async () => '<svg></svg>' }
    const markdown = 'Before\n\n```mermaid\ngraph LR\nA --> B\n```\n\n```math\nx\n```'
    const { editor, controller, events } = controllerFixture(markdown, { docVersion: 7 })
    editor.querySelector('.mermaid-block')!.dispatchEvent(new Event('taro-open-mermaid-source'))
    const { target } = events.find(event => event.type === 'mermaidEditClicked')!.payload
    const { pos } = target
    const action = { kind: 'mermaid', source: 'graph LR\nA --> C' } as const
    expect(controller.applyAtNodeTarget({ ...target, docVersion: 6 }, action)).toBe(false)
    for (const invalid of [-1, 0, pos + 0.5, pos + 1, Infinity, 1000]) {
      expect(controller.applyAtNodeTarget({ ...target, pos: invalid }, action)).toBe(false)
    }
    for (const mode of ['readonly', 'source'] as const) {
      controller.setMode(mode)
      expect(controller.applyAtNodeTarget(target, action)).toBe(false)
      editor.querySelector('.mermaid-block')!.dispatchEvent(new Event('taro-open-mermaid-source'))
    }
    expect(controller.getMarkdown()).toBe(markdown)
    expect(controller.getState().dirty).toBe(false)
    expect(events.filter(event => event.type === 'mermaidEditClicked')).toHaveLength(1)
  })

  it('opens the localized menu and only edits via a menu action or selection shortcut', () => {
    window.__taroMermaid = { render: async () => '<svg></svg>' }
    const markdown = '> - ```mermaid\n>   graph LR\n>   A --> B\n>   ```'
    const { editor, controller, events } = controllerFixture(markdown, { docVersion: 9 })
    controller.setLanguage('en')
    const block = editor.querySelector('.mermaid-block')!
    const button = block.querySelector<HTMLButtonElement>('.mermaid-menu')!
    expect(button.textContent?.trim()).toBe('')
    expect(button.querySelector('svg')?.getAttribute('aria-hidden')).toBe('true')
    expect(button.title).toBe('More actions')
    expect(button.getAttribute('aria-label')).toBe('More actions')
    controller.setLanguage('zh-Hans')
    expect(button.title).toBe('更多操作')
    expect(button.getAttribute('aria-label')).toBe('更多操作')
    controller.setLanguage('en')

    button.click()
    block.querySelector('.mermaid-preview')!.dispatchEvent(new MouseEvent('dblclick', { bubbles: true }))
    expect(events.some(event => event.type === 'mermaidEditClicked')).toBe(false)
    const request = events.find(event => event.type === 'diagramAction')!
    expect(request.payload.expand).toBe(false)
    expect(controller.performNodeAction(request.payload.target, 'edit')).toBe(true)
    const { view } = controller.editor
    const pos = view.posAtDOM(block, 0)
    view.dispatch(view.state.tr.setSelection(NodeSelection.create(view.state.doc, pos)))
    const apple = /Mac|iP(hone|[oa]d)/.test(navigator.platform)
    const key = new KeyboardEvent('keydown', { key: 'Enter', metaKey: apple, ctrlKey: !apple, bubbles: true })
    view.dom.dispatchEvent(key)
    expect(events.filter(event => event.type === 'mermaidEditClicked')).toEqual(
      Array(2).fill({ type: 'mermaidEditClicked', payload: { docVersion: 9, target: { docVersion: 9, contentRevision: 0, pos, kind: 'mermaid' }, source: 'graph LR\nA --> B' } }),
    )
    expect(block.querySelector('.mermaid-source, textarea')).toBeNull()
    expect(controller.getMarkdown()).toBe(markdown)
    expect(controller.getState().dirty).toBe(false)
  })

  it('clears the previous diagram and disables copying when a new render fails', async () => {
    window.__taroMermaid = {
      render: async (source) => {
        if (source === 'invalid') throw new Error('Invalid diagram')
        return '<svg><text>previous diagram</text></svg>'
      },
    }
    const { editor, controller, events } = controllerFixture('```mermaid\ngraph LR\nA --> B\n```')
    const preview = editor.querySelector<HTMLElement>('.mermaid-preview')!
    const expand = editor.querySelector<HTMLButtonElement>('.mermaid-expand')!
    await vi.waitFor(() => expect(preview.querySelector('svg')).not.toBeNull())
    expect(expand.hidden).toBe(false)
    editor.querySelector('.mermaid-block')!.dispatchEvent(new Event('taro-open-mermaid-source'))
    const { target } = events.find(event => event.type === 'mermaidEditClicked')!.payload
    expect(controller.applyAtNodeTarget(target, { kind: 'mermaid', source: 'invalid' })).toBe(true)

    const error = editor.querySelector<HTMLElement>('.mermaid-error')!
    const fallback = editor.querySelector<HTMLElement>('.mermaid-block pre')!
    await vi.waitFor(() => expect(error.hidden).toBe(false))
    expect(error.textContent).toContain('Invalid diagram')
    expect(fallback.hidden).toBe(false)
    expect(fallback.textContent).toContain('invalid')
    expect(preview.hidden).toBe(true)
    expect(preview.querySelector('svg')).toBeNull()
    expect(expand.hidden).toBe(true)
    expect(controller.performNodeAction(target, 'copyDiagram')).toBe(false)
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
