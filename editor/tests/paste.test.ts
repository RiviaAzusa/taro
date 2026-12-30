import { undoDepth } from '@tiptap/pm/history'
import { AllSelection, TextSelection } from '@tiptap/pm/state'
import { CellSelection, TableMap } from '@tiptap/pm/tables'
import { expect, it, vi } from 'vitest'
import { focusDocumentEnd } from '../src/end-of-document.ts'
import { pasteContent } from '../src/paste.ts'
import { appendToLastTextblock, controllerFixture } from './helpers.ts'

function sendPaste(
  controller: ReturnType<typeof controllerFixture>['controller'], text = '', html = '', extra: Record<string, string> = {},
) {
  const event = new Event('paste', { bubbles: true, cancelable: true })
  const data: Record<string, string> = { 'text/plain': text, 'text/html': html, ...extra }
  Object.defineProperty(event, 'clipboardData', {
    value: { getData: (type: string) => data[type] ?? '' },
  })
  controller.editor.view.dom.dispatchEvent(event)
  return event.defaultPrevented
}

function paste(
  controller: ReturnType<typeof controllerFixture>['controller'], text = '', html = '', extra?: Record<string, string>,
) {
  expect(sendPaste(controller, text, html, extra)).toBe(true)
}

const blocks = [
  '# Title', '###### Small',
  '- outer\n  - inner', '3. ordered\n4. next', '- [x] task\n  - [ ] child',
  '> Quoted', '```ts\nconst n = 1\n\n  n;\n```', '| A | B |\n| --- | --- |\n| a | b |',
  '---', '**bold** *italic* ~~gone~~ `span` [link](https://example.com) ![alt](photo.png)',
  'Next paragraph',
].join('\n\n')
const types = [
  'heading', 'heading', 'bulletList', 'orderedList', 'taskList', 'blockquote',
  'codeBlock', 'table', 'horizontalRule', 'paragraph', 'paragraph', 'paragraph',
]
const dirtyHTML = /<\/?(?:div|span|font|pre|u|svg|script|style|p|o:p|b|strong)\b|<!--|\bstyle=|&nbsp;/i

it('解析 CommonMark/GFM 块、嵌套列表、围栏语言和行内格式', () => {
  const { controller } = controllerFixture('')
  paste(controller, blocks)
  const { doc } = controller.editor.state
  expect(doc.content.content.map(node => node.type.name)).toEqual(types)
  expect(doc.child(2).firstChild?.lastChild?.type.name).toBe('bulletList')
  expect(doc.child(3).attrs.start).toBe(3)
  expect(doc.child(4).firstChild?.attrs.checked).toBe(true)
  expect(doc.child(4).firstChild?.lastChild?.firstChild?.attrs.checked).toBe(false)
  expect(doc.child(6).attrs.language).toBe('ts')
  expect(doc.child(6).textContent).toBe('const n = 1\n\n  n;')
  const markdown = controller.getMarkdown()
  for (const inline of ['**bold**', '*italic*', '~~gone~~', '`span`', '[link](https://example.com)', '![alt](photo.png)']) {
    expect(markdown).toContain(inline)
  }
  expect(markdown).not.toMatch(dirtyHTML)
})

it('在段内插入普通文本，URL 将选区转换为链接并独立撤销', () => {
  const { controller } = controllerFixture('before after')
  const { view } = controller.editor
  view.dispatch(view.state.tr.setSelection(TextSelection.create(view.state.doc, 8)))
  paste(controller, ' middle ')
  expect(view.state.doc.childCount).toBe(1)
  expect(view.state.doc.textContent).toBe('before  middle after')
  view.dispatch(view.state.tr.setSelection(TextSelection.create(view.state.doc, 9, 15)))
  paste(controller, 'https://example.com')
  expect(controller.getMarkdown()).toContain('[middle](https://example.com)')
  expect(undoDepth(view.state)).toBe(2)
  expect(controller.execCommand('undo')).toBe(true)
  expect(controller.getMarkdown()).toBe('before  middle after')
})

