import { readFileSync } from 'node:fs'
import { resolve } from 'node:path'
import { describe, expect, it } from 'vitest'
import { createEditor } from '../src/editor.ts'
import {
  hasUnsafeSourceEdges,
  parseMarkdownEnvelope,
  serializeMarkdownEnvelope,
} from '../src/frontmatter.ts'
import { appendToFirstTextblock, appendToLastTextblock, controllerFixture } from './helpers.ts'

const sampleMarkdown = readFileSync(resolve(process.cwd(), 'src/sample.md'), 'utf8')

describe('文档信封与双基线', () => {
  it('YAML 原始切片、BOM、注释、CRLF 与末尾换行在零编辑时逐字保留', () => {
    const frontmatter = '---\r\n# 保留注释\r\ntitle: "示例"\r\ntags: [one, two]\r\n---\r\n'
    const markdown = `\uFEFF${frontmatter}# 标题\r\n\r\n正文\r\n`
    const { controller } = controllerFixture(markdown)

    expect(controller.getState().dirty).toBe(false)
    expect(controller.getMarkdown()).toBe(markdown)
    expect(parseMarkdownEnvelope(markdown).frontmatter).toMatchObject({
      format: 'yaml',
      raw: frontmatter,
      data: { title: '示例', tags: ['one', 'two'] },
    })
    expect(Object.isFrozen(parseMarkdownEnvelope(markdown).frontmatter?.data)).toBe(true)
  })

  it('编辑其他段落后原样拼回 Frontmatter，并沿用 CRLF 和末尾换行', () => {
    const frontmatter = '---\r\n# comment\r\ntitle: Test\r\n---\r\n'
    const markdown = `\uFEFF${frontmatter}# 标题\r\n\r\n正文\r\n`
    const { controller } = controllerFixture(markdown)
    appendToFirstTextblock(controller, '（修订）')

    const output = controller.getMarkdown()
    expect(controller.getState().dirty).toBe(true)
    expect(output.startsWith(`\uFEFF${frontmatter}`)).toBe(true)
    expect(output).toContain('标题（修订）')
    expect(output).toContain('正文\r\n')
    expect(output.endsWith('\r\n')).toBe(true)
    expect(output).not.toMatch(/(?<!\r)\n/)
  })

  it.each([
    { lineEnding: '\n', trailing: false },
    { lineEnding: '\n', trailing: true },
    { lineEnding: '\r\n', trailing: false },
    { lineEnding: '\r\n', trailing: true },
  ])('编辑后保留行尾 $lineEnding 与 trailing=$trailing', ({ lineEnding, trailing }) => {
    const markdown = `# 标题${lineEnding}${lineEnding}正文${trailing ? lineEnding : ''}`
    const { controller } = controllerFixture(markdown)
    appendToFirstTextblock(controller, '改')
    const output = controller.getMarkdown()
    expect(output.endsWith(lineEnding)).toBe(trailing)
    if (lineEnding === '\r\n') expect(output).not.toMatch(/(?<!\r)\n/)
    expect(output).toContain('标题改')
  })

  it('TOML Frontmatter 提供只读元数据', () => {
    const markdown = '+++\ntitle = "TOML 文档"\n[owner]\nname = "Azusa"\n+++\n\n正文'
    const { controller } = controllerFixture(markdown)
    expect(parseMarkdownEnvelope(markdown).frontmatter).toMatchObject({
      format: 'toml',
      data: { title: 'TOML 文档', owner: { name: 'Azusa' } },
    })
    expect(controller.getMarkdown()).toBe(markdown)
  })

  it('编辑正文后完整还原 Frontmatter 与正文之间的分隔空行', () => {
    const markdown = '---\ntitle: separator\n---\n\n\n# 正文'
    const { controller } = controllerFixture(markdown)
    appendToFirstTextblock(controller, '改')
    expect(controller.getMarkdown()).toBe('---\ntitle: separator\n---\n\n\n# 正文改')
  })

  it('无末尾换行的纯 Frontmatter 在新增正文时自动补充分隔换行', () => {
    const { controller } = controllerFixture('---\ntitle: x\n---')
    appendToFirstTextblock(controller, '新正文')
    expect(controller.getMarkdown()).toBe('---\ntitle: x\n---\n新正文')
  })

  it('未闭合 Frontmatter 被标记且原文逐字保留', () => {
    const markdown = '---\ntitle: broken\n\n正文'
    const { controller } = controllerFixture(markdown)
    expect(parseMarkdownEnvelope(markdown).hasUnclosedFrontmatter).toBe(true)
    expect(controller.getMarkdown()).toBe(markdown)
  })

  it('未闭合的块级数学语法被标记为不安全边界', () => {
    expect(hasUnsafeSourceEdges(parseMarkdownEnvelope('$$\n\int_0^1 x^2\,dx\n\n正文').body)).toBe(true)
  })

  it('源码模式下编辑后恢复原文档 CRLF 风格', () => {
    const markdown = '---\r\ntitle: CRLF\r\n---\r\n\r\n# 标题\r\n\r\n正文\r\n'
    const { controller, source } = controllerFixture(markdown)
    controller.setMode('source')
    source.value += '修订'
    source.dispatchEvent(new Event('input'))
    const output = controller.getMarkdown()
    expect(controller.getState().dirty).toBe(true)
    expect(output.startsWith('---\r\ntitle: CRLF\r\n---\r\n')).toBe(true)
    expect(output.endsWith('正文\r\n修订')).toBe(true)
    expect(output).not.toMatch(/(?<!\r)\n/)
  })

  it('Undo 撤回到初始模型后恢复 clean 与磁盘原文', () => {
    const markdown = '# 标题\n\n原始正文'
    const { controller, events } = controllerFixture(markdown)
    appendToFirstTextblock(controller, '改动')
    expect(controller.getState().dirty).toBe(true)
    expect(controller.getMarkdown()).not.toBe(markdown)

    expect(controller.execCommand('undo')).toBe(true)
    expect(controller.getState().dirty).toBe(false)
    expect(controller.getMarkdown()).toBe(markdown)
    expect(events.filter(event => event.type === 'dirtyChanged')).toEqual([
      { type: 'dirtyChanged', payload: { docVersion: 1, dirty: true } },
      { type: 'dirtyChanged', payload: { docVersion: 1, dirty: false } },
    ])
  })
})

