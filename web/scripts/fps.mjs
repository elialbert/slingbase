// Frame rate in headless Chrome with CPU throttling (a stand-in for a phone; docs/performance-plan.md,
// Phase 0). Needs the dev server. The bare page is the game (cycler); the arcade is ?x=arcade&perf.
//   node scripts/fps.mjs [url]        env RATE=4 (CPU slowdown), PROFILE=dir (write .cpuprofile per state)
// States: aiming with the finger moving, the pilot flying (selected), zoomed out, and robots flying.
// With an experiment that has the draft editor (?x=risk, ?x=lanes): editing, sliding the later burn, flying, and
// (lanes) a loop being studied and robots flying. With ?x=trips: planning by arrival, and a fleet of 20.
// Cycler: ten probes, watching, and a finger pulling back and moving.
import { chromium } from 'playwright-core';
import fs from 'fs';
import path from 'path';

const url = process.argv[2] ?? 'http://localhost:5173/';
const rate = Number(process.env.RATE ?? 4);
const profDir = process.env.PROFILE;
const browser = await chromium.launch({ executablePath: process.env.CHROME ?? '/usr/bin/google-chrome', args: ['--use-gl=angle', '--enable-unsafe-swiftshader'] });
const page = await browser.newPage({ viewport: { width: 390, height: 844 }, deviceScaleFactor: 3 });
page.on('pageerror', (e) => console.log('[pageerror]', e.message));
await page.goto(url);
await page.waitForTimeout(1200);

if (await page.evaluate(() => !!window.toy)) { await toys(); await browser.close(); process.exit(0); }

/** Cycler at its busiest, a finger moving. */
async function toys() {
  await page.evaluate(() => {
    const T = window.toy, s = T.session;
    s.state.slots = 11;
    for (let k = 0; k < 10; k++) { const t = s.world.body(2), a = Math.atan2(t.vy, t.vx) + 1 + k * 0.5; s.commitAction({ kind: 'launch', dx: Math.cos(a), dy: Math.sin(a), dv: 3 + k * 0.7 }); for (let i = 0; i < 240; i++) T.step(); }
  });
  await page.waitForTimeout(800);
  const c = await page.context().newCDPSession(page);
  await c.send('Emulation.setCPUThrottlingRate', { rate });
  const run = async (label, ms, during) => {
    const job = during?.();
    const d = await page.evaluate((ms) => new Promise((res) => { const ts = [], t0 = performance.now(), f = (t) => { ts.push(t); if (t - t0 < ms) requestAnimationFrame(f); else res(ts.slice(1).map((q, i) => q - ts[i]).sort((a, b) => a - b)); }; requestAnimationFrame(f); }), ms);
    await job;
    console.log(`${label.padEnd(28)} ${String(Math.round(d.length / (ms / 1000))).padStart(3)} fps  median ${d[d.length >> 1].toFixed(1)} ms  p95 ${d[Math.floor(d.length * 0.95)].toFixed(1)}  max ${Math.round(d.at(-1))}  [canvas ${await page.evaluate(() => document.getElementById('c').width / innerWidth)}x, sparks ${await page.evaluate(() => window.toy.sparks.live)}, probes ${await page.evaluate(() => window.toy.session.state.probes.length)}]`);
  };
  const wiggle = (x, y, ms) => async () => { const t0 = Date.now(); for (let i = 0; Date.now() - t0 < ms; i++) { await page.mouse.move(x + 45 * Math.sin(i / 6), y + 45 * Math.cos(i / 9)); await page.waitForTimeout(16); } };
  await run('watching', 4000);
  const [x, y] = await page.evaluate(() => window.toy.screenOf(2));
  await page.mouse.move(x, y); await page.mouse.down(); await page.mouse.move(x + 40, y + 40, { steps: 3 });
  await run('pulling back, finger moving', 4000, wiggle(x + 20, y + 20, 4000));
  await page.mouse.up();
  // A probe in hand (reticle, everything dimmed, its road) while a comet passes with every stage begun.
  await page.evaluate(() => { const T = window.toy, s = T.session, c = T.cfg, n = Math.ceil((s.step / 120 - c.cometFirst) / c.cometEvery) + 1; while (s.step / 120 < c.cometFirst + n * c.cometEvery - 4) T.step(); s.state.total = 5000; T.pick(s.state.probes[0].id); });
  await run('picked, comet, all stages', 4000);
  // Everything built: both relays and the gate unfolded where their seeds happen to be, Tide lit all the way,
  // a probe in hand (its road looks for the gate), then a seed in hand (L-points, the track it would settle on).
  await page.evaluate(() => {
    const T = window.toy, s = T.session, fling = (load, a) => { const t = s.world.body(2), b = Math.atan2(t.vy, t.vx) + a; s.commitAction({ kind: 'launch', dx: Math.cos(b), dy: Math.sin(b), dv: 7, load }); for (let i = 0; i < 600; i++) T.step(); };
    for (const [load, a] of [['relay', 0.3], ['gate', 0.2], ['relay', -0.2]]) { fling(load, a); const p = s.state.probes.find((q) => q.seed); if (p && load !== 'relay' || s.state.stations.length < 1) { s.commitAction({ kind: 'deploy', probe: p.id }); T.step(); } }
    for (let k = 0; k < 60; k++) s.state.flow.buckets[k] = 25;
    T.pick(s.state.probes.find((q) => !q.seed).id);
  });
  await run('built, flowing, probe picked', 4000);
  await page.evaluate(() => { const T = window.toy, p = T.session.state.probes.find((q) => q.seed); if (p) T.pick(p.id); });
  await run('seed in hand', 4000);
  console.log('stations', await page.evaluate(() => window.toy.session.state.stations.map((y) => y.kind).join(',')), 'seeds flying', await page.evaluate(() => window.toy.session.state.probes.filter((q) => q.seed).length));
}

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
    predMs: +mean(r.pred).toFixed(1), predSteps: Math.round(mean(r.steps)), ...(await page.evaluate(() => { const a = window.app, p = a.editing ? a.aimPred : a.coastPred; return { ships: a.game.ships.map((s) => s.id + (s.auto ? 'r' : '') + (a.world.body(s.id)?.attach ? 'd' : 'f')).join(' '), pilot: a.game.pilot, aiming: !!a.editing, selected: a.selected, pathSamples: p ? p.steps.length : 0, restarts: a.coastFollow.restarts + a.aimFollow.restarts }; })),
  };
  results.push(row);
  console.log(`${label.padEnd(24)} ${String(row.fps).padStart(3)} fps  median ${row.median} ms  p95 ${row.p95}  max ${row.max}  pred ${row.predMs} ms / ${row.predSteps} steps  [ships ${row.ships} pilot ${row.pilot} sel ${row.selected}${row.aiming ? ' aiming' : ''}, path ${row.pathSamples} samples, restarts ${row.restarts}]`);
};

