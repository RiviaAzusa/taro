import { expect, test } from '@playwright/test'

const markdown = `项目进展

| 项目 | 负责人 | 状态 | 优先级 | 进度 | 风险说明 | 下一步计划 | 备注 | 截止日期 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 需求调研 | 张三 | 已完成 | 高 | 100% | 无 | 进入设计阶段 | 调研覆盖 3 个部门，访谈 12 人。 | 2026-01-10 |
| 方案设计 | 李四 | 进行中 | 高 | 60% | 设计评审可能延期，主要原因是外部顾问档期冲突。 | 下周完成初稿并组织评审 | 初稿已发群里，等待反馈，重点确认数据接口和权限模型，这两块之前没做过，需要额外评估工作量。 | 2026-01-20 |

| 时间 | 议题 | 主持人 |
| --- | --- | --- |
| 周三 | 设计评审 | 李四 |`

for (const mode of ['readonly', 'wysiwyg'] as const) {
  test(`${mode}: 宽表在正文内横向滚动，短列保持单行，小表与正文左对齐`, async ({ page }) => {
    await page.setViewportSize({ width: 940, height: 780 })
    await page.goto(process.env.TARO_EDITOR_BASE_URL!)
    await page.evaluate(({ markdown, mode }) => {
      window.__taroEditor.loadDocument({ markdown, mode, docVersion: 1 })
    }, { markdown, mode })

    const wrapper = page.locator('.tiptap .tableWrapper').first()
    const geometry = () => wrapper.evaluate(element => {
      const table = element.querySelector('table')!
      const rect = element.getBoundingClientRect()
      const prose = document.querySelector('.tiptap > p')!.getBoundingClientRect()
      const small = document.querySelectorAll('.tiptap table')[1]!.getBoundingClientRect()
      const lines = (cell: HTMLTableCellElement) => {
        const p = cell.querySelector('p')!
        return Math.round(p.offsetHeight / parseFloat(getComputedStyle(p).lineHeight))
      }
      return {
        width: table.offsetWidth,
        aligned: rect.left === prose.left && rect.right === prose.right,
        compact: small.left === prose.left && small.width >= 300 && small.width < prose.width,
        headers: Array.from(table.rows[0]!.cells, lines),
        date: lines(table.rows[2]!.cells[8]!),
        notes: lines(table.rows[2]!.cells[7]!),
        overflow: element.scrollWidth - element.clientWidth,
        pageOverflow: document.body.scrollWidth - document.documentElement.clientWidth,
      }
    })
    const initial = await geometry()
    expect(initial).toMatchObject({
      aligned: true, compact: true, headers: Array(9).fill(1), date: 1, pageOverflow: 0,
    })
    expect(initial.overflow).toBeGreaterThan(0)
    expect(initial.notes).toBeLessThanOrEqual(4)

    await page.setViewportSize({ width: 1280, height: 780 })
    expect(await geometry()).toMatchObject({ aligned: true, width: initial.width })
    await page.setViewportSize({ width: 620, height: 780 })
    await expect.poll(async () => (await geometry()).overflow).toBeGreaterThan(200)
    expect((await geometry()).pageOverflow).toBe(0)
    await wrapper.evaluate(element => { element.scrollLeft = element.scrollWidth })
    await expect(wrapper.getByText('2026-01-20')).toBeInViewport({ ratio: 0.95 })
    await page.evaluate(() => window.__taroEditor.setZoom(1.5))
    await expect.poll(async () => (await geometry()).pageOverflow).toBe(0)
    await page.setViewportSize({ width: 940, height: 780 })
    await page.evaluate(() => window.__taroEditor.setZoom(1))
    await expect.poll(async () => (await geometry()).width).toBe(initial.width)
    expect(await page.evaluate(() => window.__taroEditor.getMarkdown())).toBe(markdown)
  })
}

for (const mode of ['readonly', 'wysiwyg'] as const) {
  test(`${mode}: 含长单元格的表格占满正文宽度，短列保持单行`, async ({ page }) => {
    const markdown = `正文

| 日期 | 状态 | 说明 |
| --- | --- | --- |
| 2026-01-10 | 已完成 | 调研覆盖三个部门，访谈十二人，结论已经同步到群里，等待产品确认优先级。 |`
    await page.goto(process.env.TARO_EDITOR_BASE_URL!)
    await page.evaluate(({ markdown, mode }) => {
      window.__taroEditor.loadDocument({ markdown, mode, docVersion: 1 })
    }, { markdown, mode })
    const layout = await page.locator('.tiptap').evaluate(root => {
      const table = root.querySelector('table')!
      const cells = Array.from(table.rows[1]!.cells)
      return {
        table: table.offsetWidth,
        prose: root.querySelector<HTMLElement>(':scope > p')!.offsetWidth,
        widths: cells.map(cell => cell.offsetWidth),
        lines: cells.map(cell => {
          const p = cell.querySelector('p')!
          return Math.round(p.offsetHeight / parseFloat(getComputedStyle(p).lineHeight))
        }),
      }
    })
    expect(layout.table).toBe(layout.prose)
    expect(layout.lines.slice(0, 2)).toEqual([1, 1])
    expect(layout.widths[2]).toBeGreaterThan(layout.prose / 2)
    expect(await page.evaluate(() => window.__taroEditor.getMarkdown())).toBe(markdown)
  })
}

test('编辑后为变长的内容重新分配列宽，撤销恢复紧凑布局', async ({ page }) => {
  await page.goto(process.env.TARO_EDITOR_BASE_URL!)
  await page.evaluate(markdown => {
    window.__taroEditor.loadDocument({ markdown, mode: 'wysiwyg', docVersion: 1 })
  }, markdown)
  const table = page.locator('.tiptap table').first()
  const owner = table.locator('tr:nth-child(2) td:nth-child(2) p')
  const width = () => owner.evaluate(p => p.parentElement!.offsetWidth)
  const initial = await width()
  await owner.click()
  await page.keyboard.insertText('产品设计与开发团队')
  await expect.poll(width).toBeGreaterThan(initial)
  expect(await table.evaluate(t => t.scrollWidth > t.parentElement!.clientWidth)).toBe(true)
  await page.keyboard.press('ControlOrMeta+z')
  await expect.poll(width).toBe(initial)
  expect(await page.evaluate(() => window.__taroEditor.getMarkdown())).toBe(markdown)
})
