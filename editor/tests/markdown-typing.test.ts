import type { Editor } from '@tiptap/core'
import { closeHistory } from '@tiptap/pm/history'
import { describe, expect, it } from 'vitest'
import { createEditor } from '../src/editor.ts'
import { controllerFixture } from './helpers.ts'

function type(editor: Editor, input: string | string[]) {
  const { view } = editor
  for (const char of input) {
    const { from, to } = view.state.selection
    const insert = () => view.state.tr.insertText(char, from, to)
    if (!view.someProp('handleTextInput', handler => handler(view, from, to, char, insert))) {
      view.dispatch(insert())
    }
  }
}

function nextTask() {
  return new Promise<void>(resolve => setTimeout(resolve, 0))
}

function input(editor: Editor, type: string, inputType: string, data: string | null, range?: Range) {
  const event = new InputEvent(type, { bubbles: true, inputType, data, isComposing: true })
  Object.defineProperty(event, 'getTargetRanges', { value: () => range ? [range] : [] })
  editor.view.dom.dispatchEvent(event)
}

function composition(editor: Editor, type: string, data = '') {
  editor.view.dom.dispatchEvent(new CompositionEvent(type, { bubbles: true, data }))
}

function setBrowserText(paragraph: Element, value: string) {
  paragraph.textContent = value
  document.getSelection()!.collapse(paragraph.firstChild, value.length)
}

describe('list composition', () => {
  it.each([
    ['1. ', 'orderedList', '1. '],
    ['3. ', 'orderedList', '3. '],
    ['- ', 'bulletList', '- '],
    ['[x] ', 'taskList', '- [x] '],
  ])('preserves the list when WebKit prunes an empty item created with %s', async (marker, list, markdown) => {
    const { controller } = controllerFixture('')
    const { editor } = controller
    const { view } = editor
    view.focus()
    type(editor, marker)
    expect(editor.state.doc.firstChild?.type.name).toBe(list)
    // Keep list creation and the IME insertion as separate undo steps.
    view.dispatch(closeHistory(view.state.tr))

    composition(editor, 'compositionstart')
    const paragraph = view.dom.querySelector('li p')!
    setBrowserText(paragraph, 's df ds f')
    input(editor, 'input', 'insertCompositionText', 's df ds f')
    await nextTask()
    expect(editor.state.doc.textContent).toBe('s df ds f')

    const range = document.createRange()
    range.selectNodeContents(paragraph.firstChild!)
    input(editor, 'beforeinput', 'deleteCompositionText', null, range)
    view.dom.replaceChildren(document.createElement('br'))
    document.getSelection()!.collapse(view.dom, 0)
    input(editor, 'input', 'deleteCompositionText', null)
    await nextTask()

    expect(editor.state.doc.firstChild?.type.name).toBe(list)
    const restoredParagraph = view.dom.querySelector('li p')!
    expect(restoredParagraph.textContent).toBe('')
    setBrowserText(restoredParagraph, '三扽东方')
    input(editor, 'input', 'insertFromComposition', '三扽东方')
    composition(editor, 'compositionend', '三扽东方')
    await nextTask()

    expect(controller.getMarkdown()).toBe(markdown + '三扽东方')
    expect(editor.state.selection.$head.parentOffset).toBe(4)
    expect(editor.commands.undo()).toBe(true)
    expect(editor.state.doc.firstChild?.type.name).toBe(list)
    expect(editor.state.doc.textContent).toBe('')
    expect(editor.commands.redo()).toBe(true)
    expect(controller.getMarkdown()).toBe(markdown + '三扽东方')
  })

  it('leaves a native composition replacement within a nonempty item alone', async () => {
    const { controller } = controllerFixture('1. existing')
    const { editor } = controller
    editor.commands.setTextSelection(editor.state.doc.content.size - 3)
    editor.view.focus()
    const paragraph = editor.view.dom.querySelector('li p')!

    composition(editor, 'compositionstart')
    setBrowserText(paragraph, 'existingpinyin')
    await nextTask()
    const range = document.createRange()
    range.setStart(paragraph.firstChild!, 8)
    range.setEnd(paragraph.firstChild!, 14)
    input(editor, 'beforeinput', 'deleteCompositionText', null, range)
    setBrowserText(paragraph, 'existing')
    await nextTask()
    setBrowserText(paragraph, 'existing中文')
    composition(editor, 'compositionend', '中文')
    await nextTask()

    expect(controller.getMarkdown()).toBe('1. existing中文')
  })
})