if (await page.evaluate(() => window.app.settings.rules.trips)) {
  await trips();
  console.log('JSON ' + JSON.stringify({ rate, results }));
  await browser.close();
  process.exit(0);
}

/** ?x=trips: planning by arrival, then a big fleet at work. */
async function trips() {
  const plan = (to) => page.evaluate((to) => { const a = window.app; a.load(); a.startDraft(a.game.pilot); a.editDraft((d) => { d.target = to; }); window.asked = performance.now(); }, to);
  const took = async (what, f) => console.log(`   ${what}: ${Math.round(await (await page.waitForFunction(f)).jsonValue())} ms`);
  await plan(1005);
  await took('a trip to launch', () => window.app.draftReady && performance.now() - window.asked);
  await took('every arrival worked out', () => window.app.desk.done && performance.now() - window.asked);
  await plan(1003);
  await measure('looking for trips', 2000);
  await page.waitForFunction(() => window.app.desk.done);
  await measure('sliding the arrival', 3000, () => page.evaluate(() => new Promise((r) => { const t0 = performance.now(), f = () => { const t = performance.now() - t0; window.app.desk.setArrival(40 + 25 * Math.sin(t / 400)); if (t < 3000) requestAnimationFrame(f); else r(); }; f(); })));
  await page.keyboard.press('Escape');
  // The player's part of opening two rocks, played as fast as it goes; then their fleet, grown.
  for (const to of [1005, 1007]) for (const go of [to, 3]) {
    await page.evaluate((go) => { const a = window.app; a.startDraft(a.game.pilot); a.editDraft((d) => { d.target = go; }); }, go);
    await page.waitForFunction(() => window.app.draftReady);
    await page.evaluate((go) => { const a = window.app; a.commitDraft(); a.session.advance(240); for (let n = 0; n < 14400 && a.world.body(a.game.pilot)?.attach?.host !== go; n++) a.session.advance(1); a.session.advance(720); }, go);
  }
  await page.waitForFunction(() => { const a = window.app; for (let n = 0; n < 1200 && a.game.ships.length < 20; n++) a.session.advance(1); return a.game.ships.length >= 20; }, null, { timeout: 120000 });
  await measure('a fleet of 20', 4000);
  await page.evaluate(() => { window.app.speedIdx = 4; });
  await measure('a fleet of 20, 4x clock', 4000);
}

if (await page.evaluate(() => window.app.settings.lab?.editor === 'draft')) {
  await experiments();
  console.log('JSON ' + JSON.stringify({ rate, results }));
  await browser.close();
  process.exit(0);
}

