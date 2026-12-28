import { afterEach, describe, expect, it, vi } from 'vitest'
import { TextSelection } from '@tiptap/pm/state'
import type { NativeEvent } from '../src/bridge/protocol.ts'
import { findSlashMatch, formatSlashDate, slashMenuItems } from '../src/slash.ts'
import { controllerFixture } from './helpers.ts'

const fixed = new Date(2024, 4, 6, 9, 8, 7, 65)
type Fixture = ReturnType<typeof controllerFixture>
type SlashUpdateEvent = Extract<NativeEvent, { type: 'slashMenuUpdated' }>

afterEach(() => {
  vi.useRealTimers()
})

function latestMenu(events: NativeEvent[]): SlashUpdateEvent['payload'] | undefined {
  return events.filter((event): event is SlashUpdateEvent => event.type === 'slashMenuUpdated').at(-1)?.payload
}

function activeMenu(events: NativeEvent[]) {
  const menu = latestMenu(events)
  if (!menu?.active) throw new Error('Expected an active slash menu')
  return menu
}

function pressMenuKey(
  { controller, events }: Fixture,
  key: 'ArrowUp' | 'ArrowDown' | 'ArrowLeft' | 'ArrowRight' | 'Enter' | 'Tab' | 'Escape',
  itemId?: string,
): boolean {
  const { view } = controller.editor
  const handled = view.someProp('handleKeyDown', handler => handler(
    view,
    new KeyboardEvent('keydown', { key, bubbles: true, cancelable: true }),
  )) ?? false
  if (key === 'Enter' || key === 'Tab') {
    const menu = latestMenu(events)
    if (menu?.active) {
      const item = menu.items.find(item => item.id === itemId) ?? menu.items[0]!
      controller.executeSlashItem({
        docVersion: menu.docVersion,
        contentRevision: menu.contentRevision,
        from: menu.from,
        to: menu.to,
        itemId: item.id,
        format: item.format,
      })
    }
  }
  return handled
}

function insertAtCaret(controller: Fixture['controller'], text: string) {
  const { view } = controller.editor
  const pos = view.state.selection.from
  const tr = view.state.tr.insertText(text, pos)
  tr.setSelection(TextSelection.create(tr.doc, pos + text.length))
  view.dispatch(tr)
}

function selectTextEnd(controller: Fixture['controller'], needle: string) {
  const { state } = controller.editor
  let found = -1
  state.doc.descendants((node, pos) => {
    if (found >= 0 || !node.isText || !node.text?.includes(needle)) return
    found = pos + node.text.indexOf(needle) + needle.length
  })
  if (found < 0) throw new Error(`Missing ${needle}`)
  controller.editor.view.dispatch(state.tr.setSelection(TextSelection.create(state.doc, found)))
}