describe('inline code typing', () => {
  it.each([
    ['`sdfsdf `', 'sdfsdf ', '`sdfsdf `'],
    ['``ssdfds``', 'ssdfds', '`ssdfds`'],
    ['``a`b`c ``', 'a`b`c ', '``a`b`c ``'],
    ['`` ` ``', '`', '`` ` ``'],
    ['`  code  `', ' code ', '`  code  `'],
    ['`   `', '   ', '`   `'],
    ['`\u00a0a\u00a0`', '\u00a0a\u00a0', '`\u00a0a\u00a0`'],
  ])('converts %s and preserves its code content on Markdown round-trip', (typed, code, output) => {
    const { controller } = controllerFixture('')
    const { editor } = controller
    type(editor, typed)
    expect(editor.view.dom.querySelector('code')?.textContent).toBe(code)
    expect(controller.getMarkdown()).toBe(output)
    const reloaded = createEditor(output)
    try {
      expect(reloaded.getJSON()).toEqual(editor.getJSON())
    } finally {
      reloaded.destroy()
    }
  })

  it.each(['``', '```', '\\`literal`', '``a`b`'])('keeps incomplete or escaped %s literal', typed => {
    const { controller } = controllerFixture('')
    type(controller.editor, typed)
    expect(controller.editor.view.dom.querySelector('code')).toBeNull()
    expect(controller.editor.state.doc.textContent).toBe(typed.replace(/^\\/, ''))
    expect(controller.getMarkdown()).toBe(typed)
  })

  it('still turns a triple backtick fence into a code block', () => {
    const { controller } = controllerFixture('')
    type(controller.editor, '``` ')
    expect(controller.editor.state.doc.firstChild?.type.name).toBe('codeBlock')
  })

  it('recognizes a double span committed together after a literal unmatched single backtick', () => {
    const { controller } = controllerFixture('an unmatched \\` then')
    const { editor } = controller
    editor.commands.setTextSelection(editor.state.doc.content.size - 1)
    type(editor, [' ``code``'])
    expect(editor.view.dom.querySelector('code')?.textContent).toBe('code')
    expect(controller.getMarkdown()).toBe('an unmatched \\` then `code`')
  })

  it('uses the next code span opener after an existing code mark containing backticks', () => {
    const { controller } = controllerFixture('``a`b`` then ')
    const { editor } = controller
    editor.commands.setTextSelection(editor.state.doc.content.size - 1)
    type(editor, 'and `new`')
    expect(Array.from(editor.view.dom.querySelectorAll('code'), node => node.textContent)).toEqual(['a`b', 'new'])
  })

  it('continues typing without extending the code mark', () => {
    const { controller } = controllerFixture('')
    type(controller.editor, '`code`after')
    expect(controller.editor.view.dom.querySelector('code')?.textContent).toBe('code')
    expect(controller.getMarkdown()).toBe('`code`after')
  })

  it('undoes and redoes the input rule without dropping the typed delimiters', () => {
    const { controller } = controllerFixture('')
    const { editor } = controller
    type(editor, '``a`b``')
    expect(editor.commands.undo()).toBe(true)
    expect(editor.state.doc.textContent).toBe('``a`b``')
    expect(editor.view.dom.querySelector('code')).toBeNull()
    expect(editor.commands.redo()).toBe(true)
    expect(editor.view.dom.querySelector('code')?.textContent).toBe('a`b')
  })

  it.each(['`', '``'])('commits IME text inside paired %s delimiters on an empty line', async ticks => {
    const { controller } = controllerFixture('')
    const { editor } = controller
    editor.view.focus()
    type(editor, ticks + ticks)
    editor.commands.setTextSelection(1 + ticks.length)
    const paragraph = editor.view.dom.querySelector('p')!

    composition(editor, 'compositionstart')
    paragraph.textContent = ticks + '中文' + ticks
    document.getSelection()!.collapse(paragraph.firstChild, ticks.length + 2)
    composition(editor, 'compositionend', '中文')
    await nextTask()

    expect(controller.getMarkdown()).toBe('`中文`')
    expect(editor.commands.undo()).toBe(true)
    expect(editor.state.doc.textContent).toBe(ticks + ticks)
    expect(editor.commands.redo()).toBe(true)
    expect(controller.getMarkdown()).toBe('`中文`')
  })

  it.each(['`', '``'])('converts a closing %s committed by the IME', async ticks => {
    const { controller } = controllerFixture('')
    const { editor } = controller
    editor.view.focus()
    const paragraph = editor.view.dom.querySelector('p')!

    composition(editor, 'compositionstart')
    setBrowserText(paragraph, '中文')
    composition(editor, 'compositionend', '中文')
    await nextTask()
    type(editor, `${ticks}sdfsdf `)

    composition(editor, 'compositionstart')
    setBrowserText(paragraph, `中文${ticks}sdfsdf ${ticks}`)
    expect(editor.view.dom.querySelector('code')).toBeNull()
    composition(editor, 'compositionend', ticks)
    await nextTask()

    expect(editor.view.dom.querySelector('code')?.textContent).toBe('sdfsdf ')
    expect(controller.getMarkdown()).toBe('中文`sdfsdf `')
  })

  it('uses the shortest unused backtick run when saving code', () => {
    const markdown = '`````x```y`z`````'
    const { controller } = controllerFixture(markdown)
    // Preserve the original bytes until the document is edited.
    expect(controller.getMarkdown()).toBe(markdown)
    expect(controller.editor.getMarkdown()).toBe('``x```y`z``')
  })
})

