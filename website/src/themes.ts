import data from './themes.json'

export interface Theme {
  id: string
  scheme: 'light' | 'dark'
  page: string
  code: string
  text: string
  accent: string
  glass?: number
  themeCSS: string
  layoutCSS: string
}

export const themes = data as Theme[]
