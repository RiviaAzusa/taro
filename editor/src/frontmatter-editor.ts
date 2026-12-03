import type { EditorMode, FrontmatterState } from './bridge/protocol.ts'
import { editableFrontmatter, inferPropertyType, propertyTypes, propertyValue, type MarkdownEnvelope } from './frontmatter.ts'
import { editorStrings } from './language.ts'

type Row = { key: string | null; value: unknown; type: ReturnType<typeof inferPropertyType> }

const icons: Record<Row['type'], string> = {
  text: '≡', list: '☷', checkbox: '☑', number: '#', date: '▦', datetime: '◷', complex: '{ }',
}

function button(text: string, action: () => void): HTMLButtonElement {
  const control = document.createElement('button')
  control.type = 'button'
  control.textContent = text
  control.addEventListener('click', action)
  return control
}

function input(label: string, value = ''): HTMLInputElement {
  const control = document.createElement('input')
  control.setAttribute('aria-label', label)
  control.value = value
  return control
}

function setInvalid(control: HTMLInputElement, message: string): void {
  control.setCustomValidity(message)
  control.title = message
  if (message) control.setAttribute('aria-invalid', 'true')
  else control.removeAttribute('aria-invalid')
}

function onInput(control: HTMLInputElement | HTMLTextAreaElement, change: () => void): void {
  control.addEventListener('input', event => {
    if (!(event as InputEvent).isComposing) change()
  })
  control.addEventListener('compositionend', change)
}

export class FrontmatterEditor {
  private readonly details = document.createElement('details')
  private readonly rows = document.createElement('div')
  private properties: Row[] = []
  private current: FrontmatterState | null = null
  private menu: HTMLElement | null = null
  private addButton: HTMLButtonElement | null = null

  constructor(
    private readonly container: HTMLElement,
    private readonly change: (entries: [string, unknown][]) => FrontmatterState | null,
    signal: AbortSignal,
  ) {
    this.details.open = true
    this.container.replaceChildren(this.details)
    document.addEventListener('pointerdown', event => {
      if (!this.menu?.parentElement?.contains(event.target as Node)) this.closeMenu()
    }, { signal })
    this.container.addEventListener('focusout', event => {
      if (event.relatedTarget && !this.menu?.parentElement?.contains(event.relatedTarget as Node)) this.closeMenu()
    }, { signal })
    for (const type of ['keydown', 'keyup', 'beforeinput', 'input', 'copy', 'cut', 'paste']) {
      this.container.addEventListener(type, event => event.stopPropagation(), { signal })
    }
  }

  get focused(): boolean {
    return this.container.contains(document.activeElement)
  }

  reset(): void {
    this.current = null
    this.properties = []
    this.details.open = true
  }

  render(envelope: MarkdownEnvelope, mode: EditorMode): void {
    const frontmatter = envelope.frontmatter
    const visible = mode !== 'source' && (!!frontmatter || envelope.hasUnclosedFrontmatter)
    this.container.hidden = !visible
    this.closeMenu()
    this.addButton = null
    if (!visible) return

    if (frontmatter !== this.current) {
      this.current = frontmatter
      this.properties = Object.entries(frontmatter?.data ?? {}).map(([key, value]) => ({
        key, value, type: inferPropertyType(value),
      }))
    }
    const labels = editorStrings().frontmatter
    const editable = mode === 'wysiwyg' && editableFrontmatter(envelope)
    const heading = document.createElement('summary')
    heading.textContent = labels.title
    this.rows.className = 'md-fm-rows'
    this.rows.replaceChildren(...this.properties.filter(row => editable || row.key !== null).map(row => this.row(row, editable)))
    this.details.replaceChildren(heading, this.rows)

    const message = envelope.hasUnclosedFrontmatter ? labels.unclosed
      : frontmatter?.error ? `${editorStrings().parseError} — ${frontmatter.error}`
      : frontmatter?.format === 'toml' ? labels.readOnlyTOML : ''
    if (message) {
      const status = document.createElement('p')
      status.className = 'md-fm-status'
      status.setAttribute('role', 'status')
      status.textContent = message
      this.details.append(status)
    }
    if (editable) {
      this.addButton = button(`+ ${labels.add}`, () => this.addProperty())
      this.addButton.className = 'md-fm-add'
      this.details.append(this.addButton)
    }
  }

