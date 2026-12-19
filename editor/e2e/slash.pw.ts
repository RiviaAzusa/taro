import { expect, test, type Page } from '@playwright/test'

const mod = process.platform === 'darwin' ? 'Meta' : 'Control'

async function load(page: Page, markdown: string, mode: 'wysiwyg' | 'source' = 'wysiwyg') {
  await page.goto(process.env.TARO_EDITOR_BASE_URL!)
  await page.waitForFunction(() => window.__taroEditor)
  await page.evaluate(async ({ markdown, mode }) => {
    window.__taroEditor.loadDocument({
      markdown,
      mode,
      docVersion: 91,
      slashConfig: {
        dateFormat: 'yyyy-MM-dd',
        timeFormat: 'HH:mm',
        snippets: [{ name: 'sig', text: '— Azusa' }],
      },
    })
  }, { markdown, mode })
}

test('富文本斜杠插入日期时间与自定义文本，并支持撤销重做', async ({ page }) => {
  await load(page, '')
  const editor = page.getByRole('textbox', { name: 'Markdown editor' })
  await editor.click()
  await page.keyboard.type('/date')
  const hint = page.locator('.taro-slash-hint')
  await expect(hint).toHaveAttribute('data-hint', '↵')
  expect(await hint.evaluate(element => getComputedStyle(element, '::after').position)).toBe('static')
  expect(await hint.evaluate(element => getComputedStyle(element, '::after').content)).toContain('↵')
  await page.keyboard.press('Enter')
  const date = await page.evaluate(() => window.__taroEditor.getMarkdown().trim())
  expect(date).toMatch(/^\d{4}-\d{2}-\d{2}$/)
  await expect(editor).toHaveText(date)

  await page.keyboard.press(`${mod}+z`)
  await expect(editor).toContainText('/date')
  await page.keyboard.press(`${mod}+Shift+z`)
  await expect(editor).toHaveText(date)

  await load(page, '')
  await page.locator('.tiptap > p').click()
  await page.keyboard.type('/time:HH:mm:ss')
  await page.keyboard.press('Enter')
  expect(await page.evaluate(() => window.__taroEditor.getMarkdown().trim()))
    .toMatch(/^\d{2}:\d{2}:\d{2}$/)

  await load(page, '')
  await page.locator('.tiptap > p').click()
  await page.keyboard.type('/sig')
  await page.keyboard.press('Enter')
  expect(await page.evaluate(() => window.__taroEditor.getMarkdown().trim())).toBe('— Azusa')
})

test('富文本斜杠可插入表格、代码块和公式，并在表格与代码块内插入时间', async ({ page }) => {
  await load(page, '')
  await page.locator('.tiptap > p').click()
  await page.keyboard.type('/table')
  await page.keyboard.press('Enter')
  await expect(page.locator('.tiptap table')).toBeVisible()
  expect(await page.evaluate(() => window.__taroEditor.getMarkdown())).toContain('| --- | --- |')

  await load(page, '')
  await page.locator('.tiptap > p').click()
  await page.keyboard.type('/code')
  await page.keyboard.press('Enter')
  await expect(page.locator('.tiptap pre code')).toBeVisible()
  await page.keyboard.type('const x = 1')
  expect(await page.evaluate(() => window.__taroEditor.getMarkdown())).toContain('const x = 1')

  await load(page, '')
  await page.locator('.tiptap > p').click()
  await page.keyboard.type('/math')
  await page.keyboard.press('Enter')
  expect(await page.evaluate(() => window.__taroEditor.getMarkdown())).toContain('$$\n\n$$')

  await load(page, '| A | B |\n| --- | --- |\n| /time | d |')
  await page.getByRole('cell', { name: '/time' }).click()
  await page.keyboard.press(`${mod}+ArrowRight`)
  await page.keyboard.press('Enter')
  await expect(page.getByRole('cell').first()).toHaveText(/^\d{2}:\d{2}$/)
  expect(await page.evaluate(() => window.__taroEditor.getMarkdown())).not.toContain('/time')

  await load(page, '```\n/time\n```')
  await page.locator('.tiptap pre code').click()
  await page.keyboard.press(`${mod}+ArrowRight`)
  await page.keyboard.press(`${mod}+ArrowRight`)
  await page.keyboard.press('Enter')
  expect(await page.evaluate(() => window.__taroEditor.getMarkdown())).not.toContain('/time')
})

test('源码模式斜杠插入日期时间、自定义文本和块模板', async ({ page }) => {
  await load(page, '', 'source')
  const source = page.locator('.source-editor')
  await source.focus()
  await page.keyboard.type('/date:yyyy/MM/dd HH:mm')
  await page.keyboard.press('Enter')
  await expect(source).toHaveValue(/^\d{4}\/\d{2}\/\d{2} \d{2}:\d{2}$/)
  await page.keyboard.press(`${mod}+z`)
  await expect(source).toHaveValue('/date:yyyy/MM/dd HH:mm')

  await load(page, '', 'source')
  await source.focus()
  await page.keyboard.type('/sig')
  await page.keyboard.press('Enter')
  await expect(source).toHaveValue('— Azusa')

  await load(page, '', 'source')
  await source.focus()
  await page.keyboard.type('/code')
  await page.keyboard.press('Enter')
  await expect(source).toHaveValue('```\n\n```')
  expect(await source.evaluate((element: HTMLTextAreaElement) => element.selectionStart)).toBe(4)

  await load(page, '', 'source')
  await source.focus()
  await page.keyboard.press('Enter')
  await page.keyboard.type('/time')
  await page.keyboard.press('Enter')
  await expect(source).toHaveValue(/\n\d{2}:\d{2}$/)
})

test('斜杠命令不吞掉普通 Enter 或输入法确认按键', async ({ page }) => {
  await load(page, '')
  const editor = page.locator('.tiptap > p')
  await editor.click()
  await page.keyboard.type('/unknown')
  await page.keyboard.press('Enter')
  await expect(page.locator('.tiptap > p')).toHaveCount(2)
  await expect(page.locator('.tiptap > p').first()).toHaveText('/unknown')

  await load(page, '')
  await editor.click()
  await page.keyboard.type('/time')
  await editor.first().evaluate(element => {
    element.dispatchEvent(new CompositionEvent('compositionstart', { bubbles: true }))
  })
  await page.keyboard.press('Enter')
  await editor.first().evaluate(element => {
    element.dispatchEvent(new CompositionEvent('compositionend', { bubbles: true, data: '' }))
  })
  expect(await page.evaluate(() => window.__taroEditor.getMarkdown())).toContain('/time')
})
