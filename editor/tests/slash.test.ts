import { afterEach, describe, expect, it, vi } from 'vitest'
import { TextSelection } from '@tiptap/pm/state'
import { formatSlashDate, findSlashMatch, slashHint } from '../src/slash.ts'
import { controllerFixture } from './helpers.ts'

const fixed = new Date(2024, 4, 6, 9, 8, 7, 65)

afterEach(() => {
  vi.useRealTimers()
})

function pressEnter(controller: ReturnType<typeof controllerFixture>['controller']) {
  const { view } = controller.editor
  return view.someProp('handleKeyDown', handler => handler(
    view,
    new KeyboardEvent('keydown', { key: 'Enter', bubbles: true, cancelable: true }),
  )) ?? false
}

function insertAtCaret(controller: ReturnType<typeof controllerFixture>['controller'], text: string) {
  const { view } = controller.editor
  const pos = view.state.selection.from
  const tr = view.state.tr.insertText(text, pos)
  tr.setSelection(TextSelection.create(tr.doc, pos + text.length))
  view.dispatch(tr)
}

function selectTextEnd(controller: ReturnType<typeof controllerFixture>['controller'], needle: string) {
  const { state } = controller.editor
  let found = -1
  state.doc.descendants((node, pos) => {
    if (found >= 0 || !node.isText || !node.text?.includes(needle)) return
    found = pos + node.text.indexOf(needle) + needle.length
  })
  if (found < 0) throw new Error(`Missing ${needle}`)
  controller.editor.view.dispatch(state.tr.setSelection(TextSelection.create(state.doc, found)))
}

describe('slash date formatting and matching', () => {
  it('formats local time with yyyy/yy/MM/dd/HH/mm/ss tokens and literals', () => {
    expect(formatSlashDate(fixed, 'yyyy-MM-dd HH:mm:ss.SSS')).toBe('2024-05-06 09:08:07.065')
    expect(formatSlashDate(fixed, 'yy/M/d hh:mm a')).toBe('24/5/6 09:08 AM')
    expect(formatSlashDate(fixed, 'yyyy年MM月dd日 HH:mm')).toBe('2024年05月06日 09:08')
    expect(formatSlashDate(fixed, "'date:' EEE MMM")).toBe('date: Mon May')
  })

  it('matches commands only after a boundary and accepts inline formats', () => {
    expect(findSlashMatch('/time')).toMatchObject({ start: 0, name: 'time' })
    expect(findSlashMatch('meet /date:yyyy/MM/dd HH:mm')).toMatchObject({
      start: 5, name: 'date', format: 'yyyy/MM/dd HH:mm',
    })
    expect(findSlashMatch('foo/time')).toBeNull()
    expect(findSlashMatch('/time extra')).toBeNull()
    expect(findSlashMatch('/table:yyyy')).toBeNull()
  })

  it('offers inline completion hints for partial command names', () => {
    expect(slashHint('/ti')).toEqual({ start: 0, suffix: 'me' })
    expect(slashHint('/time')).toEqual({ start: 0, suffix: '↵' })
    expect(slashHint('/zz')).toBeNull()
    expect(slashHint('/')?.suffix).toContain('date')
    expect(slashHint('https://')).toBeNull()
  })
})

