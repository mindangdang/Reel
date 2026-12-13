const assert = require('node:assert/strict');
const { mkdirSync, realpathSync } = require('node:fs');
const { dirname, resolve } = require('node:path');
const { runSocialing } = require('./socialing.cjs');

const scenarios = { socialing: runSocialing };
const button = (page, name) => page.getByRole('button', { name, exact: typeof name === 'string' }).first();
const heading = (page, name) => page.getByRole('heading', { name, exact: true }).first();
const text = (page, copy) => page.getByText(copy, { exact: true }).filter({ visible: true }).first();
const visible = (locator) => locator.waitFor({ timeout: 60000 });
async function main() {
  const playwright = process.env.PLAYWRIGHT_BIN;
  if (!playwright) throw new Error('Start Playwright with npm run test:e2e.');
  const { chromium } = require(dirname(realpathSync(playwright)));
  const base = new URL(process.env.DONGNE_E2E_URL || 'http://localhost:8081');
  assert.ok(['localhost', '127.0.0.1'].includes(base.hostname), 'Browser tests use a local Expo server.');
  const apiPort = process.env.DONGNE_E2E_API_PORT;
  assert.ok(apiPort, 'Set DONGNE_E2E_API_PORT to the disposable Supabase API port.');
  const name = process.argv[2];
  assert.ok(Object.hasOwn(scenarios, name), 'Choose a browser suite.');
  const navigationTimeout = Number(process.env.DONGNE_E2E_NAVIGATION_TIMEOUT_MS ?? 180000);
  assert.ok(Number.isSafeInteger(navigationTimeout) && navigationTimeout > 0);
  const captureScreenshots = process.env.DONGNE_E2E_SCREENSHOTS === '1';
  const screenshots = resolve(process.env.DONGNE_E2E_SCREENSHOT_DIR || 'screenshots/local', name);

  const open = async (page, route, target) => {
    await page.goto(new URL(route, base).href, { waitUntil: 'domcontentloaded', timeout: navigationTimeout });
    await visible(target);
  };

  async function shot(page, name) {
    await page.evaluate(() => document.fonts.ready);
    assert.ok(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1), name);
    if (captureScreenshots) {
      await page.screenshot({ path: resolve(screenshots, name + '.png'), animations: 'disabled' });
    }
  }

  if (captureScreenshots) mkdirSync(screenshots, { recursive: true });
  const browser = await chromium.launch({ channel: 'chromium' });
  try {
    await scenarios[name]({ browser, apiPort, base, button, heading, text, visible, open, shot });
  } catch (error) {
    if (captureScreenshots) {
      const pages = browser.contexts().flatMap((context) => context.pages());
      await Promise.allSettled(pages.map((page, index) => page.screenshot({
        path: resolve(screenshots, `failure-session-${index + 1}.png`),
      })));
    }
    throw error;
  } finally {
    await browser.close();
  }
}

module.exports = Object.keys(scenarios);

if (require.main === module) {
  main().catch((error) => {
    console.error(error.stack || error.message);
    process.exitCode = 1;
  });
}