describe('slash catalog, formatting and filtering', () => {
  it('formats local time with tokens and literals', () => {
    expect(formatSlashDate(fixed, 'yyyy-MM-dd HH:mm:ss.SSS')).toBe('2024-05-06 09:08:07.065')
    expect(formatSlashDate(fixed, 'yy/M/d hh:mm a')).toBe('24/5/6 09:08 AM')
    expect(formatSlashDate(fixed, 'yyyy年MM月dd日 HH:mm')).toBe('2024年05月06日 09:08')
    expect(formatSlashDate(fixed, "'date:' EEE MMM")).toBe('date: Mon May')
  })

  it('lists all four groups in product order with snippets after date and time', () => {
    const items = slashMenuItems('/', {
      snippets: [{ name: 'sig', text: 'First line\nSecond line' }],
    }, fixed)
    expect(items.map(item => item.id)).toEqual([
      'date', 'time', 'snippet:sig',
      'table', 'code', 'math', 'mermaid', 'hr', 'quote', 'task', 'bullet', 'number', 'file',
      'h1', 'h2', 'h3', 'h4', 'h5', 'h6',
    ])
    expect(items.find(item => item.id === 'snippet:sig')).toMatchObject({
      section: 'snippets', snippetName: 'sig', preview: 'First line',
    })
    expect(items.find(item => item.id === 'date')?.preview).toBe('2024-05-06')
    expect(items.find(item => item.id === 'time')?.preview).toBe('09:08')
    expect(items.find(item => item.id === 'mermaid')?.preview).toBe('/mermaid')
  })

  it('keeps strict section order when one filter mixes snippets and multiple block matches', () => {
    const config = { snippets: [{ name: 'doc', text: 'Document' }, { name: 'custom', text: 'Custom' }] }
    expect(slashMenuItems('/d', config, fixed).map(item => item.id)).toEqual([
      'date', 'snippet:doc', 'code', 'mermaid', 'hr',
    ])
    expect(slashMenuItems('/d', config, fixed).map(item => item.section)).toEqual([
      'datetime', 'snippets', 'blocks', 'blocks', 'blocks',
    ])
    expect(slashMenuItems('/c', config, fixed).map(item => item.id)).toEqual([
      'snippet:custom', 'code', 'task',
    ])
  })

  it('reserves only built-in command names and formula for snippets', () => {
    const config = {
      snippets: [
        { name: 'list', text: 'List' },
        { name: 'block', text: 'Block' },
        { name: 'todo', text: 'Todo' },
        { name: '标题', text: 'Heading' },
        { name: 'formula', text: 'Formula' },
        { name: 'date', text: 'Date' },
      ],
    }
    expect(slashMenuItems('/list', config).map(item => item.id)).toEqual(['snippet:list'])
    expect(slashMenuItems('/block', config).map(item => item.id)).toEqual(['snippet:block', 'quote'])
    expect(slashMenuItems('/todo', config).map(item => item.id)).toEqual(['snippet:todo', 'task'])
    expect(slashMenuItems('/标题', config).map(item => item.id)).toEqual([
      'snippet:标题', 'h1', 'h2', 'h3', 'h4', 'h5', 'h6',
    ])
    expect(slashMenuItems('/formula', config).map(item => item.id)).toEqual(['math'])
    expect(slashMenuItems('/date', config).map(item => item.id)).toEqual(['date'])
  })

  it('matches commands, aliases, English and Chinese names case-insensitively', () => {
    expect(slashMenuItems('/FORMULA').map(item => item.id)).toEqual(['math'])
    expect(slashMenuItems('/divider').map(item => item.id)).toEqual(['hr'])
    expect(slashMenuItems('/blockquote').map(item => item.id)).toEqual(['quote'])
    expect(slashMenuItems('/todo').map(item => item.id)).toEqual(['task'])
    expect(slashMenuItems('/checklist').map(item => item.id)).toEqual(['task'])
    expect(slashMenuItems('/ul').map(item => item.id)).toEqual(['bullet'])
    expect(slashMenuItems('/ol').map(item => item.id)).toEqual(['number'])
    expect(slashMenuItems('/数学').map(item => item.id)).toEqual(['math'])
    expect(slashMenuItems('/日期').map(item => item.id)).toEqual(['date'])
    expect(slashMenuItems('/h3').map(item => item.id)).toEqual(['h3'])
  })

  it('keeps only the date or time row for inline formats, including slashes in the format', () => {
    expect(slashMenuItems('/date:yyyy/MM/dd', {}, fixed)).toEqual([
      expect.objectContaining({ id: 'date', preview: '2024/05/06', format: 'yyyy/MM/dd' }),
    ])
    expect(slashMenuItems('/time:HH:mm:ss', {}, fixed)).toEqual([
      expect.objectContaining({ id: 'time', preview: '09:08:07', format: 'HH:mm:ss' }),
    ])
    expect(slashMenuItems('/table:yyyy')).toEqual([])
    expect(slashMenuItems('/unknown')).toEqual([])
    expect(slashMenuItems('/time extra')).toEqual([])
  })

  it('retains source-mode exact matching and inline formats containing spaces', () => {
    expect(findSlashMatch('/time')).toMatchObject({ start: 0, name: 'time' })
    expect(findSlashMatch('meet /date:yyyy/MM/dd HH:mm')).toMatchObject({
      start: 5, name: 'date', format: 'yyyy/MM/dd HH:mm',
    })
    expect(findSlashMatch('foo/time')).toBeNull()
  })
})