describe('统一 Markdown 键入', () => {
  it.each([
    ['s**df** *df* *?*', 'sdf df ?', ['df'], ['df', '?'], []],
    ['中*斜* x~~a~~y *？* **a**', '中斜 xay ？ a', ['a'], ['斜', '？'], ['a']],
    ['_a_ __a__ ***a*** ___b___', 'a a a b', ['a', 'a', 'b'], ['a', 'a', 'b'], []],
    ['s**df** *df* \\*?\\*', 'sdf df *?*', ['df'], ['df'], []],
    ['x*?* x_a_y snake_case [todo] C:\\path', 'x*?* x_a_y snake_case [todo] C:\\path', [], [], []],
    ['2*3', '2*3', [], [], []],
    ['/*', '/*', [], [], []],
    ['\\\\*?* \\\\\\*?*', '\\? \\*?*', [], ['?'], []],
  ] as const)('逐字和整次键入 %s 得到相同的正文和标记', (raw, text, strong, em, strike) => {
    for (const input of [raw, [raw]]) {
      const { controller } = controllerFixture('')
      type(controller.editor, input)
      const { view } = controller.editor
      expect(view.state.doc.textContent).toBe(text)
      for (const [tag, content] of [['strong', strong], ['em', em], ['s', strike]] as const) {
        expect([...view.dom.querySelectorAll(tag)].map(node => node.textContent)).toEqual(content)
      }
      expect(controller.getMarkdown()).toBe(raw)
    }
  })

  it.each([
    ['- [ ] task', 'taskList', {}],
    ['- [x] done', 'taskList', {}],
    ['+ [X] done', 'taskList', { marker: '+' }],
    ['* item', 'bulletList', { marker: '*' }],
    ['0) zero', 'orderedList', { start: 0, delimiter: ')' }],
    ['### **header**', 'heading', { level: 3 }],
    ['> **quote**', 'blockquote', {}],
    ['~~~~C++ code', 'codeBlock', { language: 'C++', fence: { marker: '~~~~' } }],
  ] as const)('用逐字或整次键入创建 %s 的结构', (raw, name, attrs) => {
    for (const input of [raw, [raw]]) {
      const { controller } = controllerFixture('')
      type(controller.editor, input)
      const node = controller.editor.state.doc.firstChild!
      expect(node.type.name).toBe(name)
      expect(node.attrs).toMatchObject(attrs)
      if (name === 'taskList') expect(node.firstChild?.attrs.checked).toBe(raw.includes('done'))
      else if (name !== 'codeBlock') expect(controller.getMarkdown()).toBe(raw)
    }
  })

  it('转换列表中间的任务项，保留前后列表、原标记和嵌套段落', () => {
    const { controller } = controllerFixture('+ first\n+ placeholder\n\n  detail\n\n+ last')
    const { editor } = controller
    const list = editor.state.doc.firstChild!
    const from = 3 + list.firstChild!.nodeSize
    editor.commands.setTextSelection({ from, to: from + 'placeholder'.length })
    type(editor, '[x] task')
    const { doc } = editor.state
    expect(Array.from({ length: doc.childCount }, (_, index) => doc.child(index).type.name))
      .toEqual(['bulletList', 'taskList', 'bulletList'])
    expect(doc.child(1).firstChild?.firstChild?.textContent).toBe('task')
    expect(doc.child(1).firstChild?.lastChild?.textContent).toBe('detail')
    expect(controller.getMarkdown()).toContain('+ [x] task')
  })

  it('在已有右邻字符前完成定界符时检查该字符，撤销后按字面输出', () => {
    const blocked = controllerFixture('y').controller
    blocked.editor.commands.setTextSelection(1)
    type(blocked.editor, '*?*')
    expect(blocked.editor.view.dom.querySelector('em')).toBeNull()
    expect(blocked.getMarkdown()).toBe('*?*y')

    const { controller } = controllerFixture('')
    type(controller.editor, '*?*')
    const { view } = controller.editor
    expect(view.someProp('handleKeyDown', handler => handler(view, new KeyboardEvent('keydown', { key: 'Backspace' }))))
      .toBe(true)
    expect(view.dom.querySelector('em')).toBeNull()
    expect(view.state.doc.textContent).toBe('*?*')
    expect(controller.getMarkdown()).toBe('*?*')
  })

  it('标记区间止于行内换行和已有代码', () => {
    const { controller } = controllerFixture('literal\n`code` tail')
    const { editor } = controller
    editor.commands.setTextSelection(1)
    type(editor, '*')
    editor.commands.setTextSelection(editor.state.doc.content.size - 1)
    type(editor, '*')
    expect(editor.view.dom.querySelector('em')).toBeNull()
    expect(controller.getMarkdown()).toBe('*literal\n`code` tail*')
  })

  it('三个以上反引号保留正文中较短的成对反引号和反斜杠', () => {
    const { controller } = controllerFixture('')
    type(controller.editor, '```a: ``b`` \\* c```')
    expect(controller.editor.view.dom.querySelector('code')?.textContent).toBe('a: ``b`` \\* c')
    expect(controller.getMarkdown()).toBe('`a: ``b`` \\* c`')
  })
})

