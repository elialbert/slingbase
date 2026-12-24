// Plays the two toys in headless Chrome at a phone's size with real pointer input, checks what should have
// happened, and saves pictures. Needs the dev server.
//   node scripts/toys-check.mjs [base=http://localhost:5173/] [cycler|breathe]      env SHOT_DIR=dir (pictures)
import { chromium } from 'playwright-core';

const base = process.argv[2] ?? 'http://localhost:5173/', only = process.argv[3], dir = process.env.SHOT_DIR;
const browser = await chromium.launch({ executablePath: process.env.CHROME ?? '/usr/bin/google-chrome', args: ['--use-gl=angle', '--enable-unsafe-swiftshader'] });
let failed = 0;
const ok = (what, yes, more = '') => { console.log(`${yes ? 'ok  ' : 'FAIL'} ${what} ${more}`); if (!yes) failed++; };

async function open(x) {
  const page = await browser.newPage({ viewport: { width: 390, height: 844 }, deviceScaleFactor: 2 });
  page.on('pageerror', (e) => ok(`no page error (${x})`, false, e.stack ?? e.message));
  page.on('console', (m) => { if (m.type() === 'error') ok(`no console error (${x})`, false, m.text()); });
  await page.goto(`${base}?x=${x}`);
  await page.waitForFunction(() => window.toy);
  await page.waitForTimeout(600);
  return page;
}
const shot = async (page, name) => { if (dir) { await page.screenshot({ path: `${dir}/${name}.png` }); console.log('     picture', name); } };
const at = (page, id) => page.evaluate((id) => window.toy.screenOf(id), id);
/** Runs the toy on by `sec` game seconds at once. */
const skip = (page, sec) => page.evaluate((sec) => { for (let i = 0; i < sec * 120; i++) window.toy.step(); }, sec);

async function cycler() {
  const page = await open('cycler'), M = page.mouse;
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
    const [hx2, hy2] = await at(page, id), n = await page.evaluate(() => window.toy.session.state.probes.length);
    await M.move(hx2, hy2); await M.down(); await page.waitForTimeout(700);
    await shot(page, 'cycler-6-letting-go');
    await page.waitForTimeout(700); await M.up();
    ok('holding a probe still lets it go', (await page.evaluate(() => window.toy.session.state.probes.length)) === n - 1);
  }
  // Real touches on every probe of a bunch, while another is picked: early, late, off the mark, slipping.
  {
    const p2 = await browser.newPage({ viewport: { width: 390, height: 844 }, deviceScaleFactor: 2, hasTouch: true, isMobile: true });
    await p2.goto(`${base}?x=cycler`); await p2.waitForFunction(() => window.toy); await p2.waitForTimeout(400);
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
  await page.keyboard.press('g'); await page.waitForTimeout(300);
  ok('G opens the panel', await page.locator('#gui').isVisible());
  await page.close();
}

async function breathe() {
  const page = await open('breathe'), M = page.mouse;
  await shot(page, 'breathe-1-start');
  const orbit = () => page.evaluate(() => { const o = window.toy.ring.o; return { ra: o.ra, rp: o.rp, fuel: window.toy.session.world.body(100)?.fuel }; });
  const way = () => page.evaluate(() => { const b = window.toy.session.world.body(100), v = Math.hypot(b.vx, b.vy); return [b.vx / v, -b.vy / v]; });
  const push = async (along, ms, name) => {
    await M.move(195, 640); await M.down();
    const t0 = Date.now();
    while (Date.now() - t0 < ms) { const [x, y] = await way(); await M.move(195 + 60 * along * x, 640 + 60 * along * y); await page.waitForTimeout(30); }
    if (name) await shot(page, name);
    await M.up();
  };
  const a = await orbit();
  await push(1, 700, 'breathe-2-swelling');
  const b = await orbit();
  ok('pushing ahead swells the far side', b.ra > a.ra + 15, `${a.ra.toFixed(0)} → ${b.ra.toFixed(0)}`);
  ok('and costs plasma', b.fuel < a.fuel);
  const n = await page.evaluate(() => window.toy.session.log.length);
  await page.waitForTimeout(400);
  ok('lifting the thumb is the end of it', (await page.evaluate(() => window.toy.session.log.length)) === n && !(await page.evaluate(() => window.toy.thrust)));
  await skip(page, 9);
  await push(-1, 1100, 'breathe-3-cinching');
  const c = await orbit();
  ok('pushing back cinches it in', c.rp < b.rp - 10, `${b.rp.toFixed(0)} → ${c.rp.toFixed(0)}`);
  await page.waitForTimeout(1500);
  await shot(page, 'breathe-4-gliding');
  // By the star, with a haul on, and past Dune: set up by hand.
  const put = (r, code) => page.evaluate(([r, code]) => { const T = window.toy, w = T.session.world, b = w.body(100); new Function('T', 'w', 'b', 'r', code)(T, w, b, r); w.computeAccelerations(); T.trail.clear(); }, [r, code]);
  await put(75, 'const v = Math.sqrt(270000 / r) * 1.14; b.x = r; b.y = 0; b.vx = 0; b.vy = v; b.fuel = 6; T.session.state.tail = [1,2,2,4,8,2,1,4,4,2,2,1,8,8,2,2]');
  await page.waitForTimeout(1300);
  await shot(page, 'breathe-5-sunlight');
  ok('sunlight fills the ring', (await orbit()).fuel > 9, String((await orbit()).fuel));
  await put(0, 'const d = w.body(4), k = Math.hypot(d.x, d.y), x = d.x / k, y = d.y / k; b.x = d.x + x * 52 - y * 26; b.y = d.y + y * 52 + x * 26; b.vx = d.vx - x * 16; b.vy = d.vy - y * 16');
  await page.waitForTimeout(1100);
  ok('a planet near bends the road', await page.evaluate(() => window.toy.bendK > 0 && !!window.toy.bend));
  await shot(page, 'breathe-6-dune');
  await page.waitForTimeout(1800);
  await shot(page, 'breathe-7-slung');
  await put(0, 'const s = T.session.state, m = s.motes[42], q = s.streams[m.stream], a = m.m0 + q.w * T.session.step / 120, v = Math.sqrt(270000 / q.a) + 5; b.x = q.a * Math.cos(a - 0.1); b.y = q.a * Math.sin(a - 0.1); b.vx = -v * Math.sin(a - 0.1); b.vy = v * Math.cos(a - 0.1)');
  await page.waitForTimeout(2500);
  await shot(page, 'breathe-8-stream');
  ok('a stream fills the tail', (await page.evaluate(() => window.toy.session.state.tail.length)) > 3);
  await page.keyboard.press('o');
  const [sx, sy] = await at(page, 100), l0 = await page.evaluate(() => window.toy.session.log.length);
  await M.move(sx - 80, sy + 60); await M.down(); await page.waitForTimeout(500);
  const T = await page.evaluate(() => window.toy.thrust);
  ok('osmos: pushes away from the finger', !!T && T.x > 0 && T.y > 0, JSON.stringify(T));
  await shot(page, 'breathe-9-osmos');
  await M.up();
  ok('osmos thrust is logged too', (await page.evaluate(() => window.toy.session.log.length)) > l0);
  await page.close();
}

if (only !== 'breathe') await cycler();
if (only !== 'cycler') await breathe();
await browser.close();
console.log(failed ? `${failed} FAILED` : 'all ok');
process.exit(failed ? 1 : 0);