it('清洗 Markdown 原文中的 HTML 块，保留围栏内的 HTML 源码', () => {
  const { controller } = controllerFixture('')
  paste(controller, '# Title\n\n<div><b>visible</b><script>discard</script></div>\n\n```html\n<div>literal</div>\n```')
  const { doc } = controller.editor.state
  expect(doc.content.content.map(node => node.type.name)).toEqual(['heading', 'paragraph', 'codeBlock'])
  expect(doc.child(1).firstChild?.marks[0]?.type.name).toBe('bold')
  expect(doc.lastChild?.textContent).toBe('<div>literal</div>')
})

it.each([
  '<div data-vscode-editor-data="{}"><span style="color: red">example</span></div>',
  '<meta name="vscode-editor-data"><pre><code><span># Head</span></code></pre>',
  '<div style="font-family: Menlo"><span style="color: red"># Head</span><br>- item</div>',
  '<div style="font-family: Consolas; white-space: pre-wrap"># Head<br>- item</div>',
])('从编辑器包装 %s 解析 Markdown 源码', html => {
  const { controller } = controllerFixture('')
  paste(controller, '# Head\n\n- item', html)
  expect(controller.editor.state.doc.content.content.map(node => node.type.name)).toEqual(['heading', 'bulletList'])
})

it('识别 VS Code 的剪贴板数据类型', () => {
  const { controller } = controllerFixture('')
  paste(controller, '# Head', '<div># Head</div>', { 'vscode-editor-data': '{}' })
  expect(controller.editor.state.doc.firstChild?.type.name).toBe('heading')
})

it.each([
  ['1. See below', '<p>1. See below</p>'],
  ['# 话题', '<p># 话题</p>'],
  ['- 需要带上证件', '<p class="MsoNormal"><span>- 需要带上证件</span></p>'],
  ['# Topic', '<div style="white-space: pre-wrap"># Topic</div>'],
  ['**注意**', '<div>**注意**</div>'],
])('保留正文 HTML 中的字面分隔符 %s', (text, html) => {
  const { controller } = controllerFixture('')
  paste(controller, text, html)
  expect(controller.editor.getJSON()).toEqual({
    type: 'doc',
    content: [{ type: 'paragraph', content: [{ type: 'text', text }] }],
  })
  expect(controller.getMarkdown()).toBe(text)
})

it('粘贴 Markdown 源码时保留显式反斜杠转义', () => {
  const { controller } = controllerFixture('')
  paste(controller, '\\# 话题')
  const paragraph = controller.editor.state.doc.firstChild
  expect(paragraph?.type.name).toBe('paragraph')
  expect(paragraph?.textContent).toBe('# 话题')
  expect(paragraph?.firstChild?.marks[0]?.type.name).toBe('markdownEscape')
  expect(controller.getMarkdown()).toBe('\\# 话题')
})

it.each([
  '<pre>const a = 1</pre>',
  '<pre style="font-family: monospace"><span style="color: red">const</span> a = 1</pre>',
])('网页预格式化文本 %s 保留为代码块', html => {
  const { controller } = controllerFixture('')
  paste(controller, 'const a = 1', html)
  expect(controller.editor.state.doc.firstChild?.type.name).toBe('codeBlock')
  expect(controller.getMarkdown()).toBe('```\nconst a = 1\n```')
})

it('过滤变形协议和 HTML 数据链接，保留显示文本', () => {
  const { controller } = controllerFixture('')
  paste(controller, '', '<p><a href="jav&#x0A;ascript:invalid()">link</a> ' +
    '<a href="data:text/html,example">data</a> <img src="data:text/html,example" alt="image"></p>')
  expect(controller.getMarkdown()).toBe('link data image')
  expect(controller.editor.state.doc.firstChild?.firstChild?.marks).toEqual([])
})

it('列表保留项目之间的直属文本和块，后续编号接续', () => {
  const { controller } = controllerFixture('')
  paste(controller, '', '<ol start="4"><li>First</li>Note<div><b>Details</b></div><li>Second</li></ol>')
  const { doc } = controller.editor.state
  expect(doc.content.content.map(node => [node.type.name, node.textContent])).toEqual([
    ['orderedList', 'First'], ['paragraph', 'Note'], ['paragraph', 'Details'], ['orderedList', 'Second'],
  ])
  expect(doc.lastChild?.attrs.start).toBe(5)
})

