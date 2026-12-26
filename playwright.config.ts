import { defineConfig, devices } from "@playwright/test";

// Smoke tests: a few end-to-end checks that the built app starts, renders and
// talks to Supabase. They run against a production build (`npm run build`
// first) and a local Supabase (`npx supabase start`), in CI and on the laptop.
export default defineConfig({
  testDir: "e2e",
  testMatch: "**/*.spec.ts",
  // One worker: the tests share one local database.
  workers: 1,
  retries: process.env.CI ? 1 : 0,
  reporter: process.env.CI ? [["list"], ["html", { open: "never" }]] : "list",
  use: {
    baseURL: "http://localhost:3000",
    trace: "retain-on-failure",
  },
  projects: [
    {
      name: "mobile-chromium",
      // Mobile-first: an iPhone-sized viewport (375 px wide), Chromium engine.
      use: { ...devices["Desktop Chrome"], viewport: { width: 375, height: 812 }, hasTouch: true },
    },
  ],
  webServer: {
    command: "npm run start",
    url: "http://localhost:3000/login",
    // On the laptop the app is often already running: use it.
    reuseExistingServer: !process.env.CI,
    timeout: 120_000,
  },
});
