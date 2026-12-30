import { expect, it } from 'vitest'
import { tableText } from '../src/table-text.ts'
import { controllerFixture } from './helpers.ts'

function text(markdown: string): string {
  const { controller } = controllerFixture(markdown)
  return tableText(controller.editor.state.doc.firstChild!)
}

it('aligns Chinese and Latin columns', () => {
  expect(text(`| 谁 | 给他什么 | 只回答什么 |
| --- | --- | --- |
| 看图的 | 截图和参考图 | 丑不丑、有没有 AI 味、像不像真产品 |
| 新用户 | 地址、账号、一件要办的事 | 能不能办成，哪里看不懂或不合常理 |
| 看架构的 | 代码和 baseline.md | 有没有偏离底线、重复造轮子、一个文件塞太多 |`)).toBe(`谁        给他什么                  只回答什么
--------  ------------------------  ------------------------------------------
看图的    截图和参考图              丑不丑、有没有 AI 味、像不像真产品
新用户    地址、账号、一件要办的事  能不能办成，哪里看不懂或不合常理
看架构的  代码和 baseline.md        有没有偏离底线、重复造轮子、一个文件塞太多`)
})

it('keeps text and drops Markdown syntax', () => {
  expect(text(String.raw`| Name | Note |
| :---: | ---: |
| **bold** and ${'`code`'} | [docs](https://example.org) |
| a\|b | one<br>two |
| ![Map](map.png) | $x^2$ |`)).toBe(`Name           Note
-------------  -------
bold and code  docs
a|b            one two
Map            $x^2$`)
})

it('keeps empty cells in place and measures emoji as wide', () => {
  expect(text(`| A | B | C |
| --- | --- | --- |
|  | ✅ | x |
| 👨‍👩‍👧 | ok |  |
| ❤️ | é | y |`)).toBe(`A   B   C
--  --  -
    ✅  x
👨‍👩‍👧  ok
❤️  é   y`)
})