describe('相对图片与特殊语法保源', () => {
  it('图片节点保存原始 src、alt、title，显示用 baseUrl 而序列化不改路径', () => {
    const markdown = '![山谷 插图](./images/valley.svg "原始 标题")'
    const { controller, editor } = controllerFixture(markdown, { baseUrl: 'md-asset://documents/' })
    const image = editor.querySelector('img:not(.ProseMirror-separator)')!
    expect(image.getAttribute('src')).toBe('./images/valley.svg')
    expect(image.getAttribute('alt')).toBe('山谷 插图')
    expect(image.getAttribute('title')).toBe('原始 标题')
    expect(document.querySelector('base')?.getAttribute('href')).toBe('md-asset://documents/')

    let attributes: Record<string, unknown> | undefined
    controller.editor.state.doc.descendants(node => {
      if (node.type.name === 'image') attributes = node.attrs
    })
    expect(attributes).toMatchObject({
      src: './images/valley.svg',
      alt: '山谷 插图',
      title: '原始 标题',
    })
    expect(controller.getMarkdown()).toBe(markdown)
  })

  it('未加尖括号且含空格或括号的图片 URL 仍解析为图片并收敛', () => {
    for (const [source, serialized] of [
      ['![图](./assets/a b.png)', '![图](<./assets/a b.png>)'],
      ['![图](./assets/a(b).png)', '![图](<./assets/a(b).png>)'],
    ] as const) {
      const first = createEditor(source)
      const second = createEditor(first.getMarkdown())
      try {
        expect(first.getMarkdown()).toBe(serialized)
        expect(second.getMarkdown()).toBe(serialized)
        expect(second.getJSON()).toEqual(first.getJSON())
        expect(first.getJSON().content?.[0]?.content?.[0]?.type).toBe('image')
      } finally {
        first.destroy()
        second.destroy()
      }
    }
  })

  it('TeX、math/mermaid 围栏、HTML 与脚注在编辑其他段落后不丢源码', () => {
    const rawBlocks = [
      ['mathBlock', '$$\n\\int_0^1 x^2\\,dx = \\frac{1}{3}\n$$'],
      ['mermaidOrMathFence', '```math\nx = \\sqrt{2}\n```'],
      ['mermaidOrMathFence', '````mermaid\nflowchart LR\n  A --> B\n````'],
      ['htmlBlock', '<div class="callout">\n  <span>原始 HTML</span>\n</div>'],
      ['footnoteDefinition', '[^note]: 脚注第一行。\n  第二行续行。\n    更深缩进仍属于定义。'],
    ] as const
    const body = [
      '$E = mc^2 + a_b$',
      '行内 <kbd data-key="⌘">Command</kbd> 与引用[^note]。',
      ...rawBlocks.map(([, raw]) => raw),
      '结尾段落。',
    ].join('\n\n')
    const markdown = `# 保源测试\n\n${body}`
    const { controller, editor } = controllerFixture(markdown)
    expect(hasUnsafeSourceEdges(parseMarkdownEnvelope(markdown).body)).toBe(false)
    expect(controller.editor.getMarkdown()).toBe(markdown)
    expect(Array.from(editor.querySelectorAll('pre[data-raw-kind]'), block => [
      block.getAttribute('data-raw-kind'), block.querySelector('code')?.textContent,
    ])).toEqual(rawBlocks)
    expect(controller.editor.getJSON().content?.filter(node => node.attrs?.raw !== undefined)
      .map(node => [node.type, node.attrs?.raw])).toEqual(rawBlocks)

    appendToFirstTextblock(controller, '（仅编辑标题）')
    const output = controller.getMarkdown()
    expect(output).toBe(`# 保源测试（仅编辑标题）\n\n${body}`)
    const { controller: reopened } = controllerFixture(output)
    expect(reopened.editor.getJSON()).toEqual(controller.editor.getJSON())
  })

  it('普通图片和特殊节点的重复序列化保持稳定', () => {
    const markdown = '前文 $x_1$ <span class="x">HTML</span>[^a]。\n\n[^a]: 定义\n\n![alt](../asset.png)'
    const first = createEditor(markdown)
    const second = createEditor(first.getMarkdown())
    try {
      expect(second.getJSON()).toEqual(first.getJSON())
      expect(second.getMarkdown()).toBe(first.getMarkdown())
      expect(first.getMarkdown()).toContain('$x_1$')
      expect(first.getMarkdown()).toContain('<span class="x">')
      expect(first.getMarkdown()).toContain('![alt](../asset.png)')
    } finally {
      first.destroy()
      second.destroy()
    }
  })
})

