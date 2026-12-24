// Plays the trips preset in headless Chrome with real touches, at a phone's size upright and on its side: opens a
// rock from its card, slides the arrival, flies there and home, and lets the fleet take over. Needs a server.
//   node scripts/trips-check.mjs [http://localhost:5173/]       env CHROME, SHOTS=dir (screenshots)
// Waits are for conditions with a deadline, never for a time.
import { chromium } from 'playwright-core';
import assert from 'node:assert/strict';
import path from 'node:path';

const base = process.argv[2] ?? 'http://localhost:5173/';
const browser = await chromium.launch({ executablePath: process.env.CHROME ?? '/usr/bin/google-chrome', args: ['--use-gl=angle', '--enable-unsafe-swiftshader'] });
const HOME = 3, ROCK = 1002;

for (const [w, h] of [[390, 844], [844, 390]]) {
  const page = await browser.newPage({ viewport: { width: w, height: h }, deviceScaleFactor: 2, hasTouch: true });
  page.setDefaultTimeout(30000);
  const errors = [];
  page.on('pageerror', (e) => errors.push(e.message));
  const u = new URL(base); u.searchParams.set('x', 'trips');
  await page.goto(u.href);
  await page.waitForFunction(() => window.app?.world.step > 20);
  const shot = async (n) => { if (process.env.SHOTS) await page.screenshot({ path: path.join(process.env.SHOTS, `trips-${w}-${n}.png`) }); };
  const press = (name) => page.getByRole('button', { name }).tap();
  const until = (f, a) => page.waitForFunction(f, a);
  const slideTo = async (sec) => { const b = await page.getByRole('slider').boundingBox(); await page.mouse.move(b.x + b.width * 0.5, b.y + 40); await page.mouse.down(); await page.mouse.move(b.x + (b.width * sec) / 90, b.y + 40, { steps: 12 }); await page.mouse.up(); };
  const plan = () => page.evaluate(() => { const k = window.app.desk; return { arrival: k.arrival, fuel: k.trip?.fuel, dep: k.trip?.dep, options: k.options.filter((o) => o.trip).map((o) => [(o.arr - window.app.world.step) / 120, k.verdict(o.trip).ok, k.verdict(o.trip).room]) }; });

  await shot('start');
  // A tap on a rock shows its card; from there, a plan. (Tapped where it is on that very frame.)
  const at = await page.evaluate((r) => { window.app.paused = true; return window.app.bodyScreen(r); }, ROCK);
  await page.touchscreen.tap(at[0], at[1]);
  await until((r) => window.tripBar.rock === r, ROCK);
  await page.evaluate(() => { window.app.paused = false; });
  await page.getByText('Fly there once').waitFor();
  await shot('card');
  await press('Plan trip');
  await until(() => window.app.draftReady && window.app.desk.done);
  await shot('plan');
  const p = await plan(), ok = p.options.filter((o) => o[1]);
  assert(ok.length > 10, `only ${ok.length} arrivals to choose from`);
  // Slide to the soonest arrival that can be flown, then to the latest: each is a different trip, and flyable.
  for (const s of [ok[0][0], ok.at(-1)[0], ok[Math.floor(ok.length / 2)][0]]) {
    await slideTo(s);
    await until((x) => Math.abs(window.app.desk.arrival - x) < 1.5 && (window.app.draftReady || window.app.desk.why()), s);
  }
  await shot('slid');
  if (!(await page.evaluate(() => window.app.draftReady))) await slideTo(p.arrival);
  await until(() => window.app.draftReady);
  const want = await page.evaluate(() => { const f = window.app.landingFuel(); return { step: f.step, fuel: f.fuel, body: f.body }; });
  await press('Launch');
  await until(() => !window.app.draft);
  await page.evaluate(() => { window.app.speedIdx = 5; });
  await until((r) => window.app.world.body(window.app.game.pilot)?.attach?.host === r, ROCK);
  const got = await page.evaluate(() => { const b = window.app.world.body(window.app.game.pilot); return { step: b.attach.step, fuel: b.fuel }; });
  assert(Math.abs(got.step - want.step) <= 1 && Math.abs(got.fuel - want.fuel) < 1e-6, `flew ${JSON.stringify(got)}, shown ${JSON.stringify(want)}`);
  await until(() => { const a = window.app, s = a.game.ships.find((q) => q.id === a.game.pilot); return s.cargo >= a.rules.capOf(s) - 1e-6; });
  // Home: on a rock the plan starts out as the way home.
  await press('Plan a burn');
  await until((home) => window.app.draft?.target === home && window.app.draftReady && window.app.desk.done, HOME);
  await shot('home');
  await press('Launch');
  await until(() => window.app.game.markets[0].delivered > 0);
  // The robot it pays for takes up the lane by itself.
  await until(() => window.app.game.ships.some((s) => s.id !== window.app.game.pilot && s.run?.lane > 0 && !window.app.world.body(s.id)?.attach));
  await page.evaluate(() => { window.app.speedIdx = 6; });
  await until(() => window.app.game.ships.length >= 5);
  await shot('fleet');
  assert.deepEqual(errors, []);
  console.log(`${w}x${h}: ok, ${ok.length} arrivals to choose from`);
  await page.close();
}
await browser.close();