  addProperty(): void {
    if (!this.addButton) return
    this.closeMenu()
    this.details.open = true
    const property: Row = { key: null, value: '', type: 'text' }
    this.properties.push(property)
    const row = this.row(property, true)
    this.rows.append(row)
    row.querySelector('input')?.focus()
  }

  private commit(): void {
    this.current = this.change(this.properties.flatMap(({ key, value }) => key === null ? [] : [[key, value]]))
  }

  private row(property: Row, editable: boolean): HTMLElement {
    const labels = editorStrings().frontmatter
    const row = document.createElement('div')
    row.className = 'md-fm-row'
    const name = document.createElement('div')
    name.className = 'md-fm-name'
    const value = document.createElement('div')
    value.className = 'md-fm-value'
    value.dataset.tags = String(property.key === 'tags')
    row.append(name, value)

    const glyph = document.createElement('span')
    glyph.className = 'md-fm-icon'
    glyph.textContent = icons[property.type]
    glyph.setAttribute('aria-hidden', 'true')
    if (!editable) {
      name.append(glyph, document.createTextNode(property.key ?? ''))
      this.renderValue(value, property, false)
      return row
    }

    const key = input(labels.key, property.key ?? '')
    key.placeholder = labels.key
    const type = button(icons[property.type], () => {
      if (this.menu?.parentElement === row) this.closeMenu()
      else openMenu()
    })
    type.className = 'md-fm-icon'
    type.setAttribute('aria-expanded', 'false')
    const describeType = () => {
      type.textContent = icons[property.type]
      type.title = labels[property.type]
      type.setAttribute('aria-label', labels[property.type])
    }
    describeType()
    name.append(type, key)
    const openMenu = () => this.openMenu(row, type, property, () => {
      describeType()
      this.renderValue(value, property, true)
      type.focus()
    })
    row.addEventListener('contextmenu', event => {
      event.preventDefault()
      openMenu()
    })
    onInput(key, () => {
      const next = key.value
      const duplicate = this.properties.some(other => other !== property && other.key === next)
      setInvalid(key, duplicate ? labels.duplicate : next.trim() ? '' : labels.emptyKey)
      if (!key.validity.valid || next === property.key) return
      property.key = next
      value.dataset.tags = String(next === 'tags')
      this.commit()
    })
    key.addEventListener('keydown', event => {
      if (event.key !== 'Enter' || event.isComposing) return
      event.preventDefault()
      if (property.key !== null && key.reportValidity()) {
        value.querySelector<HTMLElement>('input, textarea')?.focus()
      }
    })
    this.renderValue(value, property, true)
    return row
  }

  private closeMenu(): void {
    this.menu?.parentElement?.querySelector('button[aria-expanded]')?.setAttribute('aria-expanded', 'false')
    this.menu?.remove()
    this.menu = null
  }

  private openMenu(row: HTMLElement, anchor: HTMLButtonElement, property: Row, refresh: () => void): void {
    this.closeMenu()
    const labels = editorStrings().frontmatter
    const menu = document.createElement('div')
    menu.className = 'md-fm-menu'
    menu.setAttribute('role', 'group')
    menu.setAttribute('aria-label', labels.key)
    if (property.type !== 'complex') {
      for (const type of propertyTypes) {
        const choice = button(`${icons[type]}  ${labels[type]}`, () => {
          if (type !== property.type) {
            const previous = property.value
            const text = Array.isArray(previous) ? previous.join(', ') : String(previous ?? '')
            property.value = type === 'list' ? (text ? [previous] : []) : propertyValue(type, text) ?? null
            property.type = type
            if (property.key !== null) this.commit()
          }
          this.closeMenu()
          refresh()
        })
        choice.setAttribute('aria-pressed', String(type === property.type))
        menu.append(choice)
      }
    }
    const remove = button(labels.remove, () => {
      this.closeMenu()
      this.properties = this.properties.filter(other => other !== property)
      const next = row.nextElementSibling ?? row.previousElementSibling
      row.remove()
      if (property.key !== null) this.commit()
      const nextInput = next?.querySelector('input') ?? this.addButton
      nextInput?.focus()
    })
    remove.className = 'md-fm-remove'
    menu.append(remove)
    menu.addEventListener('keydown', event => {
      if (event.key !== 'Escape') return
      event.preventDefault()
      this.closeMenu()
      anchor.focus()
    })
    this.menu = menu
    anchor.setAttribute('aria-expanded', 'true')
    row.append(menu)
    menu.querySelector('button')?.focus()
  }