describe('整篇样例保真', () => {
  it('末尾修改一个字只改变最后一行，二次编辑立即收敛', () => {
    const { controller } = controllerFixture(sampleMarkdown)
    appendToLastTextblock(controller, '。')
    const firstOutput = controller.getMarkdown()
    const beforeLines = sampleMarkdown.split('\n')
    const afterLines = firstOutput.split('\n')
    expect(afterLines).toHaveLength(beforeLines.length)
    const changedIndex = beforeLines.length - (beforeLines.at(-1) === '' ? 2 : 1)
    afterLines.forEach((line, index) => {
      expect(line).toBe(index === changedIndex ? `${beforeLines[index]}。` : beforeLines[index])
    })

    const { controller: reopened } = controllerFixture(firstOutput)
    appendToLastTextblock(reopened, '！')
    const secondLines = reopened.getMarkdown().split('\n')
    secondLines.forEach((line, index) => {
      expect(line).toBe(index === changedIndex ? `${afterLines[index]}！` : afterLines[index])
    })
    expect(hasUnsafeSourceEdges(parseMarkdownEnvelope(secondLines.join('\n')).body)).toBe(false)
  })
})

describe('信封纯函数', () => {
  it('序列化空正文不会擅自添加末尾换行', () => {
    const envelope = parseMarkdownEnvelope('---\ntitle: empty\n---\n')
    expect(serializeMarkdownEnvelope(envelope, '')).toBe('---\ntitle: empty\n---\n')
  })

  it('列表和引用前缀围栏中的箭头与数学定界符不参与安全检查', () => {
    expect(hasUnsafeSourceEdges('- ```mermaid\n  A --> B\n  ```')).toBe(false)
    expect(hasUnsafeSourceEdges('> ```sql\n> SELECT 1;\n> ```')).toBe(false)
    expect(hasUnsafeSourceEdges('> - ```text\n>   $$\n>   ```')).toBe(false)
    expect(hasUnsafeSourceEdges('> ```text\n> ```\n\n$$')).toBe(true)
    expect(hasUnsafeSourceEdges(parseMarkdownEnvelope(sampleMarkdown).body)).toBe(false)
  })

  it('列表内围栏代码块中的仅空白行在编辑其他段落后原样保留', () => {
    const markdown = '### 标题\n\n- item\n\n  ```python\n  s = """\n     \n  """\n  ```\n\n结尾'
    const { controller } = controllerFixture(markdown)
    appendToFirstTextblock(controller, '!')
    expect(controller.getMarkdown()).toBe(
      '### 标题!\n\n- item\n\n  ```python\n  s = """\n     \n  """\n  ```\n\n结尾',
    )
  })

  it('行内代码与转义括号中的嵌套链接写法不会误触发源码降级', () => {
    const markdown = '示例 `[[a](b)](c)` 以及转义 \\[\\[a](b)](c)。'
    const { controller } = controllerFixture(markdown)
    expect(controller.getState().mode).toBe('wysiwyg')
    expect(controller.getMarkdown()).toBe(markdown)
  })
})

