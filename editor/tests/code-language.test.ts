import { describe, expect, it, vi } from 'vitest'
import type { NativeEventPayloads } from '../src/bridge/protocol.ts'
import { controllerFixture } from './helpers.ts'

function codeLanguageEvent(events: ReturnType<typeof controllerFixture>['events']) {
  const event = [...events].reverse().find(event => event.type === 'codeLanguageClicked')
  if (event?.type !== 'codeLanguageClicked') throw new Error('Missing codeLanguageClicked event')
  return event.payload
}

function linkEvent(events: ReturnType<typeof controllerFixture>['events']) {
  const event = [...events].reverse().find(event => event.type === 'linkClicked')
  if (event?.type !== 'linkClicked') throw new Error('Missing linkClicked event')
  return event.payload
}

describe('代码块语言选择桥接', () => {
  it('语言触发区不参与编辑，并上报稳定节点位置和视口锚点', () => {
    const markdown = '```python\nprint("hello")\n```'
    const { controller, editor, events } = controllerFixture(markdown, { docVersion: 56 })
    const trigger = editor.querySelector<HTMLElement>('[data-code-language-trigger]')!
    const selection = controller.editor.state.selection
    trigger.getBoundingClientRect = () => new DOMRect(12, 24, 48, 20)

    expect(trigger.textContent).toBe('python')
    expect(trigger.getAttribute('contenteditable')).toBe('false')
    trigger.dispatchEvent(new MouseEvent('mousedown', { bubbles: true, cancelable: true }))
    trigger.dispatchEvent(new MouseEvent('click', { bubbles: true, cancelable: true }))

    expect(codeLanguageEvent(events)).toEqual({
      docVersion: 56,
      target: { docVersion: 56, contentRevision: 0, pos: 0, kind: 'codeBlock' },
      language: 'python',
      rect: { x: 12, y: 24, width: 48, height: 20 },
    } satisfies NativeEventPayloads['codeLanguageClicked'])
    expect(controller.editor.state.selection.from).toBe(selection.from)
    expect(controller.editor.state.selection.to).toBe(selection.to)
    expect(controller.getMarkdown()).toBe(markdown)
    expect(controller.getState().dirty).toBe(false)
    expect(controller.editor.getHTML()).not.toContain('code-language-trigger')
    expect(controller.editor.getHTML()).not.toContain('>python</span>')
  })

  it('无语言代码块提供 Plain Text 入口', () => {
    const { controller, editor } = controllerFixture('```\nplain text\n```')
    const pre = editor.querySelector('pre')!
    const trigger = pre.querySelector<HTMLElement>('[data-code-language-trigger]')!

    expect(trigger.textContent).toBe('Plain Text')
    expect(trigger.classList.contains('is-empty')).toBe(true)

    controller.setMode('readonly')
    trigger.dispatchEvent(new MouseEvent('click', { bubbles: true, cancelable: true }))
    expect(controller.getMarkdown()).toBe('```\nplain text\n```')
  })

  it('无语言标签跟随界面语言切换，已有语言保持不变', () => {
    const markdown = '```\nplain\n```\n\n```rust\nfn main() {}\n```'
    const { controller, editor } = controllerFixture(markdown)
    const [plain, rust] = [...editor.querySelectorAll<HTMLElement>('[data-code-language-trigger]')] as [HTMLElement, HTMLElement]

    expect(plain.textContent).toBe('Plain Text')
    expect(plain.dataset.codeLanguage).toBeUndefined()
    expect(rust.dataset.codeLanguage).toBe('rust')

    controller.setLanguage('zh-Hans')
    try {
      expect(document.documentElement.lang).toBe('zh-CN')
      expect(plain.textContent).toBe('纯文本')
      expect(plain.getAttribute('aria-label')).toBe('设置代码语言')
      expect(rust.textContent).toBe('rust')
    } finally {
      controller.setLanguage('en')
    }
    expect(plain.textContent).toBe('Plain Text')
    expect(controller.getMarkdown()).toBe(markdown)
  })

  it('NodeView 原地同步语言，并把语言触发区排除在 DOM observer 之外', async () => {
    const markdown = '```python\nconst answer = 42\n```'
    const { controller, editor, events } = controllerFixture(markdown, { docVersion: 56 })
    const pre = editor.querySelector('pre')!
    const trigger = pre.querySelector<HTMLElement>('[data-code-language-trigger]')!
    const code = pre.querySelector('code')!

    const changeLanguage = (language: string) => {
      trigger.click()
      return controller.applyAtNodeTarget(codeLanguageEvent(events).target, { kind: 'codeBlock', language })
    }
    expect(changeLanguage('rust')).toBe(true)
    expect(editor.querySelector('pre')).toBe(pre)
    expect(editor.querySelector('[data-code-language-trigger]')).toBe(trigger)
    expect(editor.querySelector('code')).toBe(code)
    expect(pre.dataset.codeLanguage).toBe('rust')
    expect(trigger.textContent).toBe('rust')
    expect(code.getAttribute('class')).toBe('language-rust')

    expect(changeLanguage('')).toBe(true)
    expect(editor.querySelector('pre')).toBe(pre)
    expect(trigger.textContent).toBe('Plain Text')
    expect(trigger.classList.contains('is-empty')).toBe(true)
    expect(pre.hasAttribute('data-code-language')).toBe(false)
    expect(code.hasAttribute('class')).toBe(false)

    expect(controller.editor.getMarkdown()).toBe('```\nconst answer = 42\n```')
    expect(controller.markSaved(controller.getMarkdown(), 56)).toBe(true)
    expect(controller.getState().dirty).toBe(false)
    trigger.textContent = 'DOM observer noise'
    await new Promise<void>(resolve => setTimeout(resolve, 0))
    expect(controller.editor.getMarkdown()).toBe('```\nconst answer = 42\n```')
    expect(controller.getState().dirty).toBe(false)
  })

  it('校验版本和节点位置，更新语言并保留内容及撤销栈', () => {
    const markdown = '```python\nconst answer = 42\n```'
    const { controller, editor, events } = controllerFixture(markdown, { docVersion: 56 })

    const trigger = editor.querySelector<HTMLElement>('[data-code-language-trigger]')!
    const readTarget = () => {
      trigger.click()
      return codeLanguageEvent(events).target
    }
    const changeLanguage = (language: string) => controller.applyAtNodeTarget(readTarget(), { kind: 'codeBlock', language })
    const target = readTarget()
    const action = { kind: 'codeBlock', language: '  rust  ' } as const
    expect(controller.applyAtNodeTarget({ ...target, docVersion: 55 }, action)).toBe(false)
    expect(controller.applyAtNodeTarget({ ...target, pos: 1 }, action)).toBe(false)
    expect(controller.applyAtNodeTarget(target, { kind: 'image', width: 300 })).toBe(false)
    expect(controller.markSaved(markdown, 56)).toBe(true)
    expect(controller.applyAtNodeTarget(target, action)).toBe(true)
    expect(controller.applyAtNodeTarget(target, { ...action, language: 'ignored' })).toBe(false)
    expect(controller.getMarkdown()).toBe('```rust\nconst answer = 42\n```')
    expect(editor.querySelector('[data-code-language-trigger]')?.textContent).toBe('rust')
    expect(controller.getState().dirty).toBe(true)

    expect(controller.editor.commands.undo()).toBe(true)
    expect(controller.getMarkdown()).toBe(markdown)
    expect(controller.getState().dirty).toBe(false)
    expect(controller.editor.commands.redo()).toBe(true)
    expect(controller.getMarkdown()).toBe('```rust\nconst answer = 42\n```')

    expect(changeLanguage('')).toBe(true)
    expect(controller.getMarkdown()).toBe('```\nconst answer = 42\n```')
    controller.setMode('readonly')
    expect(changeLanguage('python')).toBe(false)
  })
})

