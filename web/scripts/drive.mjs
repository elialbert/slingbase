// Scripted browser session: node scripts/drive.mjs <url> '<json steps>'
// steps: {wait:ms} {eval:"js"} {down:[x,y]} {move:[x,y]} {up:1} {key:"k"} {shot:"name"} {click:[x,y]} {wheel:[x,y,dy]}
import { chromium } from 'playwright-core';
const [url, json] = process.argv.slice(2);
const steps = JSON.parse(json);
const dir = process.env.SHOT_DIR ?? '/tmp/claude-1000/s/210405582029/scratchpad/';
const browser = await chromium.launch({ executablePath: '/usr/bin/google-chrome', args: ['--use-gl=angle', '--enable-unsafe-swiftshader'] });
const mobile = !!process.env.MOBILE;
const page = await browser.newPage(mobile ? { viewport: { width: 390, height: 844 }, deviceScaleFactor: 3, isMobile: true, hasTouch: true } : { viewport: { width: 1280, height: 800 } });
page.on('console', (m) => { if (!m.text().includes('[vite]')) console.log('[console]', m.type(), m.text()); });
page.on('pageerror', (e) => console.log('[pageerror]', e.stack ?? e.message));
await page.goto(url);
await page.waitForTimeout(800);
for (const s of steps) {
  if (s.wait) await page.waitForTimeout(s.wait);
  if (s.eval) console.log('[eval]', JSON.stringify(await page.evaluate(s.eval)));
  if (s.downAt) { const [x, y] = await page.evaluate(`app.bodyScreen(${s.downAt})`); s.down = [x, y]; s._o = [x, y]; globalThis._o = [x, y]; }
  if (s.rel) s.move = [globalThis._o[0] + s.rel[0], globalThis._o[1] + s.rel[1]];
  if (s.down) { await page.mouse.move(...s.down); await page.mouse.down(); }
  if (s.move) await page.mouse.move(s.move[0], s.move[1], { steps: 8 });
  if (s.up) await page.mouse.up();
  if (s.click) await page.mouse.click(...s.click);
  if (s.key) await page.keyboard.press(s.key);
  if (s.wheel) { await page.mouse.move(s.wheel[0], s.wheel[1]); await page.mouse.wheel(0, s.wheel[2]); }
  if (s.shot) { await page.screenshot({ path: dir + s.shot + '.png' }); console.log('shot', dir + s.shot + '.png'); }
}
await browser.close();
