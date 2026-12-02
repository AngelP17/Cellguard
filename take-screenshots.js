const { chromium } = require('playwright');
const fs = require('node:fs/promises');
const path = require('node:path');

const output = path.join(__dirname, 'docs/media');
const base = process.env.BASE_URL || 'http://127.0.0.1:3456';

async function capture(page, route, heading, file) {
  const response = await page.goto(new URL(route, base).href, { waitUntil: 'domcontentloaded' });
  if (!response?.ok()) throw new Error(`${route} returned HTTP ${response?.status()}`);
  await page.getByText(heading, { exact: true }).first().waitFor();
  await page.evaluate(() => document.fonts.ready);
  await page.screenshot({ path: path.join(output, file), fullPage: true });
  console.log(file);
}

(async () => {
  await fs.mkdir(output, { recursive: true });
  const browser = await chromium.launch();
  try {
    const page = await browser.newPage({ deviceScaleFactor: 2, reducedMotion: 'reduce', colorScheme: 'dark' });
    const gate = await page.request.get(new URL('/api/release-gate/check?shard=shard-default', base).href);
    if (gate.status() !== 200 || (await gate.json()).allowed !== true) {
      throw new Error('Start with a seeded demo that has an open gate.');
    }
    for (const [label, size] of [['desktop', { width: 1440, height: 1200 }], ['mobile', { width: 375, height: 900 }]]) {
      await page.setViewportSize(size);
      await capture(page, '/', 'CellGuard', `landing-${label}.png`);
      await capture(page, '/incidents', 'Incidents', `incidents-${label}.png`);
      await capture(page, '/dashboard', 'Operations Fabric', label === 'desktop' ? 'dashboard-open.png' : 'dashboard-mobile.png');
    }
  } finally {
    await browser.close();
  }
})();
