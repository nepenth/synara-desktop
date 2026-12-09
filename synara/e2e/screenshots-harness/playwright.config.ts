import { fileURLToPath } from 'node:url';
import { defineConfig, devices } from '@playwright/test';

export default defineConfig({
  globalSetup: fileURLToPath(new URL('../warm-harness.ts', import.meta.url)),
  metadata: { warmPages: ['/e2e/screenshots-harness/index.html'] },
  testDir: '.',
  testMatch: ['capture.spec.ts'],
  workers: 1,
  retries: 0,
  timeout: 60000,
  reporter: 'line',
  use: {
    baseURL: 'http://127.0.0.1:4193',
    headless: true,
    timezoneId: 'America/New_York',
    locale: 'en-US',
    colorScheme: 'dark',
  },
  webServer: {
    cwd: fileURLToPath(new URL('../..', import.meta.url)),
    command: 'node node_modules/vite/bin/vite.js --config e2e/screenshots-harness/vite.config.ts',
    url: 'http://127.0.0.1:4193',
    reuseExistingServer: false,
    timeout: 30000,
  },
  projects: [
    {
      name: 'webkit',
      use: {
        ...devices['Desktop Safari'],
        viewport: { width: 1280, height: 840 },
        deviceScaleFactor: 2,
      },
    },
    {
      name: 'chromium',
      use: {
        ...devices['Desktop Chrome'],
        viewport: { width: 1280, height: 840 },
        deviceScaleFactor: 2,
      },
    },
  ],
});
