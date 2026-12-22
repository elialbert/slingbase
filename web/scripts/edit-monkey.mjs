// A monkey at the draft editor: random taps, drags, pinches, keys and button presses on the real page, checking
// after each that the player is never stuck. Needs the dev server.
//   node scripts/edit-monkey.mjs [http://localhost:5173/] [runs per preset=4] [actions=120] [seed=1]
// Never stuck means: while planning, Cancel can be pressed (it is on top, and pressing it leaves the editor) and
// Launch either comes on or says on screen what is missing; otherwise the clock runs, or Retry is there.
import { chromium } from 'playwright-core';

const [base = 'http://localhost:5173/', runs = '4', actions = '120', seed0 = '1'] = process.argv.slice(2);
const browser = await chromium.launch({ executablePath: process.env.CHROME ?? '/usr/bin/google-chrome', args: ['--use-gl=angle', '--enable-unsafe-swiftshader'] });
const rng = (s) => () => { s = (s + 0x6d2b79f5) | 0; let t = Math.imul(s ^ (s >>> 15), 1 | s); t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t; return ((t ^ (t >>> 14)) >>> 0) / 4294967296; };
const found = new Map();
const note = (k, d) => { const e = found.get(k) ?? { n: 0, d }; e.n++; found.set(k, e); };
const labels = ['Plan a burn', 'Launch', 'Discard the plan', 'Remove the later burn', 'Edit', 'Fast coast', 'Try this trip again', 'Leaves home'];