it('URI 剪贴板回退去掉末尾换行，保留选区链接语义', () => {
  const { controller } = controllerFixture('link')
  const { view } = controller.editor
  view.dispatch(view.state.tr.setSelection(TextSelection.create(view.state.doc, 1, 5)))
  paste(controller, '', '', { 'text/uri-list': 'https://example.com/x\r\n' })
  expect(controller.getMarkdown()).toBe('[link](https://example.com/x)')
})

it('清洗飞书、Notion 和网页的结构及浏览器剪贴板元数据', () => {
  const { controller } = controllerFixture('')
  paste(controller, '# plain fallback', `
    <!--StartFragment--><meta name="generator" content="test">
    <div class="notion" data-id="abc" data-pm-slice="0 0 []" style="color: red">
      <h2>Heading&nbsp;space</h2>
      <noscript><p>discard</p></noscript><style>.test { color: red; }</style>
      <svg><text>discard</text></svg><script>discard()</script><span></span><div> </div>
      <p><u>under</u> <font color="red">font</font><br><a href="https://example.com">link</a>
        <img src="image.png" alt="pic" title="Photo"><s>gone</s> <code>code</code>
        <a href="javascript:discard()">safe</a><img src="javascript:discard()" alt="alt"></p>
      <blockquote><div>Quote</div></blockquote>
      <ul><li><input checked type="checkbox">Done<ul><li><input type="checkbox">Next</li></ul></li><li>Bullet</li></ul>
      <ol start="4"><li>Four</li></ol>
      <pre><code class="language-js">const value = 1;<br>  value;<script>discard()</script></code></pre>
      <table><thead><tr><th align="right">A</th><th>B</th></tr></thead>
        <tbody><tr><td><p>x<br>z</p><p><b>again</b></p></td><td>y</td></tr></tbody></table><hr>
    </div><!--EndFragment-->`)
  const { doc } = controller.editor.state
  expect(doc.content.content.map(node => node.type.name)).toEqual([
    'heading', 'paragraph', 'blockquote', 'taskList', 'bulletList', 'orderedList', 'codeBlock', 'table', 'horizontalRule',
  ])
  const markdown = controller.getMarkdown()
  for (const text of ['## Heading space', 'under font', '![pic](image.png "Photo")', '~~gone~~', '`code`',
    '> Quote', '- [x] Done', '- [ ] Next', '4. Four', '```js\nconst value = 1;\n  value;\n```']) {
    expect(markdown).toContain(text)
  }
  expect(doc.child(7).firstChild?.firstChild?.attrs.align).toBe('right')
  expect(markdown).toContain('x z **again**')
  expect(markdown.match(/<br>/g)).toBeNull()
  expect(markdown).not.toMatch(/discard|javascript:|plain fallback/)
  expect(markdown).not.toMatch(dirtyHTML)
})

it('保留 Word 与 Google Docs 用 CSS 表达的粗体、斜体和删除线', () => {
  const { controller } = controllerFixture('')
  paste(controller, '', `<b id="docs-internal-guid-123" style="font-weight: normal">
    <p class="MsoNormal"><span style="font-weight: 600">bold</span>
      <span style="font-style: italic"><font face="Arial">italic</font></span>
      <span style="text-decoration: line-through">strike</span><o:p>&nbsp;</o:p></p>
    <div>next</div>
  </b>`)
  expect(controller.getMarkdown()).toBe('**bold** *italic* ~~strike~~\n\nnext')
})

it('空剪贴板清洗后不改动文档或历史', () => {
  const { controller } = controllerFixture('keep')
  paste(controller, '', '<!--StartFragment--><script>discard()</script><svg><text>discard</text></svg><div> </div>')
  expect(controller.getMarkdown()).toBe('keep')
  expect(undoDepth(controller.editor.state)).toBe(0)
})

