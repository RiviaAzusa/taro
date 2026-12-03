import { expect, test, type Page } from '@playwright/test'
import { parse } from 'yaml'

const markdown = [
  '---', 'title: Draft', 'tags: [one, two]', 'aliases: [Short]', 'published: false',
  'rating: 1', 'date: 2026-12-03', 'updated: 2026-12-03 12:30:59', 'private: { nested: true }',
  '---', '', '# Body', '', 'Keep *this* text.', '',
].join('\n')

async function load(page: Page, source = markdown) {
  await page.goto(process.env.TARO_EDITOR_BASE_URL!)
  await page.waitForFunction(() => window.__taroEditor)
  await page.evaluate(source => window.__taroEditor.loadDocument({ markdown: source, docVersion: 43 }), source)
}

async function readMarkdown(page: Page): Promise<string> {
  return page.evaluate(() => window.__taroEditor.getMarkdown())
}

function meta(source: string) {
  return parse(source.split('\n---')[0]!.slice(4))
}

test('编辑各类属性、添加或移除列表项，正文和原始时间格式保持不变', async ({ page }) => {
  await load(page)
  const card = page.locator('#frontmatter')
  const rows = card.locator('.md-fm-row')
  const body = page.locator('.tiptap')
  await expect(rows).toHaveCount(8)
  expect(await readMarkdown(page)).toBe(markdown)

  await rows.nth(0).getByLabel('Property value').fill('Updated: # notes')
  const tag = rows.nth(1).getByLabel('Add list item')
  await tag.fill('third')
  await tag.press('Enter')
  await expect(rows.nth(1).locator('.md-fm-pill')).toHaveCount(3)
  await tag.press('Backspace')
  await expect(rows.nth(1).locator('.md-fm-pill')).toHaveCount(2)
  await rows.nth(1).getByRole('button', { name: 'Remove list item — one' }).click()
  await expect(rows.nth(1).locator('.md-fm-pill')).toHaveCount(1)
  const alias = rows.nth(2).getByLabel('Add list item')
  await alias.fill('Long name')
  await alias.press('Enter')
  await rows.nth(3).getByRole('checkbox').check()
  await rows.nth(4).getByRole('spinbutton').fill('12.5')
  const date = rows.nth(5).getByLabel('Property value')
  await date.fill('2028-02-29')
  await date.press('Enter')
  await expect(rows.nth(6).getByLabel('Property value')).toHaveValue('2026-12-03 12:30:59')
  await expect(rows.nth(7).getByText('{…}')).toBeVisible()

  const before = await readMarkdown(page)
  expect(meta(before)).toEqual({
    title: 'Updated: # notes', tags: ['two'], aliases: ['Short', 'Long name'], published: true,
    rating: 12.5, date: '2028-02-29', updated: '2026-12-03 12:30:59', private: { nested: true },
  })
  await rows.nth(6).getByLabel('Property value').fill('2026-12-03T12:30:59+08:00')
  await page.keyboard.press('Meta+b')
  await expect(rows.nth(6).getByLabel('Property value')).toBeFocused()
  expect(meta(await readMarkdown(page)).updated).toBe('2026-12-03T12:30:59+08:00')
  expect((await readMarkdown(page)).split('\n---\n')[1]).toBe(markdown.split('\n---\n')[1])
  await expect(body).toHaveText('BodyKeep this text.')
  expect(await page.evaluate(() => window.__taroEditor.getState().dirty)).toBe(true)
})

test('从菜单命令新增属性，在卡片改名、切换类型和删除', async ({ page }) => {
  await load(page, '# Body')
  const card = page.locator('#frontmatter')
  await expect(card).toBeHidden()
  expect(await page.evaluate(() => window.__taroEditor.execCommand('addFrontmatter'))).toBe(true)
  const key = card.getByLabel('Property name')
  await expect(key).toBeFocused()
  await key.fill('draft')
  await key.press('Enter')
  await expect(card.getByLabel('Property value')).toBeFocused()
  await card.getByRole('button', { name: 'Text', exact: true }).click()
  await card.locator('.md-fm-menu').getByRole('button', { name: /Checkbox/ }).click()
  await card.getByRole('checkbox').check()
  await card.getByRole('button', { name: 'Add property' }).click()
  const second = key.nth(1)
  await expect(second).toBeFocused()
  await second.fill('draft')
  await expect(second).toHaveAttribute('aria-invalid', 'true')
  await second.fill('title')
  await second.press('Enter')
  await card.getByLabel('Property value').nth(1).fill('Review')
  expect(meta(await readMarkdown(page))).toEqual({ draft: true, title: 'Review' })
  await card.locator('.md-fm-row').nth(0).click({ button: 'right' })
  await card.getByRole('button', { name: 'Remove property' }).click()
  expect(meta(await readMarkdown(page))).toEqual({ title: 'Review' })
  await expect(card.locator('.md-fm-row')).toHaveCount(1)
})

test('折叠、语言与模式切换、明暗主题与只读样式', async ({ page }, testInfo) => {
  await load(page)
  const card = page.locator('#frontmatter')
  await card.getByText('Properties', { exact: true }).click()
  await expect(card.locator('.md-fm-row').first()).toBeHidden()
  await card.getByText('Properties', { exact: true }).click()
  await expect(card.locator('.md-fm-row').first()).toBeVisible()

  await page.evaluate(() => window.__taroEditor.setLanguage('zh-Hans'))
  await expect(card.getByText('笔记属性', { exact: true })).toBeVisible()
  await expect(card.getByRole('button', { name: '添加属性' })).toBeVisible()
  await card.getByRole('button', { name: '文本', exact: true }).click()
  await expect(card.locator('.md-fm-menu').getByRole('button', { name: /日期和时间/ })).toBeVisible()
  await page.keyboard.press('Escape')

  const colors: string[] = []
  for (const theme of ['light', 'dark'] as const) {
    await page.evaluate(theme => window.__taroEditor.setTheme(theme), theme)
    await expect(card).toHaveCSS('color-scheme', theme)
    colors.push(await card.locator('.md-fm-pill').first().evaluate(pill => getComputedStyle(pill).backgroundColor))
    await card.screenshot({ path: testInfo.outputPath(`properties-${theme}.png`), animations: 'disabled' })
  }
  expect(colors[0]).not.toBe(colors[1])
  await page.evaluate(() => window.__taroEditor.setMode('readonly'))
  await expect(card.locator('input, button')).toHaveCount(0)
  await expect(card.getByText('Draft', { exact: true })).toBeVisible()
  expect(await page.evaluate(() => window.__taroEditor.execCommand('addFrontmatter'))).toBe(false)
  await page.evaluate(() => window.__taroEditor.setMode('source'))
  await expect(card).toBeHidden()
  expect(await readMarkdown(page)).toBe(markdown)
})
