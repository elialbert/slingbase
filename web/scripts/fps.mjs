// Frame rate of the arcade in headless Chrome with CPU throttling (a stand-in
// for a phone; docs/performance-plan.md, Phase 0). Needs the dev server.
//   node scripts/fps.mjs [url]        env RATE=4 (CPU slowdown), PROFILE=dir (write .cpuprofile per state)
// States: aiming with the finger moving, the pilot flying (selected), zoomed out, and robots flying.
import { chromium } from 'playwright-core';
import fs from 'fs';
import path from 'path';

const url = process.argv[2] ?? 'http://localhost:5173/arcade.html?perf';
const rate = Number(process.env.RATE ?? 4);
const profDir = process.env.PROFILE;
const browser = await chromium.launch({ executablePath: process.env.CHROME ?? '/usr/bin/google-chrome', args: ['--use-gl=angle', '--enable-unsafe-swiftshader'] });
const page = await browser.newPage({ viewport: { width: 390, height: 844 }, deviceScaleFactor: 3 });
page.on('pageerror', (e) => console.log('[pageerror]', e.message));
await page.goto(url);
await page.waitForTimeout(1200);

await page.evaluate(() => window.app.fitView(420));
await page.waitForTimeout(300);

const cdp = await page.context().newCDPSession(page);
await cdp.send('Emulation.setCPUThrottlingRate', { rate });
const results = [];
const measure = async (label, ms, during) => {
  if (profDir) { await cdp.send('Profiler.enable'); await cdp.send('Profiler.setSamplingInterval', { interval: 200 }); await cdp.send('Profiler.start'); }
  const job = during ? during() : null;
  const r = await page.evaluate((ms) => new Promise((res) => {
    const ts = [], pred = [], steps = [];
    const t0 = performance.now();
    const f = (t) => { ts.push(t); pred.push(window.app.predFrameMs); steps.push(window.app.predSteps); if (t - t0 < ms) requestAnimationFrame(f); else res({ ts, pred, steps }); };
    requestAnimationFrame(f);
  }), ms);
  if (job) await job;
  if (profDir) {
    const { profile } = await cdp.send('Profiler.stop');
    fs.mkdirSync(profDir, { recursive: true });
    fs.writeFileSync(path.join(profDir, label.replace(/\W+/g, '-') + '.cpuprofile'), JSON.stringify(profile));
  }
  const d = r.ts.slice(1).map((t, i) => t - r.ts[i]).sort((a, b) => a - b);
  const mean = (a) => a.reduce((x, y) => x + y, 0) / Math.max(1, a.length);
  const row = {
    state: label, fps: Math.round(d.length / (ms / 1000)), median: +d[d.length >> 1].toFixed(1), p95: +d[Math.floor(d.length * 0.95)].toFixed(1), max: Math.round(d.at(-1)),
    predMs: +mean(r.pred).toFixed(1), predSteps: Math.round(mean(r.steps)), ...(await page.evaluate(() => { const a = window.app, p = a.aim ? a.aimPred : a.coastPred; return { ships: a.game.ships.map((s) => s.id + (s.auto ? 'r' : '') + (a.world.body(s.id)?.attach ? 'd' : 'f')).join(' '), pilot: a.game.pilot, aiming: !!a.aim, selected: a.selected, pathSamples: p ? p.steps.length : 0, restarts: a.coastFollow.restarts + a.aimFollow.restarts }; })),
  };
  results.push(row);
  console.log(`${label.padEnd(24)} ${String(row.fps).padStart(3)} fps  median ${row.median} ms  p95 ${row.p95}  max ${row.max}  pred ${row.predMs} ms / ${row.predSteps} steps  [ships ${row.ships} pilot ${row.pilot} sel ${row.selected}${row.aiming ? ' aiming' : ''}, path ${row.pathSamples} samples, restarts ${row.restarts}]`);
};

// 1. Aiming from the start pad, finger moving every frame: a new long preview each frame.
const [x, y] = await page.evaluate(() => window.app.bodyScreen(window.app.game.pilot));
await page.mouse.move(x, y);
await page.mouse.down();
await page.mouse.move(x - 20, y + 100, { steps: 3 });
await measure('aiming, finger moving', 3000, async () => {
  const t0 = Date.now();
  for (let i = 0; Date.now() - t0 < 3000; i++) { await page.mouse.move(x - 20 + 12 * Math.sin(i / 5), y + 100 + 30 * Math.sin(i / 7), { steps: 1 }); await page.waitForTimeout(16); }
});
// 2. Let go: the pilot flies, selected, with its long coast path.
await page.mouse.move(x - 20, y + 110, { steps: 2 });
await page.mouse.up();
await page.evaluate(() => { const a = window.app; a.selected = a.game.pilot; });
await page.waitForTimeout(300);
await measure('flying, selected', 3000);
// 3. The same, zoomed out to the whole system (the clock runs faster).
await page.evaluate(() => { window.app.fitView(window.app.built.extent); window.app.cx = 0; window.app.cy = 0; });
await page.waitForTimeout(300);
await measure('zoomed out', 3000);
// 4. A robot in flight: the hand loop from test/arcade.test.ts at full speed, then on until a robot launches (the arcade keeps the pilot selected).
await cdp.send('Emulation.setCPUThrottlingRate', { rate: 1 });
await page.evaluate(() => {
  const app = window.app, P = 100;
  app.load();
  const S = app.session;
  S.commitInput({ kind: 'burn', ship: P, step: 60, dx: 0.9778630453949106, dy: -0.2092459424958849, dv: 4, accel: 40 });
  S.advance(1727);
  S.commitInput({ kind: 'burn', ship: P, step: 1727, dx: -0.9525440067931732, dy: 0.3044009118291323, dv: 13, accel: 40 });
  while (S.world.body(P).attach?.host !== 3 && S.world.step < 1727 + 7200) S.advance(1);
  const flying = () => app.game.ships.find((s) => s.auto && !S.world.body(s.id)?.attach);
  for (let n = 0; n < 120 * 400 && !flying(); n++) S.advance(1);
  const bot = flying();
  if (bot) S.advance(60);
  app.fitView(420);
});
await cdp.send('Emulation.setCPUThrottlingRate', { rate });
await page.waitForTimeout(300);
await measure('robots flying', 3000);
console.log('JSON ' + JSON.stringify({ rate, results }));
await browser.close();
