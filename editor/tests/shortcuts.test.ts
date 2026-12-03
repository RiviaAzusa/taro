import { describe, expect, it } from 'vitest'
import { controllerFixture } from './helpers.ts'

describe('native menu shortcuts', () => {
  it.each([
    ['b', {}], ['B', { shiftKey: true }],
    ['i', {}], ['I', { shiftKey: true }],
    ['u', {}], ['U', { shiftKey: true }],
    ['e', {}], ['S', { shiftKey: true }],
    ['y', {}], ['1', { altKey: true }],
    ['7', { shiftKey: true }], ['8', { shiftKey: true }], ['9', { shiftKey: true }],
    ['c', { altKey: true }],
  ] as const)('does not intercept the editor key %s (%j)', (key, modifiers) => {
    const { controller } = controllerFixture('Text')
    const { editor } = controller
    // Give both formatting and redo commands something to act on.
    editor.commands.insertContent('Extra ')
    editor.commands.undo()
    editor.commands.selectAll()
    const previous = editor.state.doc

    // ProseMirror resolves Mod to Meta on macOS and Control elsewhere.
    const mac = /Mac|iP(hone|[oa]d)/.test(navigator.platform)
    const event = new KeyboardEvent('keydown', {
      key, metaKey: mac, ctrlKey: !mac, ...modifiers, cancelable: true, bubbles: true,
    })
    editor.view.dom.dispatchEvent(event)
    expect(event.defaultPrevented).toBe(false)
    expect(editor.state.doc).toEqual(previous)
  })

  it('still applies menu commands and Markdown input rules', () => {
    const { controller } = controllerFixture('Text')
    const { editor } = controller
    editor.commands.setTextSelection({ from: 1, to: 5 })
    expect(controller.execCommand('bold')).toBe(true)
    expect(controller.getMarkdown()).toContain('**Text**')
    expect(controller.execCommand('bulletList')).toBe(true)
    expect(controller.getMarkdown()).toMatch(/^[-*] \*\*Text\*\*/)

    const input = controllerFixture('').controller.editor
    input.view.dispatch(input.state.tr.insertText('-'))
    input.commands.setTextSelection(2)
    const handled = input.view.someProp('handleTextInput', handle =>
      handle(input.view, 2, 2, ' ', () => input.state.tr.insertText(' ')))
    expect(handled).toBe(true)
    expect(input.state.doc.firstChild?.type.name).toBe('bulletList')
  })

  it.each([
    ['formatUnderline', true],
    ['formatSuperscript', true],
    ['formatIndent', false],
    ['formatSetContents', false],
  ] as const)('handles %s beforeinput selectively', (inputType, blocked) => {
    const { controller } = controllerFixture('Text')
    const event = new InputEvent('beforeinput', { inputType, cancelable: true, bubbles: true })
    controller.editor.view.dom.dispatchEvent(event)
    expect(event.defaultPrevented).toBe(blocked)
  })
})