const linkLine = 'URL: [example](https://example.com)'

function pressKey(editor: Editor, key: string) {
  const { view } = editor
  return view.someProp('handleKeyDown', handler => handler(view, new KeyboardEvent('keydown', { key })))
}

describe('段内换行后的块级输入', () => {
  it.each([
    ['```python ', 'codeBlock'], ['~~~lang ', 'codeBlock'],
    ['# ', 'heading'], ['> ', 'blockquote'], ['- ', 'bulletList'],
    ['1. ', 'orderedList'], ['- [ ] ', 'taskList'], ['--- ', 'horizontalRule'],
  ])('在链接后的空行键入 %s 转换为 %s', (marker, name) => {
    const { controller } = controllerFixture(linkLine)
    const { editor } = controller
    const previous = editor.state.doc.firstChild!
    editor.commands.setTextSelection(previous.nodeSize - 1)
    editor.commands.setHardBreak()
    type(editor, marker)
    expect(editor.state.doc.firstChild!.eq(previous)).toBe(true)
    expect(editor.state.doc.child(1).type.name).toBe(name)
    expect(editor.state.selection.$head.node(1).type.name).toBe(name === 'horizontalRule' ? 'paragraph' : name)
  })

  it.each(['Enter', 'Space'])('用 %s 闭合新围栏并保留后续原文，支持单步撤回', trigger => {
    const tail = '\r\n\r\n~~~~js\r\nuntouched\r\n~~~~\r\n'
    const { controller } = controllerFixture(linkLine + tail)
    const { editor } = controller
    editor.commands.setTextSelection(editor.state.doc.firstChild!.nodeSize - 1)
    editor.commands.setHardBreak()
    type(editor, '```python')
    if (trigger === 'Enter') expect(pressKey(editor, 'Enter')).toBe(true)
    else type(editor, ' ')
    expect(controller.getMarkdown()).toBe(linkLine + '\r\n\r\n```python\r\n\r\n```' + tail)
    expect(editor.commands.undo()).toBe(true)
    expect(editor.state.doc.firstChild!.lastChild!.text).toBe('```python' + (trigger === 'Space' ? ' ' : ''))
    expect(editor.state.doc.firstChild!.child(2).type.name).toBe('hardBreak')
    expect(controller.getMarkdown().endsWith(tail)).toBe(true)
  })

  it('只转换两次软换行之间的当前行，退格还原内容和选区', () => {
    const { controller } = controllerFixture('first\nTitle\n*last*')
    const { editor } = controller
    editor.commands.setTextSelection(editor.state.doc.firstChild!.nodeSize + 1)
    type(editor, '##')
    const caret = editor.state.selection.head + 1
    type(editor, ' ')
    expect(controller.getMarkdown()).toBe('first\n\n## Title\n\n*last*')
    expect(editor.state.selection.$head.parentOffset).toBe(0)
    expect(pressKey(editor, 'Backspace')).toBe(true)
    expect(editor.state.selection.head).toBe(caret)
    expect(controller.getMarkdown()).toBe('first\n## Title\n*last*')
  })

  it('逐字输入任务项标记时保留同一行后方的文字及光标位置', () => {
    const { controller } = controllerFixture('before\ntask')
    const { editor } = controller
    editor.commands.setTextSelection(editor.state.doc.firstChild!.nodeSize + 1)
    type(editor, '- [ ] ')
    expect(controller.getMarkdown()).toBe('before\n\n- [ ] task')
    expect(editor.state.selection.$head.parentOffset).toBe(0)
  })

  it.each(['prefix', '*prefix*'])('保留视觉行中已有 %s 的字面围栏', prefix => {
    const { controller } = controllerFixture('a  \n' + prefix)
    const { editor } = controller
    editor.commands.setTextSelection(editor.state.doc.content.size - 1)
    type(editor, '```python ')
    expect(editor.state.doc.childCount).toBe(1)
    expect(editor.state.doc.firstChild!.textContent).toBe('aprefix```python ')
  })
})

