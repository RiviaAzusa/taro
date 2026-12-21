import { expect, test, type Page } from '@playwright/test'
import type { NativeEvent, SlashMenuUpdate } from '../src/bridge/protocol.ts'

const mod = process.platform === 'darwin' ? 'Meta' : 'Control'
type ActiveSlashMenu = Extract<SlashMenuUpdate, { active: true }>

declare global {
  interface Window {
    __slashTest: {
      events: NativeEvent[]
      session: ActiveSlashMenu | null
      selected: number
    }
  }
}

async function load(page: Page, markdown: string, mode: 'wysiwyg' | 'source' | 'readonly' = 'wysiwyg') {
  await page.goto(process.env.TARO_EDITOR_BASE_URL!)
  await page.waitForFunction(() => window.__taroEditor)
  await page.evaluate(() => {
    const state = { events: [] as NativeEvent[], session: null as ActiveSlashMenu | null, selected: 0 }
    window.__slashTest = state
    window.webkit = {
      messageHandlers: {
        taroEditor: {
          postMessage(event: NativeEvent) {
            state.events.push(event)
            if (event.type === 'slashMenuUpdated') {
              if (!event.payload.active) {
                state.session = null
                state.selected = 0
                return
              }
              const selectedID = state.session?.items[state.selected]?.id
              state.session = event.payload
              state.selected = Math.max(0, event.payload.items.findIndex(item => item.id === selectedID))
              return
            }
            if (event.type !== 'slashMenuKey' || !state.session) return
            const session = state.session
            const key = event.payload.key
            if (key === 'up' || key === 'down') {
              state.selected = (state.selected + (key === 'up' ? -1 : 1) + session.items.length) % session.items.length
              return
            }
            if (key === 'left' || key === 'right') {
              const sections = [...new Set(session.items.map(item => item.section))]
              const current = sections.indexOf(session.items[state.selected]!.section)
              const target = (current + (key === 'left' ? -1 : 1) + sections.length) % sections.length
              state.selected = session.items.findIndex(item => item.section === sections[target])
              return
            }
            if (key !== 'enter' && key !== 'tab') return
            const item = session.items[state.selected]!
            window.__taroEditor.executeSlashItem({
              docVersion: session.docVersion,
              contentRevision: session.contentRevision,
              from: session.from,
              to: session.to,
              itemId: item.id,
              format: item.format,
            })
          },
        },
      },
    }
  })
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

async function activeMenu(page: Page): Promise<ActiveSlashMenu | null> {
  return page.evaluate(() => window.__slashTest.session)
}

async function openBlank(page: Page) {
  await load(page, '')
  await page.locator('.tiptap > p').click()
}

test('富文本原生菜单插入日期时间与自定义文本，支持格式预览和撤销重做', async ({ page }) => {
  await openBlank(page)
  await page.keyboard.type('/date')
  await expect.poll(async () => (await activeMenu(page))?.items.map(item => item.id)).toEqual(['date'])
  await expect(page.locator('.taro-slash-hint')).toHaveCount(0)
  expect((await activeMenu(page))?.items[0]?.preview).toMatch(/^\d{4}-\d{2}-\d{2}$/)
  await page.keyboard.press('Enter')
  const date = await page.evaluate(() => window.__taroEditor.getMarkdown().trim())
  expect(date).toMatch(/^\d{4}-\d{2}-\d{2}$/)
  await expect(page.locator('.tiptap > p')).toHaveText(date)
  expect(await activeMenu(page)).toBeNull()

  await page.keyboard.press(`${mod}+z`)
  await expect(page.locator('.tiptap > p')).toContainText('/date')
  await page.keyboard.press(`${mod}+Shift+z`)
  await expect(page.locator('.tiptap > p')).toHaveText(date)

  await openBlank(page)
  await page.keyboard.type('/date:yyyy/MM/dd')
  expect((await activeMenu(page))?.items[0]).toMatchObject({ id: 'date', format: 'yyyy/MM/dd' })
  await page.keyboard.press('Enter')
  expect(await page.evaluate(() => window.__taroEditor.getMarkdown().trim())).toMatch(/^\d{4}\/\d{2}\/\d{2}$/)

  await openBlank(page)
  await page.keyboard.type('/time:HH:mm:ss')
  expect((await activeMenu(page))?.items[0]?.preview).toMatch(/^\d{2}:\d{2}:\d{2}$/)
  await page.keyboard.press('Tab')
  expect(await page.evaluate(() => window.__taroEditor.getMarkdown().trim())).toMatch(/^\d{2}:\d{2}:\d{2}$/)

  await openBlank(page)
  await page.keyboard.type('/sig')
  await page.keyboard.press('Enter')
  expect(await page.evaluate(() => window.__taroEditor.getMarkdown().trim())).toBe('— Azusa')
})

test('任意位置触发并转发方向键，按分组确认插入', async ({ page }) => {
  await openBlank(page)
  await page.keyboard.type('http/')
  const menu = await activeMenu(page)
  expect(menu).toMatchObject({ from: 5, to: 6, query: '/' })
  expect(menu?.items.map(item => item.section)).toContain('datetime')
  expect(menu?.items.map(item => item.section)).toContain('snippets')
  expect(menu?.items.map(item => item.section)).toContain('blocks')
  expect(menu?.items.map(item => item.section)).toContain('headings')

  await page.keyboard.press('ArrowDown')
  expect(await page.evaluate(() => window.__slashTest.selected)).toBe(1)
  await page.keyboard.press('ArrowUp')
  expect(await page.evaluate(() => window.__slashTest.selected)).toBe(0)
  await page.keyboard.press('ArrowRight')
  expect(await page.evaluate(() => window.__slashTest.session?.items[window.__slashTest.selected]?.id)).toBe('snippet:sig')
  await page.keyboard.press('ArrowRight')
  expect(await page.evaluate(() => window.__slashTest.session?.items[window.__slashTest.selected]?.id)).toBe('table')
  await page.keyboard.press('Enter')
  await expect(page.locator('.tiptap table')).toBeVisible()
  expect(await page.evaluate(() => window.__taroEditor.getMarkdown())).not.toContain('http/')
})

test('插入 Mermaid、分割线和数学块，保留非空段落并转换标题引用与列表', async ({ page }) => {
  for (const [command, expected, typeText] of [
    ['/mermaid', '```mermaid\n\n```', false],
    ['/hr', '---', false],
    ['/math', '$$\n\n$$', false],
    ['/h3', '### Text', true],
    ['/quote', '> Text', true],
    ['/task', '- [ ] Text', true],
    ['/bullet', '- Text', true],
    ['/number', '1. Text', true],
  ] as const) {
    await openBlank(page)
    await page.keyboard.type(command)
    await page.keyboard.press('Enter')
    if (typeText) await page.keyboard.type('Text')
    expect(await page.evaluate(() => window.__taroEditor.getMarkdown())).toContain(expected)
  }

  await load(page, 'Before  after')
  await page.locator('.tiptap > p').click()
  await page.keyboard.press(`${mod}+ArrowRight`)
  await page.keyboard.type('/table')
  await page.keyboard.press('Enter')
  await expect(page.locator('.tiptap > p')).toHaveText('Before  after')
  await expect(page.locator('.tiptap table')).toBeVisible()
})

test('无匹配、Escape、滚动与输入法按规则收起且不吞普通输入', async ({ page }) => {
  await openBlank(page)
  await page.keyboard.type('/unknown')
  expect(await activeMenu(page)).toBeNull()
  await page.keyboard.press('Enter')
  await expect(page.locator('.tiptap > p')).toHaveCount(2)
  await expect(page.locator('.tiptap > p').first()).toHaveText('/unknown')

  await openBlank(page)
  await page.keyboard.type('/ti')
  await expect.poll(async () => (await activeMenu(page))?.items.length).toBeGreaterThan(0)
  await page.keyboard.press('Escape')
  expect(await activeMenu(page)).toBeNull()
  await expect(page.locator('.tiptap > p')).toHaveText('/ti')
  await page.keyboard.type('m')
  expect(await activeMenu(page)).toBeNull()
  await page.keyboard.press('ArrowLeft')
  await expect.poll(async () => (await activeMenu(page))?.items.length).toBeGreaterThan(0)
  await page.evaluate(() => window.dispatchEvent(new Event('scroll')))
  expect(await activeMenu(page)).toBeNull()

  await openBlank(page)
  await page.keyboard.type('/time')
  await page.locator('.tiptap > p').evaluate(element => {
    element.dispatchEvent(new CompositionEvent('compositionstart', { bubbles: true }))
  })
  expect(await activeMenu(page)).toBeNull()
  await page.keyboard.press('Enter')
  await page.locator('.tiptap > p').first().evaluate(element => {
    element.dispatchEvent(new CompositionEvent('compositionend', { bubbles: true, data: '' }))
  })
  expect(await page.evaluate(() => window.__taroEditor.getMarkdown())).toContain('/time')
})

test('代码块、行内代码、只读和源码模式绝不打开原生菜单', async ({ page }) => {
  await load(page, '```\n/time\n```')
  await page.locator('.tiptap pre code').click()
  await page.keyboard.press(`${mod}+ArrowRight`)
  expect(await activeMenu(page)).toBeNull()
  await page.keyboard.press('Enter')
  expect(await page.evaluate(() => window.__taroEditor.getMarkdown())).toContain('/time')

  await load(page, '`/time`')
  await page.locator('.tiptap code').click()
  await page.keyboard.press(`${mod}+ArrowRight`)
  expect(await activeMenu(page)).toBeNull()

  await load(page, '/time', 'readonly')
  expect(await activeMenu(page)).toBeNull()

  await load(page, '', 'source')
  const source = page.locator('.source-editor')
  await source.focus()
  await page.keyboard.type('/date:yyyy/MM/dd HH:mm')
  expect(await activeMenu(page)).toBeNull()
  await page.keyboard.press('Enter')
  await expect(source).toHaveValue(/^\d{4}\/\d{2}\/\d{2} \d{2}:\d{2}$/)
  await page.keyboard.press(`${mod}+z`)
  await expect(source).toHaveValue('/date:yyyy/MM/dd HH:mm')

  await load(page, '', 'source')
  await source.focus()
  await page.keyboard.type('/code')
  expect(await activeMenu(page)).toBeNull()
  await page.keyboard.press('Enter')
  await expect(source).toHaveValue('```\n\n```')
  expect(await source.evaluate((element: HTMLTextAreaElement) => element.selectionStart)).toBe(4)
})