it('复制代码正文并重置反馈计时器，保留选区与文档状态', async () => {
  const text = '  const 字符 = "✓"\n\n\tend  '
  const markdown = `Outside\n\n\`\`\`js\n${text}\n\`\`\``
  const { controller, editor, events } = controllerFixture(markdown, { docVersion: 56 })
  const button = editor.querySelector<HTMLButtonElement>('.code-copy')!
  controller.editor.commands.setTextSelection({ from: 1, to: 5 })
  const selection = controller.editor.state.selection
  const down = new MouseEvent('mousedown', { bubbles: true, cancelable: true })
  button.dispatchEvent(down)
  expect(down.defaultPrevented).toBe(true)

  vi.useFakeTimers()
  try {
    button.click()
    await Promise.resolve()
    expect(events.filter(event => event.type === 'copyCode')).toEqual([
      { type: 'copyCode', payload: { docVersion: 56, text } },
    ])
    expect(button.dataset.copied).toBe('true')
    expect(button.title).toBe(button.getAttribute('aria-label'))

    await vi.advanceTimersByTimeAsync(1000)
    button.click()
    await vi.advanceTimersByTimeAsync(1000)
    expect(button.dataset.copied).toBe('true')
    await vi.advanceTimersByTimeAsync(500)
    expect(button.dataset.copied).toBeUndefined()
    expect(controller.editor.state.selection.eq(selection)).toBe(true)
    expect(controller.editor.can().undo()).toBe(false)
    expect(controller.getState().dirty).toBe(false)
    expect(controller.getMarkdown()).toBe(markdown)
    expect(controller.editor.getHTML()).not.toContain('code-copy')
  } finally {
    vi.useRealTimers()
  }
})

describe('文档链接新标签页修饰键', () => {
  it('普通点击和 Command 点击分别上报目标打开方式', () => {
    const { editor, events } = controllerFixture('[Next](next.md#part)', {
      mode: 'readonly',
      baseUrl: 'https://example.test/guide/',
      docVersion: 56,
    })
    const anchor = editor.querySelector('a')!

    anchor.dispatchEvent(new MouseEvent('click', { bubbles: true, cancelable: true }))
    expect(linkEvent(events)).toEqual({
      docVersion: 56,
      href: 'next.md#part',
      resolvedHref: 'https://example.test/guide/next.md#part',
      openInNewTab: false,
    })

    anchor.dispatchEvent(new MouseEvent('click', { bubbles: true, cancelable: true, metaKey: true }))
    expect(linkEvent(events).openInNewTab).toBe(true)
  })
})
