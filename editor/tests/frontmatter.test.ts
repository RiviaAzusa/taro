import { describe, expect, it } from 'vitest'
import { parse } from 'yaml'
import { inferPropertyType, parseMarkdownEnvelope } from '../src/frontmatter.ts'
import { appendToFirstTextblock, controllerFixture } from './helpers.ts'

function setInput(input: HTMLInputElement | HTMLTextAreaElement, value: string): void {
  input.value = value
  input.dispatchEvent(new Event('input', { bubbles: true }))
}

function data(markdown: string): Record<string, unknown> {
  const frontmatter = parseMarkdownEnvelope(markdown).frontmatter!
  return parse(frontmatter.raw.trimEnd().split(/\r?\n/).slice(1, -1).join('\n')) ?? {}
}

describe('笔记属性', () => {
  it.each([
    ['text', 'a string'], ['text', null], ['list', ['tag', 1, false]], ['checkbox', false],
    ['number', 12.5], ['date', '2024-02-29'], ['datetime', '2026-12-03 13:45:59'],
    ['datetime', '2026-12-03T13:45:59.123+08:00'], ['text', '2026-02-29'],
    ['complex', { nested: true }], ['complex', [{ nested: true }]],
  ] as const)('推断 %s 属性类型（%j）', (type, value) => {
    expect(inferPropertyType(value)).toBe(type)
  })

  it('打开、切换模式以及修改正文时保留原始属性字节', () => {
    const raw = '---\r\n# metadata\r\ntitle: "Hello"\r\ntags: [notes, todo]\r\n...\r\n'
    const markdown = `\uFEFF${raw}\r\n# Body\r\n`
    const { controller } = controllerFixture(markdown)
    controller.setMode('readonly')
    controller.setMode('source')
    controller.setMode('wysiwyg')
    expect(controller.getMarkdown()).toBe(markdown)
    expect(controller.getState().dirty).toBe(false)
    appendToFirstTextblock(controller, '!')
    expect(controller.getMarkdown()).toBe(`\uFEFF${raw}\r\n# Body!\r\n`)
  })

  it('只编辑属性时原样保留正文并发送当前版本的保存事件', () => {
    const body = '*authored*\r\n\r\n\r\n+ list\n'
    const markdown = `\uFEFF---\r\ntitle: Before\r\n---\r\n\r\n${body}`
    const { controller, frontmatter, events } = controllerFixture(markdown, { docVersion: 31 })
    setInput(frontmatter.querySelector<HTMLInputElement>('.md-fm-value input')!, 'After')
    const edited = `\uFEFF---\r\ntitle: After\r\n---\r\n\r\n${body}`
    expect(controller.getMarkdown()).toBe(edited)
    expect(controller.getState()).toMatchObject({ dirty: true, docVersion: 31 })
    expect(events.at(-1)).toEqual({
      type: 'contentChanged', payload: { docVersion: 31, dirty: true, markdown: edited },
    })
    expect(controller.markSaved(edited, 31)).toBe(true)
    expect(controller.getState().dirty).toBe(false)
    expect(controller.getMarkdown()).toBe(edited)
    expect(events.at(-1)).toEqual({ type: 'contentChanged', payload: { docVersion: 31, dirty: false } })
  })

  it('回写引号、特殊字符和日期，保留嵌套列表及映射', () => {
    const markdown = '---\ntitle: old\nwhen: 2026-12-03 13:45:59\nitems:\n  - name: a\n    inputs: [1, true, null]\noptions: { "0": a, 0: b }\n---\n'
    const { controller, frontmatter } = controllerFixture(markdown)
    const title = frontmatter.querySelector<HTMLInputElement>('.md-fm-value input')!
    setInput(title, '"true": # example')
    const yaml = parseMarkdownEnvelope(controller.getMarkdown()).frontmatter!
    expect(yaml.data).toEqual({
      title: '"true": # example', when: '2026-12-03 13:45:59',
      items: [new Map<string, unknown>([['name', 'a'], ['inputs', [1, true, null]]])],
      options: new Map<unknown, string>([['0', 'a'], [0, 'b']]),
    })
    expect(yaml.raw).toContain('when: 2026-12-03 13:45:59')
  })

  it('多行文本使用保留换行的编辑框，修改后按原值往返', () => {
    const markdown = '---\nnote: |\n  First line\n  Second line\n---\n'
    const { controller, frontmatter } = controllerFixture(markdown)
    const textarea = frontmatter.querySelector<HTMLTextAreaElement>('.md-fm-value textarea')!
    expect(textarea.value).toBe('First line\nSecond line\n')
    expect(controller.getMarkdown()).toBe(markdown)

    setInput(textarea, 'First line\n\nRevised line\n')
    expect(data(controller.getMarkdown())).toEqual({ note: 'First line\n\nRevised line\n' })
    expect(controller.getState().dirty).toBe(true)
  })

  it('新增、重命名、切换类型和删除属性，阻止同名覆盖', () => {
    const { controller, frontmatter } = controllerFixture('---\na: old\nb: other\n---')
    const key = frontmatter.querySelector<HTMLInputElement>('.md-fm-name input')!
    setInput(key, 'b')
    expect(key.getAttribute('aria-invalid')).toBe('true')
    expect(controller.getState().dirty).toBe(false)
    setInput(key, 'a: new')
    const value = frontmatter.querySelector<HTMLInputElement>('.md-fm-value input')!
    setInput(value, '42')
    expect(data(controller.getMarkdown())).toEqual({ 'a: new': '42', b: 'other' })
    const icon = frontmatter.querySelector<HTMLButtonElement>('button.md-fm-icon')!
    icon.click()
    const number = [...frontmatter.querySelectorAll<HTMLButtonElement>('.md-fm-menu button')]
      .find(button => button.textContent?.endsWith('Number'))!
    number.click()
    expect(data(controller.getMarkdown())).toEqual({ 'a: new': 42, b: 'other' })
    expect(controller.execCommand('addFrontmatter')).toBe(true)
    const added = document.activeElement as HTMLInputElement
    expect(added.getAttribute('aria-label')).toBe('Property name')
    setInput(added, '#tag')
    expect(data(controller.getMarkdown())).toEqual({ 'a: new': 42, b: 'other', '#tag': '' })
    for (let i = 0; i < 3; i++) {
      frontmatter.querySelector<HTMLButtonElement>('button.md-fm-icon')!.click()
      frontmatter.querySelector<HTMLButtonElement>('.md-fm-remove')!.click()
    }
    expect(controller.getMarkdown()).toBe('---\n---')
  })

  it.each([
    ['', '---\n---'],
    ['\uFEFF# Title\r\n\r\nBody\r\n', '\uFEFF---\r\n---\r\n# Title\r\n\r\nBody\r\n'],
  ])('从无属性文档 %j 创建空块并聚焦新键', (original, added) => {
    const { controller } = controllerFixture(original)
    expect(controller.execCommand('addFrontmatter')).toBe(true)
    expect(controller.getMarkdown()).toBe(added)
    expect(controller.getState().dirty).toBe(true)
    expect(document.activeElement?.getAttribute('aria-label')).toBe('Property name')
  })

  it.each([
    ['+++\ntitle = "TOML"\n+++\n', 'TOML properties are read-only.'],
    ['---\ntitle: [\n---\n', 'Parse Error'],
    ['---\ntitle: no closer\n', 'missing its closing delimiter'],
  ])('保护不可编辑的属性块 %j', (markdown, message) => {
    const { controller, frontmatter } = controllerFixture(markdown)
    expect(frontmatter.hidden).toBe(false)
    expect(frontmatter.textContent).toContain(message)
    expect(frontmatter.querySelector('input, button')).toBeNull()
    expect(controller.execCommand('addFrontmatter')).toBe(false)
    expect(controller.getMarkdown()).toBe(markdown)
    expect(controller.getState().dirty).toBe(false)
  })
})