describe('rich native slash menu', () => {
  it('opens at any caret position and reports a caret rect and versioned range', () => {
    const fixture = controllerFixture('')
    insertAtCaret(fixture.controller, 'http/')
    const menu = activeMenu(fixture.events)
    expect(menu).toMatchObject({ docVersion: 1, from: 5, to: 6, query: '/' })
    expect(menu.items.length).toBeGreaterThan(10)
    expect(menu.rect.height).toBeGreaterThanOrEqual(0)
    expect(fixture.editor.querySelector('.taro-slash-hint')).toBeNull()

    insertAtCaret(fixture.controller, 'date')
    expect(activeMenu(fixture.events)).toMatchObject({ from: 5, to: 10, query: '/date' })
  })

  it('closes when filtering has no match and does not forward ordinary Enter', () => {
    const fixture = controllerFixture('')
    insertAtCaret(fixture.controller, '/d')
    expect(latestMenu(fixture.events)?.active).toBe(true)
    insertAtCaret(fixture.controller, 'xyz')
    expect(latestMenu(fixture.events)?.active).toBe(false)
    const count = fixture.events.length
    pressMenuKey(fixture, 'Enter')
    expect(fixture.events.slice(count).some(event => event.type === 'slashMenuKey')).toBe(false)
  })

  it('never opens in code blocks or inline code', () => {
    const code = controllerFixture('```\n```')
    const state = code.controller.editor.state
    const tr = state.tr.insertText('/time', 1)
    tr.setSelection(TextSelection.create(tr.doc, 6))
    code.controller.editor.view.dispatch(tr)
    expect(latestMenu(code.events)?.active).not.toBe(true)
    const count = code.events.length
    pressMenuKey(code, 'Enter')
    expect(code.events.slice(count).some(event => event.type === 'slashMenuKey')).toBe(false)
    expect(code.controller.editor.state.doc.textContent).toContain('/time')
    expect(code.controller.editor.state.doc.textContent).not.toContain('09:08')

    const inline = controllerFixture('`/time`')
    selectTextEnd(inline.controller, '/time')
    inline.controller.editor.view.dispatch(inline.controller.editor.state.tr.setMeta('refreshSlash', true))
    expect(latestMenu(inline.events)?.active).not.toBe(true)
  })

  it('dismisses with Escape without reopening while typing, and rearms after caret movement', () => {
    const fixture = controllerFixture('')
    insertAtCaret(fixture.controller, '/ti')
    expect(pressMenuKey(fixture, 'Escape')).toBe(true)
    expect(latestMenu(fixture.events)?.active).toBe(false)
    expect(fixture.controller.editor.state.doc.textContent).toBe('/ti')
    insertAtCaret(fixture.controller, 'm')
    expect(latestMenu(fixture.events)?.active).toBe(false)
    insertAtCaret(fixture.controller, 'x')
    expect(latestMenu(fixture.events)?.active).toBe(false)
    const { view } = fixture.controller.editor
    const end = view.state.selection.head
    view.dispatch(view.state.tr.delete(end - 1, end))
    expect(latestMenu(fixture.events)?.active).toBe(false)

    view.dispatch(view.state.tr.setSelection(TextSelection.create(view.state.doc, 3)))
    expect(latestMenu(fixture.events)?.active).toBe(true)
  })

  it('closes on scroll, composition and non-editing modes', () => {
    const fixture = controllerFixture('')
    insertAtCaret(fixture.controller, '/time')
    window.dispatchEvent(new Event('scroll'))
    expect(latestMenu(fixture.events)?.active).toBe(false)

    fixture.controller.editor.commands.setTextSelection(5)
    expect(latestMenu(fixture.events)?.active).toBe(true)
    fixture.editor.dispatchEvent(new CompositionEvent('compositionstart', { bubbles: true }))
    expect(latestMenu(fixture.events)?.active).toBe(false)
    fixture.editor.dispatchEvent(new CompositionEvent('compositionend', { bubbles: true, data: '' }))

    fixture.controller.setMode('readonly')
    expect(latestMenu(fixture.events)?.active).toBe(false)
    fixture.controller.setMode('source')
    expect(latestMenu(fixture.events)?.active).toBe(false)
  })

  it('clears the session and stops forwarding keys after a readonly round trip', () => {
    const fixture = controllerFixture('')
    insertAtCaret(fixture.controller, '/ti')
    expect(latestMenu(fixture.events)?.active).toBe(true)
    fixture.controller.setMode('readonly')
    expect(latestMenu(fixture.events)?.active).toBe(false)
    fixture.controller.setMode('wysiwyg')
    expect(latestMenu(fixture.events)?.active).toBe(false)
    const count = fixture.events.length
    pressMenuKey(fixture, 'ArrowDown')
    pressMenuKey(fixture, 'Enter')
    expect(fixture.events.slice(count).some(event => event.type === 'slashMenuKey')).toBe(false)
  })

  it('does not reopen an old query after an unchanged source round trip', () => {
    const fixture = controllerFixture('')
    insertAtCaret(fixture.controller, '/ti')
    expect(latestMenu(fixture.events)?.active).toBe(true)
    fixture.controller.setMode('source')
    expect(latestMenu(fixture.events)?.active).toBe(false)
    fixture.controller.setMode('wysiwyg')
    expect(latestMenu(fixture.events)?.active).toBe(false)
    expect(fixture.events.filter(event => event.type === 'slashMenuUpdated' && event.payload.active)).toHaveLength(1)
    const count = fixture.events.length
    pressMenuKey(fixture, 'ArrowDown')
    expect(fixture.events.slice(count).some(event => event.type === 'slashMenuKey')).toBe(false)
  })

  it('forwards arrows and confirmation without stealing modified or IME keys', () => {
    const fixture = controllerFixture('')
    insertAtCaret(fixture.controller, '/')
    for (const key of ['ArrowUp', 'ArrowDown', 'ArrowLeft', 'ArrowRight'] as const) {
      expect(pressMenuKey(fixture, key)).toBe(true)
    }
    const keys = fixture.events.filter(event => event.type === 'slashMenuKey')
    expect(keys.map(event => event.type === 'slashMenuKey' ? event.payload.key : '')).toEqual([
      'up', 'down', 'left', 'right',
    ])
    const { view } = fixture.controller.editor
    const composing = new KeyboardEvent('keydown', { key: 'Enter', isComposing: true, cancelable: true })
    const beforeComposing = fixture.events.length
    view.someProp('handleKeyDown', handler => handler(view, composing))
    expect(fixture.events.slice(beforeComposing).some(event => event.type === 'slashMenuKey')).toBe(false)
    const count = fixture.events.length
    view.someProp('handleKeyDown', handler => handler(view,
      new KeyboardEvent('keydown', { key: 'Enter', shiftKey: true, cancelable: true })))
    expect(fixture.events.slice(count).some(event => event.type === 'slashMenuKey')).toBe(false)
  })

  it('inserts live date/time and snippets with strict execution guards and one-step undo', () => {
    vi.useFakeTimers()
    vi.setSystemTime(fixed)
    const fixture = controllerFixture('')
    fixture.controller.setSlashConfig({
      dateFormat: 'yyyy年MM月dd日',
      snippets: [{ name: 'sig', text: '— Azusa' }],
    })
    insertAtCaret(fixture.controller, '/date:yyyy/MM/dd')
    expect(activeMenu(fixture.events).items[0]?.preview).toBe('2024/05/06')
    expect(pressMenuKey(fixture, 'Enter')).toBe(true)
    expect(fixture.editor.textContent).toBe('2024/05/06')
    expect(fixture.controller.execCommand('undo')).toBe(true)
    expect(fixture.controller.editor.state.doc.textContent).toBe('/date:yyyy/MM/dd')
    expect(fixture.controller.execCommand('redo')).toBe(true)
    expect(fixture.editor.textContent).toBe('2024/05/06')

    const snippet = controllerFixture('')
    snippet.controller.setSlashConfig({ snippets: [{ name: 'sig', text: '— Azusa' }] })
    insertAtCaret(snippet.controller, '/sig')
    const menu = activeMenu(snippet.events)
    const stale = {
      docVersion: menu.docVersion,
      contentRevision: menu.contentRevision + 1,
      from: menu.from,
      to: menu.to,
      itemId: 'snippet:sig',
    }
    expect(snippet.controller.executeSlashItem(stale)).toBe(false)
    pressMenuKey(snippet, 'Tab')
    expect(snippet.controller.getMarkdown()).toBe('— Azusa')
  })

  it('inserts table, code, math, Mermaid and horizontal rule blocks', () => {
    const table = controllerFixture('')
    insertAtCaret(table.controller, '/table')
    pressMenuKey(table, 'Enter')
    expect(table.editor.querySelectorAll('tr')).toHaveLength(2)
    expect(table.controller.getMarkdown()).toContain('| --- | --- |')

    const code = controllerFixture('')
    insertAtCaret(code.controller, '/code')
    pressMenuKey(code, 'Enter')
    expect(code.editor.querySelector('pre code')).not.toBeNull()

    const math = controllerFixture('')
    insertAtCaret(math.controller, '/math')
    pressMenuKey(math, 'Enter')
    expect(math.controller.getMarkdown()).toContain('$$\n\n$$')

    const mermaid = controllerFixture('')
    insertAtCaret(mermaid.controller, '/mermaid')
    pressMenuKey(mermaid, 'Enter')
    expect(mermaid.controller.editor.state.doc.firstChild?.type.name).toBe('mermaidOrMathFence')
    expect(mermaid.controller.getMarkdown()).toBe('```mermaid\n\n```')

    const hr = controllerFixture('')
    insertAtCaret(hr.controller, '/hr')
    pressMenuKey(hr, 'Enter')
    expect(hr.controller.getMarkdown()).toBe('---')
  })

  it('replaces an empty paragraph but inserts below a non-empty paragraph', () => {
    const fixture = controllerFixture('Before  after')
    const { view } = fixture.controller.editor
    view.dispatch(view.state.tr.setSelection(TextSelection.create(view.state.doc, 8)))
    insertAtCaret(fixture.controller, '/table')
    pressMenuKey(fixture, 'Enter')
    expect(fixture.controller.editor.state.doc.firstChild?.type.name).toBe('paragraph')
    expect(fixture.controller.editor.state.doc.firstChild?.textContent).toBe('Before  after')
    expect(fixture.controller.editor.state.doc.child(1).type.name).toBe('table')
    expect(fixture.controller.getMarkdown()).not.toContain('/table')
  })

  it('turns the current paragraph into headings, quote and all list types', () => {
    for (const level of [1, 2, 3, 4, 5, 6] as const) {
      const fixture = controllerFixture('')
      insertAtCaret(fixture.controller, `/h${level}`)
      pressMenuKey(fixture, 'Enter')
      expect(fixture.controller.editor.state.doc.firstChild).toMatchObject({
        type: { name: 'heading' }, attrs: { level },
      })
    }

    for (const [command, node] of [['quote', 'blockquote'], ['task', 'taskList'],
      ['bullet', 'bulletList'], ['number', 'orderedList']] as const) {
      const fixture = controllerFixture('')
      insertAtCaret(fixture.controller, `/${command}`)
      pressMenuKey(fixture, 'Enter')
      expect(fixture.controller.editor.state.doc.firstChild?.type.name).toBe(node)
    }

    const sentence = controllerFixture('Before  after')
    const { view } = sentence.controller.editor
    view.dispatch(view.state.tr.setSelection(TextSelection.create(view.state.doc, 8)))
    insertAtCaret(sentence.controller, '/h2')
    pressMenuKey(sentence, 'Enter')
    expect(sentence.controller.editor.state.doc.firstChild).toMatchObject({
      type: { name: 'heading' }, attrs: { level: 2 },
    })
    expect(sentence.controller.editor.state.doc.textContent).toBe('Before  after')
    expect(sentence.controller.execCommand('undo')).toBe(true)
    expect(sentence.controller.editor.state.doc.textContent).toBe('Before /h2 after')
  })

  it('still inserts inline text in table cells', () => {
    vi.useFakeTimers()
    vi.setSystemTime(fixed)
    const fixture = controllerFixture('| A | B |\n| --- | --- |\n| /time | d |')
    selectTextEnd(fixture.controller, '/time')
    fixture.controller.editor.view.dispatch(fixture.controller.editor.state.tr.setMeta('refreshSlash', true))
    pressMenuKey(fixture, 'Enter')
    expect(fixture.editor.querySelectorAll('td')[0]?.textContent).toBe('09:08')
  })
})