it('只带 HTML 的行内选区在段内保留格式', () => {
  const { controller } = controllerFixture('before after')
  const { view } = controller.editor
  view.dispatch(view.state.tr.setSelection(TextSelection.create(view.state.doc, 8)))
  paste(controller, '', '<b>bold</b> <i>then</i> ')
  expect(view.state.doc.childCount).toBe(1)
  expect(view.state.doc.firstChild?.child(1)?.marks[0]?.type.name).toBe('bold')
  expect(view.state.doc.firstChild?.child(3)?.marks[0]?.type.name).toBe('italic')
})

it('代码块内只插入原始纯文本并规范换行', () => {
  const { controller } = controllerFixture('```ts\nold\n```')
  const { view } = controller.editor
  view.dispatch(view.state.tr.setSelection(TextSelection.create(view.state.doc, 1, 4)))
  paste(controller, '# title\r\n**literal**\rmore', '<h1>Wrong</h1>')
  expect(view.state.doc.firstChild?.textContent).toBe('# title\n**literal**\nmore')
  expect(controller.getMarkdown()).toBe('```ts\n# title\n**literal**\nmore\n```')
})

it('行内代码按字面粘贴并继承代码标记', () => {
  const { controller } = controllerFixture('`old` tail')
  const { view } = controller.editor
  view.dispatch(view.state.tr.setSelection(TextSelection.create(view.state.doc, 2)))
  paste(controller, '**x**', '<b>wrong</b>')
  expect(view.state.doc.firstChild?.firstChild?.text).toBe('o**x**ld')
  expect(view.state.doc.firstChild?.firstChild?.marks[0]?.type.name).toBe('code')
})

it('显式匹配样式保留 Markdown 字符，校验文档版本且可一次撤销', () => {
  const { controller } = controllerFixture('')
  const { view } = controller.editor
  view.focus()
  const text = '# literal\r\n**text**'
  expect(controller.pastePlainText(text, 999)).toBe(false)
  expect(controller.pastePlainText(text, 1)).toBe(true)
  expect(view.state.doc.content.content.map(node => node.type.name)).toEqual(['paragraph', 'paragraph'])
  expect(view.state.doc.lastChild?.textContent).toBe('**text**')
  expect(view.state.doc.lastChild?.firstChild?.marks).toEqual([])
  expect(controller.execCommand('undo')).toBe(true)
  expect(controller.getMarkdown()).toBe('')
  paste(controller, text)
  expect(view.state.doc.child(0).type.name).toBe('heading')
})

it('任务复选框聚焦时支持原生匹配样式', () => {
  const { controller } = controllerFixture('- [ ] task')
  const { view } = controller.editor
  const checkbox = view.dom.querySelector<HTMLInputElement>('input[type=checkbox]')!
  checkbox.focus()
  expect(document.activeElement).toBe(checkbox)
  expect(view.hasFocus()).toBe(false)
  expect(controller.pastePlainText('**literal**', 1)).toBe(true)
  expect(view.state.doc.textContent).toBe('**literal**task')
})

it('未完成的组合键事件不会改变后续普通粘贴的解析方式', () => {
  const { controller } = controllerFixture('')
  const { view } = controller.editor
  view.dom.dispatchEvent(new KeyboardEvent('keydown', { key: 'V', metaKey: true, shiftKey: true, bubbles: true }))
  paste(controller, '# Heading')
  expect(view.state.doc.firstChild?.type.name).toBe('heading')
})

it('只读模式拒绝普通粘贴和原生匹配样式', () => {
  const { controller } = controllerFixture('keep', { mode: 'readonly' })
  expect(sendPaste(controller, '# changed')).toBe(false)
  expect(controller.pastePlainText('changed', 1)).toBe(false)
  expect(controller.getMarkdown()).toBe('keep')
  expect(undoDepth(controller.editor.state)).toBe(0)
})

it('IME 组字期间粘贴管线不提交事务', () => {
  const { controller } = controllerFixture('keep')
  const { view } = controller.editor
  view.dom.dispatchEvent(new CompositionEvent('compositionstart', { bubbles: true }))
  expect(view.composing).toBe(true)
  expect(sendPaste(controller, '# changed', '<h1>Changed</h1>')).toBe(false)
  expect(controller.pastePlainText('changed', 1)).toBe(false)
  expect(controller.getMarkdown()).toBe('keep')
  expect(undoDepth(view.state)).toBe(0)
})

