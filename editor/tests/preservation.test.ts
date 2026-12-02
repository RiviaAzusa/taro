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
    expect(output.endsWith('正文\r\n修订\r\n')).toBe(true)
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