describe('在已有段落行首补录列表和引用', () => {
  it.each([
    ['1. ', 'orderedList'], ['2. ', 'orderedList'], ['2) ', 'orderedList'],
    ['- ', 'bulletList'], ['+ ', 'bulletList'], ['* ', 'bulletList'],
    ['> ', 'blockquote'], ['[ ] ', 'taskList'], ['[x] ', 'taskList'],
    ['- [ ] ', 'taskList'], ['+ [X] ', 'taskList'],
  ])('补录 %s 保留正文、行内格式和光标位置', (marker, name) => {
    for (const text of ['正文', '正文 **详情**', '**正文** 详情']) {
      const { controller } = controllerFixture(text)
      const { editor } = controller
      const content = editor.state.doc.firstChild!.content
      editor.commands.setTextSelection(1)
      type(editor, marker)
      const block = editor.state.doc.firstChild!
      expect(block.type.name).toBe(name)
      if (name === 'orderedList') {
        expect(block.attrs.start).toBe(Number(marker[0]))
        expect(block.attrs.delimiter ?? '.').toBe(marker[1])
      }
      if (name === 'taskList') expect(block.firstChild?.attrs.checked).toBe(/x/i.test(marker))
      expect(editor.state.selection.$head.parent.content.eq(content)).toBe(true)
      expect(editor.state.selection.$head.parentOffset).toBe(0)
    }
  })

  it('只消费光标前的标记，保留正文开头的方括号', () => {
    const { controller } = controllerFixture('[x] 正文')
    const { editor } = controller
    editor.commands.setTextSelection(1)
    type(editor, '- ')
    expect(editor.state.doc.firstChild!.type.name).toBe('bulletList')
    expect(editor.state.doc.textContent).toBe('[x] 正文')
  })

  it('行内代码中的列表标记保留为文本', () => {
    const { controller } = controllerFixture('`正文`')
    const { editor } = controller
    editor.commands.setTextSelection(1)
    type(editor, '1. ')
    expect(controller.getMarkdown()).toBe('`1. 正文`')
  })

  it.each(['1. ', '- ', '> ', '[ ] '])('补录 %s 后退格或撤销还原字面输入', marker => {
    for (const action of ['undo', 'Backspace']) {
      const { controller } = controllerFixture('正文 **详情**')
      const { editor } = controller
      editor.commands.setTextSelection(1)
      type(editor, marker)
      expect(action === 'undo' ? editor.commands.undo() : pressKey(editor, action)).toBe(true)
      expect(editor.state.doc.firstChild!.type.name).toBe('paragraph')
      expect(editor.state.doc.textContent).toBe(marker + '正文 详情')
      expect(editor.state.selection.head).toBe(1 + marker.length)
    }
  })

  it.each(['1. ', '- ', '> ', '[ ] '])('在正文中间输入 %s 保留原文', marker => {
    const { controller } = controllerFixture('正文')
    controller.editor.commands.setTextSelection(2)
    type(controller.editor, marker)
    expect(controller.getMarkdown()).toBe('正' + marker + '文')
  })
})