it.each([
  ['# heading\n\n- item', '', ['heading', 'bulletList']],
  ['', '<h2>Heading</h2><p><b>Body</b></p>', ['heading', 'paragraph']],
  ['plain', '', ['paragraph']],
])('虚拟文末将 %s %s 追加为真实块并独立撤销', (text, html, expected) => {
  const { controller } = controllerFixture('First\n\n---')
  const { view } = controller.editor
  appendToLastTextblock(controller, '!')
  focusDocumentEnd(view)
  const previous = controller.getMarkdown()
  paste(controller, text, html)
  expect(view.state.doc.content.content.slice(2).map(node => node.type.name)).toEqual(expected)
  expect(undoDepth(view.state)).toBe(2)
  expect(controller.execCommand('undo')).toBe(true)
  expect(controller.getMarkdown()).toBe(previous)
})

it('Taro 内部复制与粘贴往返保留所有常规结构', () => {
  const { controller: source } = controllerFixture(blocks)
  const { view } = source.editor
  view.dispatch(view.state.tr.setSelection(new AllSelection(view.state.doc)))
  const { text, dom } = view.serializeForClipboard(view.state.selection.content())
  const { controller } = controllerFixture('')
  paste(controller, text, dom.innerHTML)
  expect(controller.editor.getJSON()).toEqual(source.editor.getJSON())
  expect(controller.getMarkdown()).not.toMatch(dirtyHTML)
})

it('Taro 内部复制与粘贴往返保留 Mermaid、数学块和脚注原文', () => {
  const markdown = [
    'Reference[^note] and $x$.', '```mermaid\ngraph LR\nA --> B\n```',
    '$$\nx^2 + y^2\n$$', '[^note]: Example',
  ].join('\n\n')
  const { controller: source } = controllerFixture(markdown)
  const { view } = source.editor
  expect(view.state.doc.content.content.map(node => node.type.name)).toEqual([
    'paragraph', 'mermaidOrMathFence', 'mathBlock', 'footnoteDefinition',
  ])
  view.dispatch(view.state.tr.setSelection(new AllSelection(view.state.doc)))
  const { text, dom } = view.serializeForClipboard(view.state.selection.content())
  const { controller } = controllerFixture('')
  paste(controller, text, dom.innerHTML)
  expect(controller.editor.getJSON()).toEqual(source.editor.getJSON())
  expect(controller.getMarkdown()).toBe(markdown)
})

it('复制单元格并粘贴到选定表格，整次替换可独立撤销', () => {
  const original = '| A | B |\n| ---: | :--- |\n| C | D |'
  const { controller } = controllerFixture(original)
  const { view } = controller.editor
  const cells: number[] = []
  view.state.doc.descendants((node, pos) => {
    if (['cell', 'header_cell'].includes(node.type.spec.tableRole)) cells.push(pos)
  })
  view.dispatch(view.state.tr.setSelection(CellSelection.create(view.state.doc, cells[2]!, cells[3]!)))
  const { text, dom } = view.serializeForClipboard(view.state.selection.content())
  expect(text).toBe('C\tD')
  expect(dom.querySelectorAll('table td')).toHaveLength(2)
  view.dispatch(view.state.tr.setSelection(CellSelection.create(view.state.doc, cells[0]!, cells[1]!)))
  paste(controller, text, dom.innerHTML)
  expect(view.state.doc.firstChild?.firstChild?.textContent).toBe('CD')
  expect(view.state.doc.firstChild?.firstChild?.children.map(cell => cell.type.name))
    .toEqual(['tableHeader', 'tableHeader'])
  expect(view.state.doc.firstChild?.firstChild?.children.map(cell => cell.attrs.align))
    .toEqual(['right', 'left'])
  expect(undoDepth(view.state)).toBe(1)
  expect(controller.execCommand('undo')).toBe(true)
  expect(controller.getMarkdown()).toBe(original)
})

