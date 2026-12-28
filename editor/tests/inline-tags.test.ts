import { expect, it } from 'vitest'
import { controllerFixture } from './helpers.ts'

it('decorates only prose and sends a versioned tag without changing Markdown', () => {
  const markdown = '# Heading #skip\n\n#产品/需求 #fff #1c1c1c #FF00AA &#123; https://example.org/#part [#link](a.md) `#code`\n\n- #work/prd\n\n> #review\n\n~~~\n#skip\n~~~\n'
  const { controller, editor, events } = controllerFixture(markdown, { docVersion: 42 })
  const tags = Array.from(editor.querySelectorAll<HTMLElement>('[data-inline-tag]'))
  expect(tags.map(tag => tag.textContent)).toEqual(['#产品/需求', '#work/prd', '#review'])
  const first = tags[0]!
  first.dispatchEvent(new MouseEvent('pointerdown', { bubbles: true, clientX: 1 }))
  first.dispatchEvent(new MouseEvent('pointermove', { bubbles: true, clientX: 18, buttons: 1 }))
  first.dispatchEvent(new MouseEvent('click', { bubbles: true, detail: 1 }))
  expect(events.some(event => event.type === 'tagClicked')).toBe(false)
  first.click()
  expect(events).toContainEqual({ type: 'tagClicked', payload: { docVersion: 42, tag: '产品/需求' } })
  expect(controller.editor.getHTML()).not.toContain('data-inline-tag')
  expect(controller.getMarkdown()).toBe(markdown)
  expect(controller.getState().dirty).toBe(false)
})
