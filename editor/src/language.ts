const strings = {
  en: {
    editor: 'Markdown editor',
    source: 'Markdown source',
    parseError: 'Parse Error',
    setCodeLanguage: 'Set code language',
    diagramMenu: 'More actions',
    expandDiagram: 'Expand diagram',
    copyCode: 'Copy code',
    wrapCode: 'Wrap lines',
    copied: 'Copied',
    plainText: 'Plain Text',
  },
  'zh-CN': {
    editor: 'Markdown 编辑器',
    source: 'Markdown 源码',
    parseError: '解析错误',
    setCodeLanguage: '设置代码语言',
    diagramMenu: '更多操作',
    expandDiagram: '放大查看',
    copyCode: '复制代码',
    wrapCode: '自动换行',
    copied: '已复制',
    plainText: '纯文本',
  },
}

export function editorLanguage(language: string): keyof typeof strings {
  return language.toLowerCase().startsWith('zh') ? 'zh-CN' : 'en'
}

export function editorStrings() {
  return strings[editorLanguage(document.documentElement.lang)]
}
