import { defineConfig } from '@playwright/test'

export default defineConfig({
  testDir: './e2e',
  testMatch: '**/*.pw.ts',
  globalSetup: './e2e/global-setup.ts',
  outputDir: '../build/playwright-results',
  fullyParallel: false,
  workers: 1,
  reporter: 'list',
  use: {
    ...(process.env.TARO_EDITOR_BROWSER === 'chrome'
      ? { channel: 'chrome' }
      : { browserName: 'webkit' }),
    viewport: { width: 1200, height: 900 },
    deviceScaleFactor: 2,
    colorScheme: 'light',
    actionTimeout: 15_000,
  },
})