  private renderValue(cell: HTMLElement, property: Row, editable: boolean): void {
    const labels = editorStrings().frontmatter
    const { type, value } = property
    cell.replaceChildren()
    if (type === 'complex') {
      const summary = document.createElement('span')
      summary.className = 'md-fm-muted'
      summary.textContent = Array.isArray(value) ? '[…]' : '{…}'
      summary.title = labels.complex
      cell.append(summary)
      return
    }
    if (type === 'list') {
      this.renderList(cell, property, editable)
      return
    }
    if (!editable) {
      cell.textContent = String(value ?? '—')
      return
    }
    if (typeof value === 'string' && value.includes('\n')) {
      const control = document.createElement('textarea')
      control.setAttribute('aria-label', labels.value)
      control.rows = Math.min(6, value.split('\n').length)
      control.value = value
      onInput(control, () => this.setValue(property, control.value))
      cell.append(control)
      return
    }
    const control = input(labels.value, String(value ?? ''))
    if (type === 'checkbox') {
      control.type = 'checkbox'
      control.checked = value === true
      control.addEventListener('change', () => this.setValue(property, control.checked))
    } else {
      if (type === 'number' && (typeof value !== 'number' || Number.isFinite(value))) {
        control.type = 'number'
        control.step = 'any'
        control.inputMode = 'decimal'
      }
      if (type === 'date') control.placeholder = 'YYYY-MM-DD'
      if (type === 'datetime') control.placeholder = 'YYYY-MM-DD HH:mm:ss'
      onInput(control, () => {
        const next = control.validity.badInput ? undefined : propertyValue(type, control.value)
        setInvalid(control, next === undefined ? labels.invalidValue : '')
        if (next !== undefined) this.setValue(property, next)
      })
      control.addEventListener('keydown', event => {
        if (event.key !== 'Enter' || event.isComposing) return
        event.preventDefault()
        if (control.reportValidity()) control.blur()
      })
    }
    cell.append(control)
  }

  private renderList(cell: HTMLElement, property: Row, editable: boolean): void {
    const labels = editorStrings().frontmatter
    const items = property.value as unknown[]
    const field = input(labels.addItem)
    field.placeholder = labels.addItem
    field.className = 'md-fm-list-input'
    const update = (next: unknown[]) => {
      this.setValue(property, next)
      this.renderValue(cell, property, true)
      cell.querySelector('input')?.focus()
    }
    for (const [index, item] of items.entries()) {
      const pill = document.createElement('span')
      pill.className = 'md-fm-pill'
      pill.textContent = String(item ?? '—')
      if (editable) {
        const remove = button('×', () => update(items.filter((_item, i) => i !== index)))
        remove.setAttribute('aria-label', `${labels.removeItem} — ${pill.textContent}`)
        pill.append(remove)
      }
      cell.append(pill)
    }
    if (!editable) return
    field.addEventListener('keydown', event => {
      if (event.isComposing || event.metaKey || event.ctrlKey || event.altKey) return
      if (event.key === 'Enter') {
        event.preventDefault()
        const text = field.value.trim()
        if (text) update([...items, text])
      } else if (event.key === 'Backspace' && !field.value && items.length) {
        event.preventDefault()
        update(items.slice(0, -1))
      }
    })
    cell.append(field)
  }

  private setValue(property: Row, value: unknown): void {
    if (Object.is(value, property.value)) return
    property.value = value
    if (property.key !== null) this.commit()
  }
}
