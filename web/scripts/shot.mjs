// Screenshot helper: node scripts/shot.mjs [url] [out.png] [waitMs] [js-to-eval]
import { chromium } from 'playwright-core';
const [url = 'http://localhost:5173/', out = '/tmp/claude-1000/s/210405582029/scratchpad/shot.png', wait = '1500', js = ''] = process.argv.slice(2);
const browser = await chromium.launch({ executablePath: '/usr/bin/google-chrome', args: ['--use-gl=angle', '--enable-unsafe-swiftshader'] });
const page = await browser.newPage({ viewport: { width: 1280, height: 800 } });
page.on('console', (m) => console.log('[console]', m.type(), m.text()));
page.on('pageerror', (e) => console.log('[pageerror]', e.stack ?? e.message));
await page.goto(url);
await page.waitForTimeout(+wait);
if (js) console.log('[eval]', JSON.stringify(await page.evaluate(js)));
await page.screenshot({ path: out });
await browser.close();
console.log('saved', out);
