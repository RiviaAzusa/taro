import { readFileSync } from 'node:fs'
import { resolve } from 'node:path'
import type { Node as ProseMirrorNode } from '@tiptap/pm/model'
import { describe, expect, it, vi } from 'vitest'
import { createEditor } from '../src/editor.ts'

const sample = readFileSync(resolve(process.cwd(), 'tests/fixtures/nested.md'), 'utf8')

function roundTrip(markdown: string) {
  const editor = createEditor(markdown)
  const output = editor.getMarkdown()
  const reparsed = createEditor(output)
  try {
    editor.state.doc.check()
    reparsed.state.doc.check()
    expect(reparsed.getJSON()).toEqual(editor.getJSON())
    expect(reparsed.getMarkdown()).toBe(output)
    return { doc: editor.state.doc, output }
  } finally {
    reparsed.destroy()
    editor.destroy()
  }
}

describe('TipTap Markdown 原型兼容性', () => {
  it('保留编辑后段落中的普通星号和下划线', () => {
    const text = '/* 2*3 snake_case a ***** b'
    const editor = createEditor(`${text}\n\nOriginal`)
    try {
      editor.view.dispatch(editor.state.tr.insertText('Z', editor.state.doc.content.size - 1))
      expect(editor.getMarkdown()).toBe(`${text}\n\nOriginalZ`)
      expect(roundTrip(editor.getMarkdown()).doc.toJSON()).toEqual(editor.getJSON())
    } finally {
      editor.destroy()
    }
  })

  it.each(['**', '*****', '___', '---', '- list', '+ list', '1. list', '## heading', '> quote',
    '/* 2*3 snake_case a ***** b *literal*', '[todo]', '`literal` and C:\\path', 'escaped \\* text'])
  ('字面文本 %s 按原字符写出', text => {
    const editor = createEditor('')
    try {
      editor.commands.insertContent({ type: 'text', text })
      expect(editor.getMarkdown()).toBe(text)
    } finally {
      editor.destroy()
    }
  })

  it.each(['# snake_case \\#', 'Literal \\*emphasis\\*', '**a \\* b**', '\\# heading',
    '\\- item', '1\\. item', '\\---', 'a \\_ \\[ \\] \\\\ \\& \\<'])
  ('加载 %s 后编辑原块仍保留显式转义', markdown => {
    const editor = createEditor(markdown)
    try {
      const parse = vi.spyOn(editor.markdown!, 'parse')
      const end = editor.state.doc.content.size - 1
      editor.view.dispatch(editor.state.tr.insertText('!', end))
      expect(editor.getMarkdown()).toBe(markdown.endsWith('**') ? markdown.slice(0, -2) + '!**' : markdown + '!')
      expect(parse).not.toHaveBeenCalled()
      expect(roundTrip(editor.getMarkdown()).doc.toJSON()).toEqual(editor.getJSON())
    } finally {
      editor.destroy()
    }
  })

  it('段内软换行后的两个短横线保持字面文本', () => {
    expect(roundTrip('Text\n\\--').output).toBe('Text\n\\--')
  })

  it.each([
    [']', '\\]'],
    ['[', '\\['],
    ['\\]', '\\\\\\]'],
    ['C:\\path', 'C:\\path'],
  ])('链接内插入 %s 后保留标签、链接和段落字面括号', (inserted, escaped) => {
    const href = 'https://e.com'
    const editor = createEditor(`[s\\]d](${href}) [todo]`)
    try {
      editor.view.dispatch(editor.state.tr.insertText(inserted, 2))
      const output = editor.getMarkdown()
      expect(output).toBe(`[s${escaped}\\]d](${href}) [todo]`)
      const { doc } = roundTrip(output)
      const label = Array.from({ length: doc.firstChild!.childCount }, (_, index) => doc.firstChild!.child(index))
        .filter(node => node.marks.some(mark => mark.type.name === 'link' && mark.attrs.href === href))
        .map(node => node.textContent).join('')
      expect(label).toBe(`s${inserted}]d`)
    } finally {
      editor.destroy()
    }
  })

  it('样例的块级结构、代码原文、表格和复选状态往返不变', () => {
    const { doc, output } = roundTrip(sample)
    const codeBlocks: unknown[] = []
    const quotes: unknown[] = []
    const tasks: unknown[] = []
    const tables: ProseMirrorNode[] = []

    doc.descendants((node, pos) => {
      const location = doc.resolve(pos)
      const parents = Array.from(
        { length: location.depth },
        (_, depth) => location.node(depth + 1).type.name,
      )
      if (node.type.name === 'codeBlock') codeBlocks.push([node.attrs.language, parents, node.textContent])
      if (node.type.name === 'blockquote') quotes.push([parents, node.lastChild?.type.name, node.lastChild?.childCount])
      if (node.type.name === 'taskItem') tasks.push([node.attrs.checked, parents])
      if (node.type.name === 'table') tables.push(node)
    })

    const substepPath = ['orderedList', 'listItem', 'orderedList', 'listItem', 'bulletList', 'listItem']
    expect(codeBlocks).toEqual([
      ['python', ['bulletList', 'listItem'], 'devices = ["东门", "机房"]\nfor device in devices:\n    print(f"检查：{device}")'],
      ['go', substepPath, 'package main\n\nimport "fmt"\n\nfunc main() {\n    fmt.Println("配置已加载")\n}'],
      ['sql', substepPath, 'SELECT status, COUNT(*) AS total\nFROM devices\nGROUP BY status\nORDER BY total DESC;'],
    ])
    expect(quotes).toEqual([[['orderedList', 'listItem'], 'bulletList', 2]])
    expect(tasks).toEqual([
      [true, ['taskList']],
      [false, ['taskList']],
      [true, ['taskList', 'taskItem', 'taskList']],
    ])
    expect(tables).toHaveLength(1)
    const [table] = tables
    expect(table?.childCount).toBe(4)
    expect(table?.child(0).content.content.map(cell => cell.attrs.align)).toEqual(['left', 'left', 'center'])
    expect(table?.child(1).child(1).textContent).toBe('清点待复核设备')
    const quotedList = doc.child(5).firstChild?.lastChild?.lastChild
    expect(quotedList?.firstChild?.lastChild?.type.name).toBe('bulletList')
    expect(output).toMatch(/^- ```python$/m)
  })

  it('多位数字列表标记、嵌套代码围栏、引用和表格竖线', () => {
    roundTrip('9. first\n10. ```sql\n    SELECT 1;\n    ```')
    roundTrip('- list\n  - ```python\n    print(1)\n    ```')
    roundTrip('> - ```sql\n>   SELECT 1;\n>   ```')
    const { doc: threeLevels } = roundTrip('1. top\n   1. second\n      1. third\n\n         ```go\n             fmt.Println(1)\n         ```')
    const firstStep = threeLevels.firstChild?.firstChild
    const secondStep = firstStep?.lastChild?.firstChild
    const thirdStep = secondStep?.lastChild?.firstChild
    expect(thirdStep?.lastChild?.type.name).toBe('codeBlock')
    expect(thirdStep?.lastChild?.textContent).toBe('    fmt.Println(1)')
    roundTrip('- [x] 已验证\n  ```sql\n  SELECT 1;\n  ```')
    const { doc: escapedTable } = roundTrip('| test | literal pipe |\n| --- | ---: |\n| x | `a\\|b` |')
    const escapedCell = escapedTable.firstChild?.child(1).child(1)
    expect(escapedCell?.attrs.align).toBe('right')
    expect(escapedCell?.textContent).toBe('a|b')
    expect(escapedCell?.firstChild?.firstChild?.marks[0]?.type.name).toBe('code')
    const { doc, output } = roundTrip('````markdown\n```text\nabc\n```\n````')
    expect(doc.firstChild?.textContent).toBe('```text\nabc\n```')
    expect(output).toMatch(/^````markdown/)
  })

  it('软换行与两种硬换行逐字往返，不累积尾随空格', () => {
    const markdown = 'soft\nline\n\nhard  \nline\n\nhard\\\nline'
    const first = createEditor(markdown)
    const second = createEditor(first.getMarkdown())
    const third = createEditor(second.getMarkdown())
    try {
      expect(first.getMarkdown()).toBe(markdown)
      expect(second.getMarkdown()).toBe(markdown)
      expect(third.getMarkdown()).toBe(markdown)
      expect(second.getJSON()).toEqual(first.getJSON())
    } finally {
      first.destroy()
      second.destroy()
      third.destroy()
    }
  })

  it('松散列表和多级嵌套列表保留围栏代码前的空行', () => {
    const markdown = '- item\n\n  ```python\n  print(1)\n  ```'
    const { output } = roundTrip(markdown)
    expect(output).toBe(markdown)
    const nested = '1. top\n   - item\n\n     ```python\n     print(1)\n     ```'
    const { output: nestedOutput } = roundTrip(nested)
    expect(nestedOutput).toBe(nested)
  })

  it('空文件可导入与导出', () => {
    const { doc, output } = roundTrip('')
    expect(doc.firstChild?.type.name).toBe('paragraph')
    expect(output).toBe('')
  })

  it.each([
    ['    text', '&#32;&#32;&#32;&#32;text'],
    ['    ', '&#32;&#32;&#32;&#32;'],
    ['hello ', 'hello '],
  ])('保留正文缩进与尾随空格的 Markdown 写法 %j', (text, expected) => {
    const editor = createEditor('')
    try {
      editor.view.dispatch(editor.state.tr.insertText(text))
      const output = editor.getMarkdown()
      expect(output).toBe(expected)
      const { doc } = roundTrip(output)
      expect(doc.firstChild?.type.name).toBe('paragraph')
      expect(doc.firstChild?.textContent).toBe(text)
    } finally {
      editor.destroy()
    }
  })

  it('空文档、引用和列表在自动填充时使用可编辑段落', () => {
    const { doc } = roundTrip('')
    const { nodes } = doc.type.schema
    for (const name of ['doc', 'blockquote', 'listItem', 'taskItem']) {
      expect(nodes[name]?.createAndFill()?.firstChild?.type.name, name).toBe('paragraph')
    }
  })

  it('写入嵌套代码的编辑事务可导出并重新导入', () => {
    const editor = createEditor(sample)
    try {
      let end = -1
      editor.state.doc.descendants((node, pos) => {
        if (node.type.name === 'codeBlock' && node.attrs.language === 'sql') {
          end = pos + 1 + node.content.size
        }
      })
      expect(end).toBeGreaterThan(0)
      editor.view.dispatch(editor.state.tr.insertText('\n-- 已编辑', end))
      const { doc } = roundTrip(editor.getMarkdown())
      expect(doc.toJSON()).toEqual(editor.getJSON())
      expect(doc.textContent).toMatch(/ORDER BY total DESC;\n-- 已编辑/)
    } finally {
      editor.destroy()
    }
  })
})

it.each(['- parent\n\n  - ', '- parent\n  - child\n  - ', '- parent\n  1. '])('嵌套空列表项以纯 Markdown 往返 %j', markdown => {
  expect(roundTrip(markdown).output).toBe(markdown)
})

it('普通正文中的比较和查询参数保持原文，HTML 与实体仍按文本往返', () => {
  const text = 'A & B, 1 < 2, ?a=1&b=2, <span>, &nbsp;'
  const editor = createEditor('')
  try {
    editor.view.dispatch(editor.state.tr.insertText(text))
    const markdown = editor.getMarkdown()
    expect(markdown).toBe('A & B, 1 < 2, ?a=1&b=2, &lt;span>, &amp;nbsp;')
    expect(roundTrip(markdown).doc.textContent).toBe(text)
  } finally {
    editor.destroy()
  }
})