it('表格粘贴异常后仍可分发编辑事务', () => {
  const original = '| A | B |\n| --- | --- |\n| C | D |'
  const { controller } = controllerFixture(original)
  const { editor } = controller
  const { view } = editor
  const table = view.state.doc.firstChild!
  const firstCell = 2 + TableMap.get(table).map[0]!
  view.dispatch(view.state.tr.setSelection(TextSelection.create(view.state.doc, firstCell + 1)))
  const failure = new Error('Table paste failed')
  const map = vi.spyOn(TableMap, 'get').mockImplementationOnce(() => { throw failure })
  try {
    expect(() => pasteContent(editor, { text: original, event: new Event('paste') as ClipboardEvent })).toThrow(failure)
  } finally {
    map.mockRestore()
  }
  expect(controller.getMarkdown()).toBe(original)
  view.dispatch(view.state.tr.insertText('edit '))
  expect(view.state.doc.textContent).toContain('edit A')
})

it('去掉块末尾的剪贴板占位换行，保留块内换行与格式', () => {
  const { controller } = controllerFixture('')
  paste(controller, '', '<p>first<br><a href="https://example.com">link<br></a> </p>' +
    '<div>middle<br><img src="photo.png">end<br></div><ul><li>item<br></li></ul>')
  const { doc } = controller.editor.state
  expect(doc.child(0).children.map(node => node.type.name)).toEqual(['text', 'hardBreak', 'text'])
  expect(doc.child(0).lastChild?.marks[0]?.type.name).toBe('link')
  expect(doc.child(1).content.size).toBe(0)
  expect(doc.child(2).children.map(node => node.type.name)).toEqual(['text', 'hardBreak', 'image', 'text'])
  expect(doc.child(3).firstChild?.firstChild?.lastChild?.type.name).toBe('text')
})

it('连续的末尾换行仅清理最后一个占位符', () => {
  const { controller } = controllerFixture('')
  paste(controller, '', '<p>first<br><br></p><p>next</p>')
  expect(controller.editor.state.doc.firstChild?.children.map(node => node.type.name)).toEqual(['text', 'hardBreak'])
})

it('单格复制保留行内格式，整表复制保留 Markdown 表头', () => {
  const { controller } = controllerFixture('| A | B |\n| --- | --- |\n| **9** | 14 |')
  const { view } = controller.editor
  const doc = view.state.doc
  const cells = TableMap.get(doc.firstChild!).map.map(pos => pos + 1)
  for (const selection of [
    CellSelection.create(doc, cells[2]!),
    TextSelection.create(doc, cells[2]! + 2, cells[2]! + 3),
  ]) {
    view.dispatch(view.state.tr.setSelection(selection))
    const { text, dom } = view.serializeForClipboard(selection.content())
    expect(text).toBe('**9**')
    expect(dom.querySelector('table')).toBeNull()
    expect(dom.querySelector('strong')?.textContent).toBe('9')
  }
  view.dispatch(view.state.tr.setSelection(CellSelection.create(doc, cells[0]!, cells[3]!)))
  const { text, dom } = view.serializeForClipboard(view.state.selection.content())
  expect(text).toMatch(/\| A +\| B +\|\n\| -+/)
  expect(dom.querySelectorAll('tr')).toHaveLength(2)
})

it('表格中的 TSV 从光标所在格开始，保留空单元格和相邻列', () => {
  const { controller } = controllerFixture('| A | B | C |\n| --- | --- | --- |\n| 1 | 2 | 3 |\n| 4 | 5 | 6 |')
  const { view } = controller.editor
  const table = view.state.doc.firstChild!
  view.dispatch(view.state.tr.setSelection(TextSelection.create(view.state.doc, 3 + TableMap.get(table).map[3]!)))
  paste(controller, 'x\ty\r\n\tz\r\n')
  expect(view.state.doc.firstChild!.children.map(row => row.children.map(cell => cell.textContent)))
    .toEqual([['A', 'B', 'C'], ['x', 'y', '3'], ['', 'z', '6']])
})
