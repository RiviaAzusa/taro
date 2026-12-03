import { expect, it } from 'vitest'
import { controllerFixture } from './helpers.ts'

it.each([
  ['Enter', 229, false, false],
  ['Tab', 229, false, false],
  ['Enter', 13, true, true],
  ['Tab', 9, true, true],
  ['Enter', 13, false, false],
  ['Tab', 9, false, false],
  ['a', 229, false, false],
  [' ', 32, true, false],
  ['Escape', 27, true, false],
] as const)('输入法键位守卫处理 %s（keyCode %d，isComposing %s）', (key, keyCode, isComposing, prevented) => {
  const { controller } = controllerFixture('A paragraph')
  const { view } = controller.editor
  const event = new KeyboardEvent('keydown', { key, keyCode, isComposing, bubbles: true, cancelable: true })
  // Query the DOM handlers before ordinary keymaps handle Enter and Tab.
  view.someProp('handleDOMEvents', handlers => handlers.keydown?.(view, event))
  expect(event.defaultPrevented).toBe(prevented)
})

it('仅拦截一次组字结束后的 229 确认键，空格交给输入法', () => {
  const { controller } = controllerFixture('```\nni\n```')
  const { view } = controller.editor
  const prevented = (key: string) => {
    const event = new KeyboardEvent('keydown', { key, keyCode: 229, cancelable: true })
    view.someProp('handleDOMEvents', handlers => handlers.keydown?.(view, event))
    return event.defaultPrevented
  }
  const endComposition = () => view.dom.dispatchEvent(new CompositionEvent('compositionend'))
  endComposition()
  expect(prevented('Enter')).toBe(true)
  expect(prevented('Enter')).toBe(false)
  endComposition()
  expect(prevented(' ')).toBe(false)
  expect(prevented('Enter')).toBe(false)
})
