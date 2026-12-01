import { defineConfig } from 'vitest/config'

export default defineConfig({
  base: './',
  plugins: [{
    name: 'taro-classic-offline-bundle',
    transformIndexHtml: {
      order: 'post',
      handler(html) {
        return html
          .replace(/<script\b([^>]*)\stype="module"([^>]*)>/g, '<script$1 defer$2>')
          .replace(/\s+crossorigin(?=[ >])/g, '')
      },
    },
  }],
  build: {
    outDir: 'dist',
    emptyOutDir: true,
    rollupOptions: {
      output: {
        inlineDynamicImports: true,
        format: 'iife',
        name: 'TaroEditor',
      },
    },
  },
  test: {
    environment: 'jsdom',
    setupFiles: ['./tests/setup.ts'],
    restoreMocks: true,
  },
})
