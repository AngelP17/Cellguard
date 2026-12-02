// Take canonical "locked gate" dashboard screenshot with xyOps fabric evidence.
// Self-seeds the full degradation + evaluate so gate is 423 + DB-backed evidence (nightly-fulfillment-sync etc).

const { chromium } = require('playwright');
const path = require('path');
const fs = require('fs');

const BASE = process.env.BASE_URL || 'http://127.0.0.1:3456';
const OUT = path.resolve(__dirname, '..', 'docs/media');

async function seedLocked() {
  const shard = 'shard-default';
  const steps = [
    ['/api/inject-failures', { shard, queue: 'default', minutes: 5, error_rate: 0.15, total: 2000, p95_latency_ms: 650 }],
    ['/api/evaluate', { shard, window_minutes: 60 }]
  ];
  for (const [route, body] of steps) {
    const response = await fetch(new URL(route, BASE), {
      method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body)
    });
    if (!response.ok) throw new Error(`${route} returned HTTP ${response.status}`);
  }
  const gate = await fetch(new URL('/api/release-gate/check?shard=shard-default', BASE));
  if (gate.status !== 423 || (await gate.json()).allowed !== false) {
    throw new Error('The demo gate must return HTTP 423 before capturing the locked dashboard.');
  }
}

async function waitForLockedUI(page) {
  await page.waitForLoadState('networkidle', { timeout: 18000 }).catch(() => {});
  await page.waitForSelector('text=XYOPS FABRIC EVIDENCE', { timeout: 12000, state: 'visible' });
  await page.waitForSelector('text=423 LOCKED', { timeout: 8000, state: 'visible' });
  await page.waitForSelector('text=nightly-fulfillment-sync', { timeout: 6000, state: 'visible' });
  // Force paint of lower dense content (Hotwire, charts, long lists)
  await page.evaluate(async () => {
    window.scrollTo(0, document.body.scrollHeight || 2000);
    await new Promise(r => setTimeout(r, 500));
    window.scrollTo(0, 0);
    await new Promise(r => setTimeout(r, 300));
  });
  await page.waitForTimeout(1100);
}

(async () => {
  fs.mkdirSync(OUT, { recursive: true });
  await seedLocked();
  const browser = await chromium.launch({ headless: true, args: ['--disable-gpu'] });
  const context = await browser.newContext({ viewport: { width: 1440, height: 1200 }, deviceScaleFactor: 2, reducedMotion: 'reduce', colorScheme: 'dark' });
  const page = await context.newPage();
  page.on('console', m => { if (m.type()==='error') console.error('[page locked]', m.text()); });
  await page.goto(BASE + '/dashboard', { waitUntil: 'domcontentloaded', timeout: 30000 });
  await waitForLockedUI(page);
  await page.screenshot({ path: path.join(OUT, 'dashboard-locked.png'), fullPage: true });
  await browser.close();
  console.log('dashboard-locked.png captured (canonical locked state)');
})();
