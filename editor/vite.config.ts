import { defineConfig } from 'vitest/config'

export default defineConfig({
  base: './',
  build: {
    outDir: 'dist',
    emptyOutDir: true,
    rollupOptions: {
      output: {
        manualChunks(id) {
          if (/node_modules\/(?:marked|yaml|smol-toml)\//.test(id)) return 'markdown-parser'
          if (/node_modules\/(?:lowlight|highlight\.js)\//.test(id)) return 'syntax-highlighting'
          return undefined
        },
      },
    },
  },
  test: {
    environment: 'jsdom',
    setupFiles: ['./tests/setup.ts'],
    restoreMocks: true,
  },
})