describe('局部富文本编辑', () => {
  it('只替换编辑过的块，保留围栏、原始块及块间空白', () => {
    const tail = '\r\n \r\n~~~js title="demo"\nconsole.log(1)\r\n~~~~\n\n\n<div>原文</div>\r\n\r\n* 原列表\n\n'
    const markdown = '正文' + tail
    const { controller } = controllerFixture(markdown)
    expect(controller.getMarkdown()).toBe(markdown)
    appendToFirstTextblock(controller, '!')
    expect(controller.getMarkdown()).toBe('正文!' + tail)
    expect(controller.execCommand('undo')).toBe(true)
    expect(controller.getMarkdown()).toBe(markdown)
    expect(controller.getState().dirty).toBe(false)
  })
})

describe('完整 Markdown 语法块', () => {
  it('代码块内部编辑保留围栏及 info string，并在出现闭合标记时加长', () => {
    const markdown = '  ~~~~ js title="demo"  \n  original\n  ~~~~~  \n\n* Tail'
    const { controller } = controllerFixture(markdown)
    appendToFirstTextblock(controller, '\n~~~~~~')
    expect(controller.getMarkdown()).toBe(
      '  ~~~~~~~ js title="demo"  \n  original\n  ~~~~~~\n  ~~~~~~~  \n\n* Tail',
    )
    expect(controller.execCommand('undo')).toBe(true)
    expect(controller.getMarkdown()).toBe(markdown)
  })

  it('保留引用定义和引用拼写，即使引用的标签紧随定义', () => {
    const markdown = 'First\r\n\r\n[ref]: /url "Title"\n\n[ref]\r\n\r\n* Tail'
    const { controller } = controllerFixture(markdown)
    appendToFirstTextblock(controller, '!')
    expect(controller.getMarkdown()).toBe(markdown.replace('First', 'First!'))
  })

  it('合并列表时导出完整容器并保留两边原文', () => {
    const markdown = 'Head\n\n* one\n\nBetween\n\n+ two\n\n\n~~~sh\nls\n~~~'
    const { controller } = controllerFixture(markdown)
    const { state, view } = controller.editor
    const firstList = state.doc.child(1)
    const secondList = state.doc.child(3)
    const from = state.doc.child(0).nodeSize
    const to = from + firstList.nodeSize + state.doc.child(2).nodeSize + secondList.nodeSize
    view.dispatch(state.tr.replaceWith(from, to, firstList.copy(firstList.content.append(secondList.content))))
    expect(controller.getMarkdown()).toBe('Head\n\n* one\n* two\n\n\n~~~sh\nls\n~~~')
    expect(controller.execCommand('undo')).toBe(true)
    expect(controller.getMarkdown()).toBe(markdown)
  })

  it('改掉分隔相邻段落的标题时，保留两行正文', () => {
    const { controller } = controllerFixture('# Head\nParagraph')
    controller.editor.commands.setParagraph()
    expect(controller.getMarkdown()).toBe('Head\nParagraph')
  })

  it('在两个块之间新增空段落时序列化空行', () => {
    const { controller } = controllerFixture('First\n\nSecond')
    const { state, view } = controller.editor
    view.dispatch(state.tr.insert(state.doc.firstChild!.nodeSize, state.schema.nodes.paragraph!.create()))
    expect(controller.getMarkdown()).toBe('First\n\n\nSecond')
  })
})

