const strings = {
  en: {
    editor: 'Markdown editor',
    source: 'Markdown source',
    frontmatter: {
      title: 'Properties', add: 'Add property', key: 'Property name', value: 'Property value',
      addItem: 'Add list item', removeItem: 'Remove list item', remove: 'Remove property',
      duplicate: 'A property with this name already exists.', emptyKey: 'Enter a property name.',
      invalidValue: 'Enter a valid value.', unclosed: 'Frontmatter is missing its closing delimiter.',
      complex: 'Nested value', readOnlyTOML: 'TOML properties are read-only.',
      text: 'Text', list: 'List', checkbox: 'Checkbox', number: 'Number', date: 'Date', datetime: 'Date & time',
    },
    parseError: 'Parse Error',
    setCodeLanguage: 'Set code language',
    editDiagram: 'Edit',
    diagramSource: 'Mermaid source',
    cancel: 'Cancel',
    apply: 'Apply',
    copyCode: 'Copy code',
    codeCopied: 'Copied',
    plainText: 'Plain Text',
  },
  'zh-CN': {
    editor: 'Markdown 编辑器',
    source: 'Markdown 源码',
    frontmatter: {
      title: '笔记属性', add: '添加属性', key: '属性名', value: '属性值',
      addItem: '添加列表项', removeItem: '移除列表项', remove: '移除属性',
      duplicate: '此属性名已存在。', emptyKey: '请输入属性名。',
      invalidValue: '请输入有效的值。', unclosed: 'Frontmatter 缺少结束分隔符。',
      complex: '嵌套值', readOnlyTOML: 'TOML 属性仅供查看。',
      text: '文本', list: '列表', checkbox: '复选框', number: '数字', date: '日期', datetime: '日期和时间',
    },
    parseError: '解析错误',
    setCodeLanguage: '设置代码语言',
    editDiagram: '编辑',
    diagramSource: 'Mermaid 源码',
    cancel: '取消',
    apply: '应用',
    copyCode: '复制代码',
    codeCopied: '已复制',
    plainText: '纯文本',
  },
}

export function editorLanguage(language: string): keyof typeof strings {
  return language.toLowerCase().startsWith('zh') ? 'zh-CN' : 'en'
}

export function editorStrings() {
  return strings[editorLanguage(document.documentElement.lang)]
}

export function localizeCodeCopyButton(button: HTMLButtonElement): void {
  const labels = editorStrings()
  const label = button.dataset.copied ? labels.codeCopied : labels.copyCode
  button.setAttribute('aria-label', label)
  button.title = label
}