describe('rich slash insertion', () => {
  it('inserts local time/date with Enter, supports inline format and undo', () => {
    vi.useFakeTimers()
    vi.setSystemTime(fixed)
    const { controller, editor } = controllerFixture('')
    insertAtCaret(controller, '/time')
    expect(pressEnter(controller)).toBe(true)
    expect(editor.textContent).toBe('09:08')
    expect(controller.getState().dirty).toBe(true)
    expect(controller.execCommand('undo')).toBe(true)
    expect(controller.editor.state.doc.textContent).toBe('/time')
    expect(controller.execCommand('redo')).toBe(true)
    expect(controller.editor.state.doc.textContent).toBe('09:08')

    const second = controllerFixture('')
    insertAtCaret(second.controller, '/date:yyyy/MM/dd HH:mm:ss')
    expect(pressEnter(second.controller)).toBe(true)
    expect(second.editor.textContent).toBe('2024/05/06 09:08:07')
  })

  it('uses configured formats and custom text snippets', () => {
    vi.useFakeTimers()
    vi.setSystemTime(fixed)
    const { controller, editor } = controllerFixture('')
    controller.loadDocument({
      markdown: '',
      mode: 'wysiwyg',
      docVersion: 2,
      slashConfig: {
        dateFormat: 'yyyy年MM月dd日',
        timeFormat: 'HH:mm:ss',
        snippets: [{ name: 'sign', text: '— Azusa' }],
      },
    })
    insertAtCaret(controller, '/date')
    expect(pressEnter(controller)).toBe(true)
    expect(editor.textContent).toBe('2024年05月06日')

    const time = controllerFixture('')
    time.controller.setSlashConfig({ timeFormat: 'HH:mm:ss' })
    insertAtCaret(time.controller, '/time')
    expect(pressEnter(time.controller)).toBe(true)
    expect(time.editor.textContent).toBe('09:08:07')

    const snippet = controllerFixture('')
    snippet.controller.setSlashConfig({ snippets: [{ name: 'sign', text: '— Azusa' }] })
    insertAtCaret(snippet.controller, '/sign')
    expect(pressEnter(snippet.controller)).toBe(true)
    expect(snippet.editor.textContent).toBe('— Azusa')
    expect(snippet.controller.getMarkdown()).toBe('— Azusa')

    const chinese = controllerFixture('')
    chinese.controller.setSlashConfig({ snippets: [{ name: '签名', text: '阿梓' }] })
    insertAtCaret(chinese.controller, '记录/签名')
    expect(pressEnter(chinese.controller)).toBe(true)
    expect(chinese.controller.getMarkdown()).toBe('记录阿梓')
  })

  it('inserts table, code block and math block from slash commands', () => {
    const table = controllerFixture('')
    insertAtCaret(table.controller, '/table')
    expect(pressEnter(table.controller)).toBe(true)
    expect(table.editor.querySelector('table')).not.toBeNull()
    expect(table.editor.querySelectorAll('tr')).toHaveLength(2)
    const tableMd = table.controller.getMarkdown()
    expect(tableMd).toContain('| --- | --- |')

    const code = controllerFixture('')
    insertAtCaret(code.controller, '/code')
    expect(pressEnter(code.controller)).toBe(true)
    expect(code.editor.querySelector('pre code')).not.toBeNull()
    expect(code.controller.getMarkdown()).toContain('```')

    const math = controllerFixture('')
    insertAtCaret(math.controller, '/math')
    expect(pressEnter(math.controller)).toBe(true)
    expect(math.controller.getMarkdown()).toContain('$$\n\n$$')
  })

  it('works inside table cells and code blocks', () => {
    vi.useFakeTimers()
    vi.setSystemTime(fixed)
    const { controller, editor } = controllerFixture('| A | B |\n| --- | --- |\n| /time | d |')
    selectTextEnd(controller, '/time')
    expect(pressEnter(controller)).toBe(true)
    expect(editor.querySelectorAll('td')[0]?.textContent).toBe('09:08')
    expect(controller.getMarkdown()).toMatch(/\|\s*09:08\s*\|\s*d\s*\|/)

    const code = controllerFixture('```\n```')
    const codeState = code.controller.editor.state
    const insert = codeState.tr.insertText('/time', 1)
    insert.setSelection(TextSelection.create(insert.doc, 6))
    code.controller.editor.view.dispatch(insert)
    expect(pressEnter(code.controller)).toBe(true)
    expect(code.controller.editor.state.doc.firstChild?.textContent).toBe('09:08')
    expect(code.controller.getMarkdown()).toBe('```\n09:08\n```')
  })

  it('shows an inline hint without a floating popup and ignores composition', () => {
    const { controller, editor } = controllerFixture('')
    insertAtCaret(controller, '/ti')
    expect(editor.querySelector<HTMLElement>('.taro-slash-hint')?.dataset.hint).toBe('me')
    expect(editor.querySelector('[style*="position: absolute"], [style*="position: absolute;"]')).toBeNull()

    const { view } = controller.editor
    const composing = new KeyboardEvent('keydown', { key: 'Enter', isComposing: true, cancelable: true })
    view.someProp('handleKeyDown', handler => handler(view, composing))
    expect(controller.editor.state.doc.textContent).toBe('/ti')
  })

  it('leaves unknown commands and modifier Enter on the ordinary path', () => {
    const { controller, editor } = controllerFixture('')
    insertAtCaret(controller, '/unknown')
    pressEnter(controller)
    expect(editor.textContent).toBe('/unknown')
    const normal = controllerFixture('')
    insertAtCaret(normal.controller, '/time')
    const shiftEnter = new KeyboardEvent('keydown', { key: 'Enter', shiftKey: true, cancelable: true })
    const { view } = normal.controller.editor
    view.someProp('handleKeyDown', handler => handler(view, shiftEnter))
    expect(normal.controller.editor.state.doc.textContent).toBe('/time')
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
  })

  it('inserts block templates in source and skips composition/IME', () => {
    const { controller, source } = controllerFixture('', { mode: 'source' })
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
  })
})