it('拆分列表后保留相邻语法块和分隔空行', () => {
  const markdown = 'Head\r\n \r\n* one\r\n* two\n* three\r\n\r\n\r\n~~~sh\nls\n~~~'
  const { controller } = controllerFixture(markdown)
  const { state, view } = controller.editor
  const list = state.doc.child(1)
  const from = state.doc.firstChild!.nodeSize
  view.dispatch(state.tr.replaceWith(from, from + list.nodeSize, [
    list.copy(list.content.cut(0, list.firstChild!.nodeSize)),
    state.schema.nodes.paragraph!.create(null, state.schema.text('Between')),
    list.copy(list.content.cut(list.firstChild!.nodeSize)),
  ]))
  expect(controller.getMarkdown()).toBe(
    'Head\r\n \r\n* one\r\n\r\nBetween\r\n\r\n* two\r\n* three\r\n\r\n\r\n~~~sh\nls\n~~~',
  )
})

it('移动整个语法块时保留移动块和跨过块的原文', () => {
  const markdown = 'First\n\n~~~sh title=x\nls\n~~~~\n\n* list\n\n> quote\n\nLast'
  const { controller } = controllerFixture(markdown)
  const { state, view } = controller.editor
  const [first, code, list, quote] = [state.doc.child(0), state.doc.child(1), state.doc.child(2), state.doc.child(3)]
  const from = first.nodeSize
  view.dispatch(state.tr.replaceWith(from, from + code.nodeSize + list.nodeSize + quote.nodeSize, [list, quote, code]))
  expect(controller.getMarkdown()).toBe('First\n\n* list\n\n> quote\n\n~~~sh title=x\nls\n~~~~\n\nLast')
})

it('编辑相邻列表时保留用于区分容器的列表标记', () => {
  const markdown = '* first\n\n- second'
  const { controller } = controllerFixture(markdown)
  appendToFirstTextblock(controller, '!')
  expect(controller.getMarkdown()).toBe('* first!\n\n- second')
  const reopened = controllerFixture(controller.getMarkdown()).controller
  expect(reopened.editor.state.doc.childCount).toBe(2)
})

it('多次重载并编辑表格时保留两侧原始分隔空白', () => {
  const before = 'Before\r\n \r\n'
  const after = '\n\nAfter'
  const { controller } = controllerFixture(before + '| a | b |\r\n| - | - |\r\n| 1 | 2 |' + after)

  for (let version = 2; version <= 4; version += 1) {
    const { state, view } = controller.editor
    const previous = '1'.repeat(version - 1)
    state.doc.descendants((node, pos) => {
      if (node.isText && node.text === previous) view.dispatch(state.tr.insertText('1', pos + previous.length))
    })
    const markdown = controller.getMarkdown()
    expect(markdown.startsWith(before + '|')).toBe(true)
    expect(markdown.endsWith('|' + after)).toBe(true)
    controller.loadDocument({ markdown, docVersion: version })
    expect(controller.editor.state.doc.child(1).textContent).toBe('ab' + '1'.repeat(version) + '2')
  }
})

