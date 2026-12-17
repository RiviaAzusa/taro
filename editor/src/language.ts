const strings = {
  en: {
    editor: 'Markdown editor',
    source: 'Markdown source',
    parseError: 'Parse Error',
    setCodeLanguage: 'Set code language',
    editDiagram: 'Edit',
    copyCode: 'Copy code',
    wrapCode: 'Wrap lines',
    copyImage: 'Copy image',
    copied: 'Copied',
    plainText: 'Plain Text',
  },
  'zh-CN': {
    editor: 'Markdown 编辑器',
    source: 'Markdown 源码',
    parseError: '解析错误',
    setCodeLanguage: '设置代码语言',
    editDiagram: '编辑',
    copyCode: '复制代码',
    wrapCode: '自动换行',
    copyImage: '复制图片',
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
