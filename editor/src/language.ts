const strings = {
  en: {
    editor: 'Markdown editor',
    source: 'Markdown source',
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
