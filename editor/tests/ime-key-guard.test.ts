import { expect, it } from 'vitest'
import { controllerFixture } from './helpers.ts'

it.each([
  ['Enter', 229, false, true],
  ['Tab', 229, false, true],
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
