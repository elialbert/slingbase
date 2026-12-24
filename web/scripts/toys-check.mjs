// Plays the game (cycler) in headless Chrome at a phone's size with real pointer input, checks what should have
// happened, and saves pictures. Needs the dev server.
//   node scripts/toys-check.mjs [base=http://localhost:5173/]      env SHOT_DIR=dir (pictures)
import { chromium } from 'playwright-core';

const base = process.argv[2] ?? 'http://localhost:5173/', dir = process.env.SHOT_DIR;
const browser = await chromium.launch({ executablePath: process.env.CHROME ?? '/usr/bin/google-chrome', args: ['--use-gl=angle', '--enable-unsafe-swiftshader'] });
let failed = 0;
const ok = (what, yes, more = '') => { console.log(`${yes ? 'ok  ' : 'FAIL'} ${what} ${more}`); if (!yes) failed++; };

async function open() {
  const x = 'cycler';
  const page = await browser.newPage({ viewport: { width: 390, height: 844 }, deviceScaleFactor: 2 });
  page.on('pageerror', (e) => ok(`no page error (${x})`, false, e.stack ?? e.message));
  page.on('console', (m) => { if (m.type() === 'error') ok(`no console error (${x})`, false, m.text()); });
  await page.goto(base);
  await page.waitForFunction(() => window.toy);
  await page.waitForTimeout(600);
  return page;
}
const shot = async (page, name) => { if (dir) { await page.screenshot({ path: `${dir}/${name}.png` }); console.log('     picture', name); } };
const at = (page, id) => page.evaluate((id) => window.toy.screenOf(id), id);
/** Runs the toy on by `sec` game seconds at once. */
const skip = (page, sec) => page.evaluate((sec) => { for (let i = 0; i < sec * 120; i++) window.toy.step(); }, sec);