for (const preset of (process.env.PRESETS ?? 'draft,sortie,node,risk,lanes').split(',')) for (let run = 0; run < +runs; run++) {
  const seed = +seed0 * 1000 + run, R = rng(seed), wide = run % 2 === 1;
  const W = wide ? 844 : 390, H = wide ? 390 : 844;
  const page = await browser.newPage({ viewport: { width: W, height: H }, hasTouch: true, isMobile: true });
  const cdp = await page.context().newCDPSession(page);
  page.on('pageerror', (e) => note('page error: ' + e.message, { preset, seed }));
  const u = new URL(base); u.searchParams.set('x', preset);
  await page.goto(u.href);
  await page.waitForFunction(() => window.app?.world.step > 5);
  const trail = [];
  const touch = (type, pts) => cdp.send('Input.dispatchTouchEvent', { type, touchPoints: pts.map(([x, y], id) => ({ x, y, id })) });
  // A tap's click comes a few frames after the lift: a deadline, not a count of frames.
  const gone = () => page.waitForFunction(() => !window.app.draft, null, { timeout: 1000 }).then(() => true, () => false);
  const frames = (n) => page.evaluate((n) => new Promise((r) => { const f = () => (n-- > 0 ? requestAnimationFrame(f) : r()); f(); }), n);
  const tap = async (x, y) => { await touch('touchStart', [[x, y]]); await touch('touchEnd', []); };
  const button = async (label) => {
    const b = await page.evaluate((label) => {
      const q = [...document.querySelectorAll('#controls button')].find((b) => !b.hidden && b.getAttribute('aria-label').startsWith(label));
      if (!q) return null;
      const r = q.getBoundingClientRect(), x = r.x + r.width / 2, y = r.y + r.height / 2;
      return { x, y, top: q.contains(document.elementFromPoint(x, y)) };
    }, label);
    return b;
  };
  for (let n = 0; n < +actions; n++) {
    const k = R();
    const spot = async () => {
      const w = R();
      if (w < 0.5) return page.evaluate((r) => { const a = window.app, q = a.world.bodies[Math.floor(r * a.world.bodies.length)], [x, y] = a.bodyScreen(q.id); return [x, y]; }, R());
      if (w < 0.75) return page.evaluate((r) => { const a = window.app, p = a.draft ? a.aimPred : a.coastPred; if (!p) return [50, 50]; const q = a.pathScreen(p, a.draft?.ship ?? a.selected), i = Math.floor(r * q.length / 2); return q.length ? [q[2 * i], q[2 * i + 1]] : [50, 50]; }, R());
      return [R() * W, R() * H];
    };
    const inside = ([x, y]) => [Math.max(2, Math.min(W - 2, x || 0)), Math.max(2, Math.min(H - 2, y || 0))];
    if (k < 0.35) { const [x, y] = inside(await spot()); trail.push(`tap ${x | 0},${y | 0}`); await tap(x, y); }
    else if (k < 0.6) {
      const [x, y] = inside(await spot()), dx = (R() - 0.5) * 240, dy = (R() - 0.5) * 240;
      const end = R(); // mostly lifted; sometimes cancelled by the system, or a second finger lands
      trail.push(`drag ${x | 0},${y | 0} by ${dx | 0},${dy | 0} ${end < 0.12 ? 'cancelled' : end < 0.3 ? 'then pinch' : ''}`);
      await touch('touchStart', [[x, y]]);
      for (let i = 1; i <= 4; i++) await touch('touchMove', [inside([x + (dx * i) / 4, y + (dy * i) / 4])]);
      if (end < 0.12) await touch('touchCancel', []);
      else {
        if (end < 0.3) { const p = inside([x + dx, y + dy]); await touch('touchStart', [p, inside([W - p[0], H - p[1]])]); await touch('touchMove', [p, inside([W - p[0] + 20, H - p[1] - 20])]); }
        await touch('touchEnd', []);
      }
    } else if (k < 0.92) { const l = labels[Math.floor(R() * labels.length)], b = await button(l); if (b) { trail.push(`press ${l}`); await tap(b.x, b.y); } }
    else { const ms = Math.floor(R() * 40); trail.push(`wait ${ms} frames`); await frames(ms); }

    // ---- never stuck?
    await frames(2);
    const st = () => page.evaluate(() => { const a = window.app; const s = document.getElementById('status'), r = s.getBoundingClientRect(); return { draft: !!a.draft, d: a.draft && JSON.parse(JSON.stringify(a.draft)), ready: a.draftReady, flaw: a.draftFlaw, why: r.width > 20 ? s.textContent : '', failed: a.failed, step: a.world.step, paused: a.paused, rewinding: a.rewinding, selected: a.selected, pilot: a.game.pilot }; });
    let s = await st();
    const ctx = () => ({ preset, seed, n, wide, trail: trail.slice(-6), s });
    if (s.draft) {
      const c = await button('Discard the plan');
      if (!c || !c.top) note('planning, but Cancel is missing or covered', ctx());
      if (!s.ready) {
        for (let w = 0; w < 40 && s.draft && !s.ready && !s.flaw; w++) { await frames(3); s = await st(); if (s.why) break; }
        if (s.draft && !s.ready && !s.why) note(`Launch stays off without saying why (${s.flaw ?? 'nothing'})`, ctx());
      }
      if (c && R() < 0.12) { trail.push('press Cancel (check)'); await tap(c.x, c.y); const ok = await gone(); s = await st(); if (!ok) note('Cancel pressed, still planning', ctx()); }
      else if (s.ready && R() < 0.3) { const l = await button('Launch'); trail.push('press Launch (check)'); await tap(l.x, l.y); const ok = await gone(); s = await st(); if (!ok) note('Launch was on and pressed, still planning', ctx()); }
    } else if (s.failed) {
      const b = await button('Try this trip again');
      if (!b || !b.top) note('failed, but no Retry', ctx());
      else if (R() < 0.6) { trail.push('press Retry (check)'); await tap(b.x, b.y); const ok = await page.waitForFunction(() => !window.app.failed, null, { timeout: 1000 }).then(() => true, () => false); s = await st(); if (!ok) note('Retry pressed, still failed', ctx()); }
    } else {
      const from = s.step; await frames(4); s = await st();
      if (!s.draft && !s.failed && s.step <= from) note('not planning, and the clock stands still', ctx());
    }
  }
  await page.close();
}
await browser.close();
for (const [k, e] of found) console.log(`${String(e.n).padStart(4)} × ${k}\n       ${JSON.stringify(e.d)}`);
console.log(found.size ? 'STUCK' : 'never stuck');
process.exit(found.size ? 1 : 0);