describe('source slash insertion', () => {
  function pressSourceEnter(source: HTMLTextAreaElement) {
    const event = new KeyboardEvent('keydown', { key: 'Enter', bubbles: true, cancelable: true })
    source.dispatchEvent(event)
    return event.defaultPrevented
  }

  it('inserts time/date/custom text and keeps unknown Enter normal', () => {
    vi.useFakeTimers()
    vi.setSystemTime(fixed)
    const { controller, source } = controllerFixture('', { mode: 'source' })
    controller.setSlashConfig({ timeFormat: 'HH:mm:ss', snippets: [{ name: 'sig', text: 'Taro' }] })
    source.value = '/time'
    source.setSelectionRange(5, 5)
    expect(pressSourceEnter(source)).toBe(true)
    expect(source.value).toBe('09:08:07')
    expect(controller.getMarkdown()).toBe('09:08:07')

    source.value = '/date:yy/MM/dd'
    source.setSelectionRange(14, 14)
    expect(pressSourceEnter(source)).toBe(true)
    expect(source.value).toBe('24/05/06')

    source.value = '/sig'
    source.setSelectionRange(4, 4)
    expect(pressSourceEnter(source)).toBe(true)
    expect(source.value).toBe('Taro')

    source.value = '/unknown'
    source.setSelectionRange(8, 8)
    expect(pressSourceEnter(source)).toBe(false)
    expect(source.value).toBe('/unknown')
  })

  it('undoes and redoes source slash insertion through history input events', () => {
    vi.useFakeTimers()
    vi.setSystemTime(fixed)
    const { controller, source } = controllerFixture('', { mode: 'source' })
    source.value = '/date'
    source.setSelectionRange(5, 5)
    expect(pressSourceEnter(source)).toBe(true)
    expect(source.value).toBe('2024-05-06')
    const undo = new InputEvent('beforeinput', { bubbles: true, cancelable: true, inputType: 'historyUndo' })
    source.dispatchEvent(undo)
    expect(undo.defaultPrevented).toBe(true)
    expect(source.value).toBe('/date')
    expect(controller.getMarkdown()).toBe('/date')
    const redo = new InputEvent('beforeinput', { bubbles: true, cancelable: true, inputType: 'historyRedo' })
    source.dispatchEvent(redo)
    expect(redo.defaultPrevented).toBe(true)
    expect(source.value).toBe('2024-05-06')
    expect(controller.getMarkdown()).toBe('2024-05-06')
  })

  it('inserts block templates in source and skips composition/IME without native menu events', () => {
    const fixture = controllerFixture('', { mode: 'source' })
    const { controller, source } = fixture
    source.value = '/table'
    source.setSelectionRange(6, 6)
    expect(pressSourceEnter(source)).toBe(true)
    expect(source.value).toContain('| Column 1 | Column 2 |')
    expect(source.value).toContain('| --- | --- |')

    source.value = '/code'
    source.setSelectionRange(5, 5)
    expect(pressSourceEnter(source)).toBe(true)
    expect(source.value).toBe('```\n\n```')
    expect(source.selectionStart).toBe(4)

    source.value = '/math'
    source.setSelectionRange(5, 5)
    expect(pressSourceEnter(source)).toBe(true)
    expect(source.value).toBe('$$\n\n$$')
    expect(source.selectionStart).toBe(3)

    source.value = '/time'
    source.setSelectionRange(5, 5)
    source.dispatchEvent(new CompositionEvent('compositionstart', { bubbles: true }))
    expect(pressSourceEnter(source)).toBe(false)
    expect(source.value).toBe('/time')
    expect(fixture.events.some(event => event.type === 'slashMenuUpdated' && event.payload.active)).toBe(false)
  })
})