async function cycler() {
  const page = await open(), M = page.mouse;
  await shot(page, 'cycler-1-start');
  const fling = async (dx, dy) => {
    const [x, y] = await at(page, 2);
    await M.move(x, y); await M.down(); await M.move(x + dx, y + dy, { steps: 12 });
    await page.waitForFunction(() => window.toy.aim?.shown, null, { timeout: 5000 });
  };
  await fling(70, 20);
  await page.waitForTimeout(250);
  await shot(page, 'cycler-2-aiming');
  const shown = await page.evaluate(() => { const a = window.toy.aim, t = a.shown.pred.tracks.get(a.shown.id), n = a.shown.pred.steps.length; return { step: a.shown.pred.steps[n - 1], x: t[2 * n - 2], y: t[2 * n - 1], crashed: a.shown.crashed, launch: a.shown.t.step }; });
  // The road can be redrawn between this look and the lift, so take what was let go of, not what was seen.
  await M.up();
  const flown = await page.evaluate(() => { const L = window.toy.look.p, t = L.pred.tracks.get(L.id), n = L.pred.steps.length; window.kept = { step: L.pred.steps[n - 1], x: t[2 * n - 2], y: t[2 * n - 1] }; return L.id; });
  ok('a pull from home launches a probe', flown === 100);
  await page.waitForTimeout(500);
  await shot(page, 'cycler-3-launched');
  if (!shown.crashed) {
    const end = await page.evaluate(() => { const T = window.toy; while (T.session.step < window.kept.step) T.step(); const b = T.session.world.body(100); return b && [b.x - window.kept.x, b.y - window.kept.y]; });
    ok('it flew the road shown, to the bit, to its end', !!end && end[0] === 0 && end[1] === 0, JSON.stringify(end));
  }
  // A pull taken back to where it began does nothing.
  await fling(-60, 40);
  const [hx, hy] = await page.evaluate(() => [window.toy.aim.x0, window.toy.aim.y0]);
  await M.move(hx + 4, hy + 2, { steps: 6 }); await M.up();
  ok('pulling back in calls it off', (await page.evaluate(() => window.toy.session.state.probes.length)) <= 1);
  await fling(-30, -70); await M.up(); await page.waitForTimeout(500);
  await fling(60, -60); await M.up();
  await skip(page, 25);
  await page.waitForTimeout(700);
  await shot(page, 'cycler-4-flying');
  const id = await page.evaluate(() => window.toy.session.state.probes.at(-1)?.id);
  if (id) {
    const [x, y] = await at(page, id), before = await page.evaluate(() => window.toy.session.log.length);
    await M.move(x, y); await M.down(); await M.move(x + 60, y + 30, { steps: 10 });
    await page.waitForFunction(() => window.toy.aim?.shown, null, { timeout: 5000 });
    await page.waitForTimeout(200);
    await shot(page, 'cycler-5-bending');
    await M.up();
    ok('a pull on a probe nudges it', (await page.evaluate(() => window.toy.session.log.length)) === before + 1);
    // Tapped straight after the pull, before it has taken effect: the road shown must already have it in.
    const off = await page.evaluate((id) => new Promise((res) => {
      const T = window.toy, s = T.session;
      s.commitInput({ kind: 'burn', ship: id, step: s.step + 12, dx: 1, dy: 0, dv: 2, accel: 60 });
      T.look = null; T.lookFor = id;
      const f = () => { if (!T.look) return requestAnimationFrame(f); const p = T.look.p.pred, n = Math.min(400, p.steps.length - 1), t = p.tracks.get(id); while (s.step < p.steps[n]) T.step(); const b = s.world.body(id); res(b ? Math.hypot(b.x - t[2 * n], b.y - t[2 * n + 1]) : 0); };
      f();
    }), id);
    ok('a road asked for right after a nudge has the nudge in it', off === 0, String(off));
    await page.waitForTimeout(600);
    // A thumb's tap, not a mouse's: off the mark, slow, and it slips.
    await page.evaluate(() => { window.toy.unpick(); window.toy.look = null; });
    const [tx, ty] = await at(page, id), logged = await page.evaluate(() => window.toy.session.log.length);
    await M.move(tx + 6, ty + 6); await M.down(); await page.waitForTimeout(150); await M.move(tx + 15, ty + 9); await page.waitForTimeout(200); await M.up();
    await page.waitForFunction(() => window.toy.look, null, { timeout: 2000 }).catch(() => {});
    ok('a slow, shaky tap picks a probe and only that', await page.evaluate(([id, n]) => window.toy.look?.p.id === id && window.toy.session.log.length === n, [id, logged]));
    // Picked once, a pull on empty space steers it, and what was shown is what is thrown.
    const count = () => page.evaluate(() => window.toy.session.log.length), sel = () => page.evaluate(() => window.toy.picked.id);
    const empty = await page.evaluate(() => { const T = window.toy, ids = [2, ...T.session.state.probes.map((p) => p.id)].filter((i) => T.session.world.body(i)); for (let y = 200; y < 650; y += 25) for (let x = 100; x < 300; x += 25) if (ids.every((i) => { const [a, b] = T.screenOf(i); return Math.hypot(a - x, b - y) > 95; })) return [x, y]; });
    await M.move(...empty); await M.down(); await M.move(empty[0] + 50, empty[1] - 30, { steps: 8 });
    await page.waitForFunction(() => window.toy.aim?.shown, null, { timeout: 5000 });
    await shot(page, 'cycler-5b-steering-from-anywhere');
    await M.up();
    ok('a pull on empty space steers the picked probe', (await count()) === logged + 1 && (await sel()) === id && await page.evaluate((id) => window.toy.session.log.at(-1).ship === id || JSON.stringify(window.toy.session.log.at(-1)).includes(String(id)), id));
    const box = await page.evaluate(() => { const r = window.shell.canvas.getBoundingClientRect(); return [r.width, r.height, innerWidth, innerHeight]; });
    ok('the picture is exactly the size of the screen', box[0] === box[2] && box[1] === box[3], JSON.stringify(box));
    // A pick lapses by itself a few seconds after a nudge, and then a drag on empty space is the camera's again.
    await page.waitForTimeout(4600);
    ok('a pick lapses a few seconds after a nudge', (await sel()) === -1);
    const cam = () => page.evaluate(() => [window.shell.view.cx, window.shell.view.cy]), c0 = await cam(), l0 = await count();
    await M.move(...empty); await M.down(); await M.move(empty[0] + 40, empty[1] + 30, { steps: 6 }); await M.up();
    const c1 = await cam();
    ok('with nothing picked, a drag on empty space moves the camera and nothing else', (c1[0] !== c0[0] || c1[1] !== c0[1]) && (await count()) === l0);
    await page.evaluate(() => { window.shell.setFocus(-1, 0, 0); });
    // A finger resting on a probe picks it and does no more, however long it rests.
    const [hx2, hy2] = await at(page, id), n = await page.evaluate(() => window.toy.session.state.probes.length);
    await M.move(hx2, hy2); await M.down(); await page.waitForTimeout(1600); await M.up();
    ok('holding a probe still only picks it', (await page.evaluate(() => window.toy.session.state.probes.length)) === n && (await sel()) === id);
    await page.waitForTimeout(350);
    await shot(page, 'cycler-6-picked');
    // The pill: ✕ lets go of it; the other button has to be held.
    const pill = await page.evaluate(() => { const v = window.shell.view; return [v.W / 2, v.H - 14 - 14 - 29]; }), PX = 116;
    await M.click(pill[0] - PX, pill[1]);
    ok('the pill\'s ✕ lets go of the probe', (await sel()) === -1 && (await page.evaluate(() => window.toy.session.state.probes.length)) === n);
    const [hx3, hy3] = await at(page, id);
    await M.click(hx3, hy3); await page.waitForTimeout(350);
    await M.click(pill[0] + PX, pill[1]); await page.waitForTimeout(150);
    ok('a tap on retire is not enough', (await page.evaluate(() => window.toy.session.state.probes.length)) === n && (await sel()) === id);
    await M.move(pill[0] + PX, pill[1]); await M.down(); await page.waitForTimeout(350);
    await shot(page, 'cycler-6b-retiring');
    await page.waitForTimeout(500); await M.up(); await page.waitForTimeout(100);
    ok('holding retire lets the probe go', (await page.evaluate(() => window.toy.session.state.probes.length)) === n - 1 && (await sel()) === -1);
    // A launch lets go of whatever was picked.
    const other = await page.evaluate(() => window.toy.session.state.probes.at(-1)?.id);
    if (other) {
      await page.evaluate(() => { window.toy.session.state.slots = 6; });
      await M.click(...(await at(page, other))); await page.waitForTimeout(200);
      const was = await sel();
      await fling(50, 50); await M.up(); await page.waitForTimeout(100);
      ok('launching from home lets go of the picked probe', was === other && (await sel()) === -1 && (await page.evaluate(() => !!window.toy.look && window.toy.look.p.id !== window.toy.picked.id)));
    }
  }
  // Real touches on every probe of a bunch, while another is picked: early, late, off the mark, slipping.
  {
    const p2 = await browser.newPage({ viewport: { width: 390, height: 844 }, deviceScaleFactor: 2, hasTouch: true, isMobile: true });
    await p2.goto(base); await p2.waitForFunction(() => window.toy); await p2.waitForTimeout(400);
    await p2.evaluate(() => { const T = window.toy; T.session.state.slots = 8; for (let k = 0; k < 8; k++) { const t = T.session.world.body(2), a = Math.atan2(t.vy, t.vx) + 1 + k * 0.7; T.session.commitAction({ kind: 'launch', dx: Math.cos(a), dy: Math.sin(a), dv: 4 + k }); for (let i = 0; i < 500; i++) T.step(); } });
    const c = await p2.context().newCDPSession(p2), send = (type, x, y) => c.send('Input.dispatchTouchEvent', { type, touchPoints: type === 'touchEnd' ? [] : [{ x, y }] });
    let hit = 0, n = 0, none = 0, burns = 0;
    for (let i = 0; i < 40; i++) {
      // Aimed at the nearest one's place 200 ms before the finger lands, off by up to 40% of the way to its neighbour.
      const t = await p2.evaluate((i) => { const T = window.toy, on = T.session.state.probes.filter((q) => T.session.world.body(q.id)).map((q) => ({ id: q.id, at: T.screenOf(q.id) })).filter((q) => q.at[0] > 20 && q.at[0] < 370 && q.at[1] > 20 && q.at[1] < 824); const q = on[i % on.length]; if (!q || q.id === T.picked.id) return null; const gap = Math.min(...[...on.filter((o) => o !== q).map((o) => o.at), T.screenOf(2)].map((a) => Math.hypot(a[0] - q.at[0], a[1] - q.at[1]))); return { ...q, gap, log: T.session.log.length }; }, i);
      if (!t || t.gap < 25) continue;
      const off = Math.min(28, 0.3 * t.gap), a = i * 2.4, x = t.at[0] + off * Math.cos(a), y = t.at[1] + off * Math.sin(a), ms = 60 + (i % 5) * 110;
      await p2.waitForTimeout(150); await send('touchStart', x, y); await p2.waitForTimeout(ms / 2); await send('touchMove', x + (i % 4) * 4, y + 3); await p2.waitForTimeout(ms / 2); await send('touchEnd'); await p2.waitForTimeout(420);
      const got = await p2.evaluate(() => ({ id: window.toy.picked.id, log: window.toy.session.log.length })); n++;
      if (got.id === t.id) hit++; else if (got.id < 0) none++;
      if (got.log !== t.log) burns++;
    }
    ok('touching a probe picks it', n > 10 && hit >= 0.95 * n && none === 0 && burns === 0, `${hit} of ${n}, ${none} picked nothing, ${burns} moved it`);
    await p2.close();
  }
  await page.mouse.dblclick(...(await at(page, 3)));
  ok('a double tap follows a planet', (await page.evaluate(() => window.shell.focus)) === 3);
  await page.waitForTimeout(900);
  await shot(page, 'cycler-7-dune-frame');
  // The aquarium: a full fleet, a few minutes in.
  await page.evaluate(() => { const T = window.toy; window.shell.setFocus(-1, 0, 0); T.session.state.slots = 8; for (let k = 0; k < 8; k++) { const t = T.session.world.body(2), a = Math.atan2(t.vy, t.vx) + 1 + k * 0.7; T.session.commitAction({ kind: 'launch', dx: Math.cos(a), dy: Math.sin(a), dv: 4 + k }); for (let i = 0; i < 700; i++) T.step(); } });
  await page.waitForTimeout(1500);
  await shot(page, 'cycler-8-aquarium');
  ok('ore came home', (await page.evaluate(() => window.toy.session.state.total)) > 0);
  // What unfolds: a comet passing, and the system with every stage begun.
  await page.evaluate(() => { const T = window.toy, s = T.session, c = T.cfg, n = Math.ceil((s.step / 120 - c.cometFirst) / c.cometEvery) + 1, t0 = c.cometFirst + n * c.cometEvery; while (s.step / 120 < t0 - 3) T.step(); });
  await page.waitForTimeout(1200);
  ok('a comet is passing', await page.evaluate(() => window.toy.session.state.comet.n >= 0));
  await shot(page, 'cycler-9-comet');
  await page.evaluate(() => { const T = window.toy; T.session.state.total = 5000; for (let i = 0; i < 4; i++) T.step(); });
  await page.waitForTimeout(700);
  ok('every stage has begun', (await page.evaluate(() => window.toy.session.state.stage)) === 5);
  await shot(page, 'cycler-10-stages');
  // Building (docs/cycler-evolution.md), with the pointer: choose a seed on Tide's pill, fling it, unfold it, turn it, fold it up.
  {
    const M = page.mouse, T = (f, a) => page.evaluate(f, a);
    const btn = (which) => T((which) => { const t = window.toy, v = t.shell.view, W = Math.min(292, v.W - 16), D = 116 - (292 - W) / 2, rest = t.pill.buttons.filter((b) => b !== 'x'), gap = rest.includes('deploy') ? 72 : 48; return [v.W / 2 + (which === 'x' ? -D : D - (rest.length - 1 - rest.indexOf(which)) * gap), v.H - Math.max(14, t.shell.safeBottom) - 14 - 29]; }, which);
    const hold = async (which, ms) => { const [x, y] = await btn(which); await M.move(x, y); await M.down(); await page.waitForTimeout(ms); await M.up(); await page.waitForTimeout(250); };
    const state = () => T(() => { const t = window.toy, s = t.session.state; return { picked: t.picked.id, load: t.loadNow, pill: t.pill.buttons.join(), seeds: s.probes.filter((p) => p.seed).map((p) => p.id), stations: s.stations.map((y) => ({ id: y.id, kind: y.kind, turn: y.turn })) }; });
    let q = await state();
    ok('a new seed brings Tide to hand with its chips up, and chooses nothing', q.picked === 2 && q.pill === 'x,dart,relaySeed,gateSeed' && q.load !== 'relay' && q.load !== 'gate', JSON.stringify(q));
    await M.click(...(await btn('gateSeed'))); await page.waitForTimeout(200);
    ok('a tap on a chip chooses what Tide flings', (await state()).load === 'gate');
    await shot(page, 'cycler-11-chip');
    const [hx, hy] = await at(page, 2);
    await M.move(hx, hy); await M.down(); await M.move(hx + 30, hy + 60, { steps: 6 }); await page.waitForTimeout(500);
    await shot(page, 'cycler-12-seed-aim');
    await M.up(); await page.waitForTimeout(1500);
    q = await state();
    ok('the seed is flung, is in hand as it leaves, and the next thing from Tide is a probe again', q.seeds.length === 1 && q.picked === q.seeds[0] && q.pill === 'x,deploy,retire' && q.load !== 'gate', JSON.stringify(q));
    await page.waitForTimeout(4500);
    ok('a seed in flight stays in hand', (await state()).picked === q.seeds[0]);
    await shot(page, 'cycler-13-seed');
    await M.click(...(await btn('deploy'))); await page.waitForTimeout(200);
    ok('a tap on unfold is not enough', (await state()).stations.length === 0);
    await hold('deploy', 650);
    q = await state();
    ok('holding unfold makes a gate of it, and the gate is in hand', q.stations.length === 1 && q.stations[0].kind === 'gate' && q.seeds.length === 0 && q.picked === q.stations[0].id && q.pill === 'x,reclaim', JSON.stringify(q));
    const log = await T(() => window.toy.session.log.length);
    await M.move(120, 300); await M.down(); await M.move(120, 380, { steps: 5 }); await page.waitForTimeout(300);
    await shot(page, 'cycler-14-gate-turn');
    await M.up(); await page.waitForTimeout(300);
    const turned = await state();
    ok('a pull anywhere turns the picked gate, and nothing else', turned.stations[0].turn !== 0 && (await T(() => window.toy.session.log.length)) === log + 1 && (await T(() => window.toy.session.log.at(-1).action?.kind)) === 'aimGate', JSON.stringify(turned.stations));
    await hold('reclaim', 800);
    q = await state();
    ok('holding fold-up takes the gate away; its seed comes home', q.stations.length === 0 && q.picked === -1 && (await T(() => window.toy.session.state.seedCooling.length)) === 1);
  }
  await page.keyboard.press('g'); await page.waitForTimeout(300);
  ok('G opens the panel', await page.locator('#gui').isVisible());
  await page.close();
}

await cycler();
await browser.close();
console.log(failed ? `${failed} FAILED` : 'all ok');
process.exit(failed ? 1 : 0);