it.each([
  ['', 'B!', ''],
  ['\n', 'B!', '\n'],
  ['\n\n', 'B\n\n!', ''],
  ['\n\n   ', 'B\n\n   \n!', ''],
  ['\n\n\n\n', 'B\n\n\n\n!', ''],
  ['\r\n\n\r\n\r\n', 'B\r\n\n\r\n\r\n!', ''],
])('文末续写只使用一次原始空行 %j', (tail, body, ending) => {
  const prefix = 'A\n\n'
  const { controller } = controllerFixture(prefix + 'B' + tail)
  appendToLastTextblock(controller, '!')
  const markdown = controller.getMarkdown()
  expect(markdown).toBe(prefix + body + ending)
  controller.loadDocument({ markdown, docVersion: 2 })
  appendToLastTextblock(controller, '?')
  expect(controller.getMarkdown()).toBe(prefix + body + '?' + ending)
})

it('文末空段按 Enter 后重载再续写，保留新增的空段且不复制尾部空行', () => {
  const markdown = 'A\n\nB\n\n\n\n'
  const { controller } = controllerFixture(markdown)
  const { commands, state } = controller.editor
  commands.setTextSelection(state.doc.content.size - 1)
  expect(commands.keyboardShortcut('Enter')).toBe(true)
  const saved = controller.getMarkdown()
  expect(saved).toBe(markdown + '\n')
  controller.loadDocument({ markdown: saved, docVersion: 2 })
  appendToLastTextblock(controller, 'Q')
  expect(controller.getMarkdown()).toBe(saved + 'Q')
  const continued = controller.getMarkdown()
  controller.loadDocument({ markdown: continued, docVersion: 3 })
  appendToLastTextblock(controller, 'R')
  expect(controller.getMarkdown()).toBe(saved + 'QR')
})

it('文末新增块与没有末尾换行的引用定义分行', () => {
  const markdown = 'Body\n\n[ref]: /url'
  const { controller } = controllerFixture(markdown)
  const { state, view } = controller.editor
  const blank = state.schema.nodes.paragraph!.create()
  const paragraph = state.schema.nodes.paragraph!.create(null, state.schema.text('Q'))
  view.dispatch(state.tr.insert(state.doc.content.size, [blank, paragraph]))
  expect(controller.getMarkdown()).toBe(markdown + '\nQ')
})

it.each(['', 'First', 'First\r\n', 'First\n\nLast'])('连续回车后用纯换行还原空段落 %j', markdown => {
  const { controller } = controllerFixture(markdown)
  controller.editor.commands.setTextSelection(1)
  for (let i = 0; i < 4; i++) expect(controller.editor.commands.splitBlock()).toBe(true)
  const doc = controller.editor.getJSON()
  const saved = controller.getMarkdown()
  expect(saved).toBe((markdown.includes('\r') ? '\r\n' : '\n').repeat(4) + markdown)
  controller.loadDocument({ markdown: saved, docVersion: 2 })
  expect(controller.editor.getJSON()).toEqual(doc)
})

it('新增正文与文末空段落一起保存并重开', () => {
  const { controller } = controllerFixture('')
  controller.editor.commands.insertContent('A')
  for (let i = 0; i < 5; i++) controller.editor.commands.splitBlock()
  const saved = controller.getMarkdown()
  expect(saved).toBe('A' + '\n'.repeat(5))
  const doc = controller.editor.getJSON()
  controller.loadDocument({ markdown: saved, docVersion: 2 })
  expect(controller.editor.getJSON()).toEqual(doc)
})

it.each([
  ['A\n\n\n\n\n\n\n\nB', 6, 'A\n\nX\n\n\n\n\n\nB'],
  ['\n\n\n\n\n\nA', 5, '\n\nX\n\n\n\nA'],
  ['- A\n\n\n\n\n\nB', 8, '- A\n\nX\n\n\n\nB'],
  ['A\n\n\n\n\n\n', 6, 'A\n\nX\n\n\n\n'],
])('在已有空段落里输入不重复添加换行 %j', (markdown, pos, expected) => {
  const { controller } = controllerFixture(markdown)
  const { state, view } = controller.editor
  view.dispatch(state.tr.insertText('X', pos))
  expect(controller.getMarkdown()).toBe(expected)
  const doc = controller.editor.getJSON()
  controller.loadDocument({ markdown: expected, docVersion: 2 })
  expect(controller.editor.getJSON()).toEqual(doc)
})
