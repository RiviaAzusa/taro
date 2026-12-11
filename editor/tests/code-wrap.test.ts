import { expect, it } from 'vitest'
import { codeWrapKeys } from '../src/code-wrap.ts'
import { controllerFixture } from './helpers.ts'

const fence = '```js\n你好\n```'
const markdown = fence + '\n\n' + fence + '\n'

it('fingerprints UTF-8 code and numbers identical blocks in document order', () => {
  const { controller } = controllerFixture(markdown + '\n```\nhello\n```')
  expect([...codeWrapKeys(controller.editor.state.doc).values()]).toEqual([
    '96c46a5a#0', '96c46a5a#1', 'c53974b3#0',
  ])
})

it('stores only explicit wrap targets without changing Markdown', () => {
  const { controller, editor, events } = controllerFixture(null)
  const original = '\uFEFF' + markdown.replaceAll('\n', '\r\n')
  controller.loadDocument({ markdown: original, docVersion: 17 })
  const wrapping = () => Array.from(editor.querySelectorAll('.code-wrap'), button => button.getAttribute('aria-pressed'))
  const click = (index: number) => editor.querySelectorAll<HTMLButtonElement>('.code-wrap')[index]!.click()
  const lastChange = () => events.filter(event => event.type === 'codeWrapChanged').at(-1)?.payload

  expect(controller.getState().mode).toBe('readonly')
  expect(wrapping()).toEqual(['false', 'false'])
  click(1)
  expect(wrapping()).toEqual(['false', 'true'])
  expect(lastChange()).toEqual({ docVersion: 17, overrides: { '96c46a5a#1': true } })
  const editorBefore = controller.editor
  controller.setDefaultCodeWrap(true)
  expect(controller.editor).toBe(editorBefore)
  expect(wrapping()).toEqual(['true', 'true'])
  expect(lastChange()).toEqual({ docVersion: 17, overrides: {} })
  click(0)
  expect(wrapping()).toEqual(['false', 'true'])
  expect(lastChange()).toEqual({ docVersion: 17, overrides: { '96c46a5a#0': false } })
  controller.setDefaultCodeWrap(false)
  expect(wrapping()).toEqual(['false', 'false'])
  expect(lastChange()).toEqual({ docVersion: 17, overrides: {} })
  click(0)
  click(0)
  expect(lastChange()).toEqual({ docVersion: 17, overrides: {} })
  expect(controller.getState().dirty).toBe(false)
  expect(controller.getMarkdown()).toBe(original)
})

it('restores wrap choices after a file switch, reload and source edit', () => {
  const { controller, editor, source } = controllerFixture(null)
  const wrapping = () => [...editor.querySelectorAll('pre')].map(pre => pre.hasAttribute('data-code-wrap'))
  const overrides = { '96c46a5a#1': false }
  controller.loadDocument({ markdown, docVersion: 20, defaultCodeWrap: true, codeWrapOverrides: overrides })
  expect(wrapping()).toEqual([true, false])
  controller.loadDocument({ markdown, docVersion: 21 })
  expect(wrapping()).toEqual([false, false])
  controller.loadDocument({ markdown, docVersion: 22, codeWrapOverrides: overrides, defaultCodeWrap: true })
  expect(wrapping()).toEqual([true, false])
  const reloaded = '# Changed\n\n' + markdown
  expect(controller.applyExternalReload({ markdown: reloaded, expectedDocVersion: 22, docVersion: 23 }))
    .toEqual({ applied: true })
  expect(wrapping()).toEqual([true, false])
  expect(controller.getMarkdown()).toBe(reloaded)
  controller.setMode('source')
  source.value += '\nNew paragraph'
  source.dispatchEvent(new Event('input'))
  controller.setMode('readonly')
  expect(wrapping()).toEqual([true, false])
  expect(controller.getMarkdown()).toContain('New paragraph')
})

it('prunes redundant wrap choices when opening a document under its current default', () => {
  const { controller, editor, events } = controllerFixture(null)
  controller.loadDocument({
    markdown, docVersion: 18, defaultCodeWrap: true, codeWrapOverrides: { '96c46a5a#1': true },
  })
  expect(editor.querySelectorAll('pre[data-code-wrap]')).toHaveLength(2)
  expect(events.find(event => event.type === 'codeWrapChanged')?.payload)
    .toEqual({ docVersion: 18, overrides: {} })
})