describe('在已有段落行首输入标题标记', () => {
  it.each(['标题', '标题 **详情**'])('保留 %s 的内容、格式和光标位置', text => {
    const { controller } = controllerFixture(text)
    const { editor } = controller
    const content = editor.state.doc.firstChild!.content
    editor.commands.setTextSelection(1)
    type(editor, '## ')
    const heading = editor.state.doc.firstChild!
    expect(heading.type.name).toBe('heading')
    expect(heading.attrs.level).toBe(2)
    expect(heading.content.eq(content)).toBe(true)
    expect(editor.state.selection.head).toBe(1)
    expect(controller.getMarkdown()).toBe('## ' + text)
    expect(pressKey(editor, 'Backspace')).toBe(true)
    expect(editor.state.doc.firstChild!.type.name).toBe('paragraph')
    expect(editor.state.selection.head).toBe(4)
  })

  it('保留正文中间的井号', () => {
    const { controller } = controllerFixture('正文')
    controller.editor.commands.setTextSelection(2)
    type(controller.editor, '## ')
    expect(controller.getMarkdown()).toBe('正## 文')
  })
})

describe('已有标题行首切换级别', () => {
  it.each(['undo', 'Backspace'])('%s 还原标题级别、输入前缀和原行内格式', action => {
    const { controller } = controllerFixture('### **标题** tail')
    const { editor } = controller
    editor.commands.setTextSelection(1)
    type(editor, '##')
    const before = editor.state.tr.insertText(' ').doc
    type(editor, ' ')
    expect(controller.getMarkdown()).toBe('## **标题** tail')
    expect(editor.state.selection.head).toBe(1)
    expect(action === 'undo' ? editor.commands.undo() : pressKey(editor, action)).toBe(true)
    expect(editor.state.doc.eq(before)).toBe(true)
    expect(editor.state.selection.head).toBe(4)
  })

  it('修改前缀以外的文字不触发转换', () => {
    const { controller } = controllerFixture('### 标题')
    const { editor } = controller
    editor.commands.setTextSelection(editor.state.doc.content.size - 1)
    type(editor, ' ## ')
    expect(controller.getMarkdown()).toBe('### 标题 ## ')
  })
})
