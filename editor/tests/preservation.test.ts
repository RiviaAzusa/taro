import { describe, expect, it } from 'vitest'
import { createEditor } from '../src/editor.ts'
import { parseMarkdownEnvelope, serializeMarkdownEnvelope } from '../src/frontmatter.ts'
import { appendToFirstTextblock, controllerFixture } from './helpers.ts'

describe('文档信封与双基线', () => {
  it('YAML 原始切片、BOM、注释、CRLF 与末尾换行在零编辑时逐字保留', () => {
    const frontmatter = '---\r\n# 保留注释\r\ntitle: "示例"\r\ntags: [one, two]\r\n---\r\n'
    const markdown = `\uFEFF${frontmatter}# 标题\r\n\r\n正文\r\n`
    const { controller } = controllerFixture(markdown)

    expect(controller.getState().dirty).toBe(false)
    expect(controller.getMarkdown()).toBe(markdown)
    expect(controller.getState().frontmatter).toMatchObject({
      format: 'yaml',
      raw: frontmatter,
      data: { title: '示例', tags: ['one', 'two'] },
    })
    expect(Object.isFrozen(controller.getState().frontmatter?.data)).toBe(true)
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
    expect(controller.getState().frontmatter).toMatchObject({
      format: 'toml',
      data: { title: 'TOML 文档', owner: { name: 'Azusa' } },
    })
    expect(controller.getMarkdown()).toBe(markdown)
  })

  it('未闭合 Frontmatter 给出显式非安全能力标记', () => {
    const { controller } = controllerFixture('---\ntitle: broken\n\n正文')
    expect(controller.getState().canRoundtripSafely).toBe(false)
    expect(controller.getMarkdown()).toBe('---\ntitle: broken\n\n正文')
  })

  it('未闭合的块级数学语法会显式降级安全能力标记', () => {
    const { controller } = controllerFixture('$$\n\int_0^1 x^2\,dx\n\n正文')
    expect(controller.getState().canRoundtripSafely).toBe(false)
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

  it('TeX、math/mermaid 围栏、HTML 与脚注在编辑其他段落后不丢源码', () => {
    const constructs = [
      '$E = mc^2 + a_b$',
      '$$\n\\int_0^1 x^2\\,dx = \\frac{1}{3}\n$$',
      '```math\nx = \\sqrt{2}\n```',
      '````mermaid\nflowchart LR\n  A --> B\n````',
      '<div class="callout">\n  <span>原始 HTML</span>\n</div>',
      '行内 <kbd data-key="⌘">Command</kbd> 与引用[^note]。',
      '[^note]: 脚注第一行。\n  第二行续行。\n    更深缩进仍属于定义。',
    ]
    const markdown = `# 保源测试\n\n${constructs.join('\n\n')}\n\n结尾段落。`
    const { controller } = controllerFixture(markdown)
    expect(controller.getState().canRoundtripSafely).toBe(true)
    appendToFirstTextblock(controller, '（仅编辑标题）')
    const output = controller.getMarkdown()
    for (const construct of constructs) expect(output).toContain(construct)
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

describe('信封纯函数', () => {
  it('序列化空正文不会擅自添加末尾换行', () => {
    const envelope = parseMarkdownEnvelope('---\ntitle: empty\n---\n')
    expect(serializeMarkdownEnvelope(envelope, '')).toBe('---\ntitle: empty\n---\n')
  })
})
