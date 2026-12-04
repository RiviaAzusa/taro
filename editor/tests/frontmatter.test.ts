import fixtures from '../../tests/fixtures/rendering/frontmatter_cases.json'
import { describe, expect, it } from 'vitest'
import { appendToFirstTextblock, controllerFixture } from './helpers.ts'

describe('只读 Frontmatter', () => {
  it('在富文本和阅读模式中以两列显示标量、空值和列表', () => {
    const markdown = '---\ntitle: "Draft"\nempty:\nblank: ""\nkeywords: []\ntags: [one, two]\npublished: false\n---\n# Body'
    const { controller, frontmatter } = controllerFixture(markdown)
    for (const mode of ['wysiwyg', 'readonly'] as const) {
      controller.setMode(mode)
      expect(frontmatter.hidden).toBe(false)
      expect([...frontmatter.querySelectorAll('tr')].map(row =>
        [...row.cells].map(cell => cell.textContent),
      )).toEqual([
        ['title', 'Draft'], ['empty', '—'], ['blank', '—'], ['keywords', '—'],
        ['tags', 'onetwo'], ['published', 'false'],
      ])
      expect([...frontmatter.querySelectorAll('.md-fm-pill')].map(pill => pill.textContent)).toEqual(['one', 'two'])
      expect(frontmatter.querySelector('input, textarea, button, details, [contenteditable]')).toBeNull()
    }
    controller.setMode('source')
    expect(frontmatter.hidden).toBe(true)
    expect(controller.getMarkdown()).toBe(markdown)
  })

  it.each(['# Body', '---\n---\n\n# Body'])('没有属性时不占据版面（%j）', markdown => {
    const { controller, frontmatter } = controllerFixture(markdown)
    expect(frontmatter.hidden).toBe(true)
    expect(frontmatter.childElementCount).toBe(0)
    expect(controller.getMarkdown()).toBe(markdown)
  })

  it.each([
    '---\r\n# metadata\ntitle: "Hello"\rtags: [notes, todo]\r\n...\n \r\n',
    '+++\r\ntitle = "Hello"\r\n+++\r\n\r\n',
    '---\ntitle: [\n---\n\n',
  ])('切换模式并修改正文后保留原始元数据（%j）', raw => {
    const markdown = `\uFEFF${raw}# Body`
    const { controller, source } = controllerFixture(markdown)
    controller.setMode('readonly')
    controller.setMode('source')
    controller.setMode('wysiwyg')
    expect(controller.getMarkdown()).toBe(markdown)
    expect(controller.getState().dirty).toBe(false)
    appendToFirstTextblock(controller, '!')
    expect(controller.getMarkdown()).toBe(`${markdown}!`)
    controller.setMode('source')
    source.value = source.value.replace('Body!', 'Revised')
    source.dispatchEvent(new Event('input', { bubbles: true }))
    expect(controller.getMarkdown()).toBe(`\uFEFF${raw}# Revised`)
    controller.setMode('wysiwyg')
    expect(controller.getMarkdown()).toBe(`\uFEFF${raw}# Revised`)
  })
})

describe('原生属性快照', () => {
  it.each(fixtures)('画布和桥接使用同一组属性值（$markdown）', ({ markdown, entries }) => {
    const { controller, source, frontmatter, events } = controllerFixture(markdown)
    expect(controller.getDocumentDetails().frontmatter?.entries).toEqual(entries)
    const rows = [...frontmatter.querySelectorAll('tr')]
    expect(rows.map(row => row.cells[0]?.textContent)).toEqual(entries.map(entry => entry.key))
    for (const [i, entry] of entries.entries()) {
      const cell = rows[i]!.cells[1]!
      if (entry.values) {
        expect([...cell.querySelectorAll('.md-fm-pill')].map(pill => pill.textContent)).toEqual(entry.values)
      } else {
        expect(cell.textContent).toBe(entry.value)
      }
    }

    controller.setMode('source')
    source.value += '!'
    source.dispatchEvent(new InputEvent('input'))
    const update = events.filter(event => event.type === 'contentChanged').at(-1)
    expect(update?.payload.details.frontmatter?.entries).toEqual(entries)
    expect(update?.payload.markdown).toBe(markdown + '!')
  })

  it('桥接保留画布显示的 Frontmatter 解析错误', () => {
    const { controller, frontmatter } = controllerFixture('---\nkey: [\n---\n# Body')
    const error = controller.getDocumentDetails().frontmatter?.error
    expect(error).toBeTruthy()
    expect(frontmatter.querySelector('td')?.textContent).toBe(error)
  })
})
