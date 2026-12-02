const strings = {
  en: {
    editor: 'Markdown editor',
    source: 'Markdown source',
    parseError: 'Parse Error',
    setCodeLanguage: 'Set code language',
  },
  'zh-CN': {
    editor: 'Markdown 编辑器',
    source: 'Markdown 源码',
    parseError: '解析错误',
    setCodeLanguage: '设置代码语言',
  },
}

export function editorLanguage(language: string): keyof typeof strings {
  return language.toLowerCase().startsWith('zh') ? 'zh-CN' : 'en'
}

export function editorStrings() {
  return strings[editorLanguage(document.documentElement.lang)]
}
