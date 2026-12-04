import { undoDepth } from '@tiptap/pm/history'
import { AllSelection, TextSelection } from '@tiptap/pm/state'
import { CellSelection } from '@tiptap/pm/tables'
import { expect, it } from 'vitest'
import { focusDocumentEnd } from '../src/end-of-document.ts'
import { appendToLastTextblock, controllerFixture } from './helpers.ts'

function paste(controller: ReturnType<typeof controllerFixture>['controller'], text = '', html = '') {
  const event = new Event('paste', { bubbles: true, cancelable: true })
  Object.defineProperty(event, 'clipboardData', {
    value: { getData: (type: string) => ({ 'text/plain': text, 'text/html': html })[type] ?? '' },
  })
  controller.editor.view.dom.dispatchEvent(event)
  expect(event.defaultPrevented).toBe(true)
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
  'codeBlock', 'table', 'horizontalRule', 'paragraph', 'paragraph',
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
  '<div style="font-family: Menlo"><span>example</span></div>',
  '<div><span># Head</span></div><div><span>- item</span></div>',
  '<pre><span class="highlight"># Head</span></pre>',
])('从编辑器包装 %s 解析 Markdown 源码', html => {
  const { controller } = controllerFixture('')
  paste(controller, '# Head\n\n- item', html)
  expect(controller.editor.state.doc.content.content.map(node => node.type.name)).toEqual(['heading', 'bulletList'])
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

it('复制单元格并粘贴到选定表格，整次替换可独立撤销', () => {
  const original = '| A | B |\n| --- | --- |\n| C | D |'
  const { controller } = controllerFixture(original)
  const { view } = controller.editor
  const cells: number[] = []
  view.state.doc.descendants((node, pos) => {
    if (['cell', 'header_cell'].includes(node.type.spec.tableRole)) cells.push(pos)
  })
  view.dispatch(view.state.tr.setSelection(CellSelection.create(view.state.doc, cells[2]!, cells[3]!)))
  const { text, dom } = view.serializeForClipboard(view.state.selection.content())
  expect(dom.querySelector('[data-taro-clipboard]')).not.toBeNull()
  view.dispatch(view.state.tr.setSelection(CellSelection.create(view.state.doc, cells[0]!, cells[1]!)))
  paste(controller, text, dom.innerHTML)
  expect(view.state.doc.firstChild?.firstChild?.textContent).toBe('CD')
  expect(undoDepth(view.state)).toBe(1)
  expect(controller.execCommand('undo')).toBe(true)
  expect(controller.getMarkdown()).toBe(original)
})