async function experiments() {
  const plan = (l) => page.evaluate((l) => {
    const a = window.app;
    if (!a.startDraft(a.game.pilot)) throw new Error('no draft');
    a.editDraft((d) => { d.target = l.target; });
    a.setDraftBurn({ x: Math.cos(l.ang) * l.dv, y: Math.sin(l.ang) * l.dv });
  }, l);
  const ready = () => page.waitForFunction(() => window.app.draftReady);
  const launch = async () => { await ready(); await page.getByRole('button', { name: 'Launch' }).click(); };
  await page.evaluate(() => window.app.fitView(window.app.built.startExtent));
  // 1. The finger moves the burn every frame.
  await plan({ target: 1000, ang: 0.8, dv: 5 });
  const x = 195, y = 640;
  const wiggle = (ms) => async () => {
    const t0 = Date.now();
    for (let i = 0; Date.now() - t0 < ms; i++) { await page.mouse.move(x + 40 * Math.sin(i / 5), y + 30 * Math.sin(i / 7)); await page.waitForTimeout(16); }
  };
  await page.mouse.move(x, y); await page.mouse.down();
  await measure('editing, finger moving', 3000, wiggle(3000));
  await page.mouse.up();
  // 2. A later burn: its handle slid along the path, then its burn dragged.
  if (await page.evaluate(() => window.app.settings.lab.nodes > 0)) {
    await page.evaluate(() => { const a = window.app; a.setDraftBurn({ x: 3, y: 3 }); a.setNode(a.world.step + 1200); a.setDraftBurn({ x: 1, y: 1 }); });
    await ready();
    await page.waitForFunction(() => window.app.draftBase && window.app.nodeScreen());
    const [hx, hy] = await page.evaluate(() => window.app.nodeScreen());
    await page.mouse.move(hx, hy); await page.mouse.down();
    await measure('sliding the later burn', 3000, async () => {
      const t0 = Date.now();
      for (let i = 0; Date.now() - t0 < 3000; i++) { await page.mouse.move(hx + 50 * Math.sin(i / 9), hy + 50 * Math.sin(i / 9)); await page.waitForTimeout(16); }
    });
    await page.mouse.up();
    await page.mouse.move(x, y); await page.mouse.down();
    await measure('changing the later burn', 3000, wiggle(3000));
    await page.mouse.up();
  }
  await page.keyboard.press('Escape');
  // 3. In flight, at the ordinary pace and fast.
  await plan({ target: 1000, ang: 0.8, dv: 5 });
  await launch();
  await measure('flying', 3000);
  await page.evaluate(() => { const a = window.app; const t = () => { if (!a.failed) a.fast = true; requestAnimationFrame(t); }; if (a.settings.rules.fuelLoads) return; t(); });
  await measure('fast coast', 3000);
  if (!(await page.evaluate(() => window.app.settings.rules.fuelLoads))) return;
  // 4. Two measured trips teach the rich loop: its study, a slice a frame, then robots on it.
  await page.evaluate(() => {
    const a = window.app, S = () => a.session;
    a.load();
    for (const l of [{ target: 1001, wait: 21, ang: 5.45415391248228, dv: 1.2599999999999998, steps: 2716 }, { target: 3, wait: 0, ang: 4.747295565424576, dv: 1.75, steps: 4880 }]) {
      S().advance(l.wait * 120);
      const step = a.world.step;
      S().commitAction({ kind: 'course', ship: 100, inputs: [{ kind: 'target', ship: 100, step, target: l.target, lock: true }, { kind: 'burn', ship: 100, step, dx: Math.cos(l.ang), dy: Math.sin(l.ang), dv: l.dv, accel: 40 }] });
      S().advance(l.steps + (l.target === 3 ? 1 : 240));
    }
  });
  await page.waitForFunction(() => window.app.game.loops.some((l) => l.usedAt < 0));
  await measure('studying a loop', 9000);
  // It must be done before it is due, or the rest is worked off in one frame.
  await page.waitForFunction(() => { const a = window.app, l = a.game.loops[0]; if (l.res && !window.studied) window.studied = a.world.step; return l.usedAt >= 0; }, null, { timeout: 60000 });
  await measure('the study comes in', 1000);
  console.log('   study done:', await page.evaluate(() => JSON.stringify(window.app.game.loops.map((l) => ({ used: l.usedAt >= 0, now: window.app.world.step, askedAt: l.at, usedAt: l.usedAt })))));
  await page.waitForFunction(() => { const a = window.app; for (let n = 0; n < 600 && !a.game.ships.some((s) => s.fly && !a.world.body(s.id)?.attach); n++) a.session.advance(1); return a.game.ships.some((s) => s.fly); }, null, { timeout: 120000 });
  await measure('robots flying', 3000);
}

// 1. Aiming from the start pad, finger moving every frame: a new long preview each frame.
const [x, y] = await page.evaluate(() => window.app.bodyScreen(window.app.game.pilot));
await page.evaluate(() => { window.app.selected = window.app.game.pilot; }); // (with "tap first" a drag aims only the selected robot)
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
