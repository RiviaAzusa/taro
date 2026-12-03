import { defineConfig } from 'vite'

export default defineConfig({
  publicDir: false,
  build: {
    outDir: 'dist',
    emptyOutDir: false,
    lib: {
      entry: 'src/mermaid/render.ts',
      name: 'TaroMermaid',
      formats: ['iife'],
      fileName: () => 'mermaid.js',
    },
    rollupOptions: {
      output: {
        inlineDynamicImports: true,
        banner: '/*! Flowchart styling adapted from RiviaAzusa/mermaid-beautified (MIT). See mermaid-LICENSE.txt. */',
      },
    },
  },
})
