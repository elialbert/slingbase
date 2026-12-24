// Drives the draft editor in headless Chrome with real pointer events, at a phone's size upright and
// on its side, and checks what the session logged and flew. Needs the dev server.
//   node scripts/edit-check.mjs [http://localhost:5173/]       env CHROME, SHOTS=dir (screenshots)
// Waits are for conditions with a deadline, never for a time.
import { chromium } from 'playwright-core';
import assert from 'node:assert/strict';
import path from 'node:path';

const base = process.argv[2] ?? 'http://localhost:5173/';
const browser = await chromium.launch({ executablePath: process.env.CHROME ?? '/usr/bin/google-chrome', args: ['--use-gl=angle', '--enable-unsafe-swiftshader'] });
const errors = [];
let failed = 0;

async function open(w, h, preset) {
  const page = await browser.newPage({ viewport: { width: w, height: h }, deviceScaleFactor: 2, hasTouch: true });
  page.setDefaultTimeout(15000);
  page.on('pageerror', (e) => errors.push(e.message));
  const u = new URL(base);
  u.searchParams.set('x', preset);
  await page.goto(u.href);
  await page.waitForFunction(() => window.app?.world.step > 20);
  const cdp = await page.context().newCDPSession(page);
  const P = {
    page, w, h,
    state: () => page.evaluate(() => {
      const a = window.app, d = a.draft;
      return {
        step: a.world.step, fuel: a.world.body(a.game.pilot)?.fuel, log: a.session.log.length, failed: a.failed, paused: a.paused, ready: a.draftReady, cx: a.cx, cy: a.cy, zoom: a.zoom,
        draft: d && { burn: { ...d.burn }, node: d.node && { ...d.node }, sel: d.sel, target: d.target, version: d.version },
      };
    }),
    ready: () => page.waitForFunction(() => window.app.draftReady),
    until: (f, arg) => page.waitForFunction(f, arg),
    click: (label) => page.getByRole('button', { name: label }).click(),
    async drag(x, y, dx, dy, steps = 8) {
      await page.mouse.move(x, y); await page.mouse.down();
      await page.mouse.move(x + dx, y + dy, { steps });
      await page.mouse.up();
    },
    touch: (type, pts) => cdp.send('Input.dispatchTouchEvent', { type, touchPoints: pts.map(([x, y], id) => ({ x, y, id })) }),
    /** An open spot, clear of the buttons and the system. */
    free: w < h ? [w / 2, h * 0.76] : [w * 0.8, h * 0.4],
    async shot(name) { if (process.env.SHOTS) await page.screenshot({ path: path.join(process.env.SHOTS, `${name}-${w}x${h}.png`) }); },
  };
  return P;
}
const len = (b) => Math.hypot(b.x, b.y);
const near = (a, b, e = 1e-6) => assert.ok(Math.abs(a - b) <= e, `${a} is not ${b}`);
async function check(name, f) {
  try { await f(); console.log('ok  ', name); } catch (e) { failed++; console.log('FAIL', name, '\n     ', String(e.stack ?? e).split('\n').slice(0, 6).join('\n      ')); }
}

for (const [w, h] of [[390, 844], [844, 390]]) {
  const at = `${w}×${h}`;
  await check(`${at}: opens on a drag from the robot, holds the clock, keeps the burn when let go`, async () => {
    const p = await open(w, h, 'risk');
    const [x, y] = await p.page.evaluate(() => window.app.bodyScreen(100));
    await p.drag(x, y, 60, 25);
    const a = await p.state();
    assert.ok(a.draft && len(a.draft.burn) > 0);
    await p.page.evaluate(() => new Promise((r) => { let n = 0; const f = () => (++n > 30 ? r() : requestAnimationFrame(f)); f(); }));
    const b = await p.state();
    assert.equal(b.step, a.step); assert.equal(b.fuel, a.fuel); assert.equal(b.log, 0);
    assert.deepEqual(b.draft.burn, a.draft.burn);
    await p.page.close();
  });

  await check(`${at}: full thrust in eight directions by short drags near every edge; putting a finger down changes nothing`, async () => {
    const p = await open(w, h, 'risk');
    await p.click('Plan a burn');
    const max = await p.page.evaluate(() => window.app.t.maxDv);
    // Starts in the middle band, where no button is; every drag is at most 90 px.
    const spots = [[30, h * 0.5], [w - 30, h * 0.5], [w / 2, 30], [w * 0.5, h - 40]];
    for (let k = 0; k < 8; k++) {
      const a = (k * Math.PI) / 4, [sx, sy] = spots[k % 4];
      await p.page.evaluate(() => window.app.setDraftBurn({ x: 0, y: 0 }));
      for (let g = 0; g < 7; g++) {
        const was = (await p.state()).draft.burn;
        await p.page.mouse.move(sx, sy); await p.page.mouse.down();
        assert.deepEqual((await p.state()).draft.burn, was);
        const inx = Math.max(5, Math.min(w - 5, sx + Math.cos(a) * 90)), iny = Math.max(5, Math.min(h - 5, sy + Math.sin(a) * 90));
        // Where the edge cuts the drag short, start on the far side of it.
        const ox = sx + Math.cos(a) * 90 - inx, oy = sy + Math.sin(a) * 90 - iny;
        if (ox || oy) { await p.page.mouse.up(); await p.page.mouse.move(sx - ox, sy - oy); await p.page.mouse.down(); }
        await p.page.mouse.move((ox ? sx - ox : sx) + Math.cos(a) * 90, (oy ? sy - oy : sy) + Math.sin(a) * 90, { steps: 6 });
        await p.page.mouse.up();
      }
      const b = (await p.state()).draft.burn;
      near(len(b), max, 1e-6);
      // Pulled back: the burn points the other way on screen (y runs down).
      assert.ok(Math.cos(Math.atan2(b.y, b.x) - Math.atan2(Math.sin(a), -Math.cos(a))) > 0.99, `direction ${k}`);
    }
    await p.page.close();
  });

  await check(`${at}: two fingers move the view and never the burn; a second finger takes back an unfinished drag`, async () => {
    const p = await open(w, h, 'risk');
    await p.click('Plan a burn');
    const [x, y] = p.free;
    await p.drag(x, y, -50, 20);
    const a = await p.state();
    await p.touch('touchStart', [[x, y]]);
    await p.touch('touchMove', [[x + 10, y + 8]]); // the move that makes it a drag doesn't count
    await p.touch('touchMove', [[x + 40, y + 30]]);
    assert.notDeepEqual((await p.state()).draft.burn, a.draft.burn);
    await p.touch('touchStart', [[x + 40, y + 30], [x - 60, y - 60]]);
    await p.touch('touchMove', [[x + 70, y + 50], [x - 90, y - 90]]);
    await p.until((z) => window.app.zoom !== z, a.zoom);
    const b = await p.state();
    assert.deepEqual(b.draft.burn, a.draft.burn);
    await p.touch('touchEnd', []);
    const c = await p.state();
    assert.deepEqual(c.draft.burn, a.draft.burn); assert.equal(c.log, 0);
    await p.page.close();
  });

  await check(`${at}: the page hidden mid-drag keeps the last whole plan and launches nothing`, async () => {
    const p = await open(w, h, 'risk');
    await p.click('Plan a burn');
    const [x, y] = p.free;
    await p.drag(x, y, -50, 20);
    const a = await p.state();
    await p.page.mouse.move(x, y); await p.page.mouse.down(); await p.page.mouse.move(x + 60, y - 30, { steps: 4 });
    await p.page.evaluate(() => { Object.defineProperty(document, 'hidden', { value: true, configurable: true }); document.dispatchEvent(new Event('visibilitychange')); });
    await p.page.mouse.move(x + 90, y - 50, { steps: 3 }); await p.page.mouse.up();
    await p.page.evaluate(() => { delete document.hidden; document.dispatchEvent(new Event('visibilitychange')); });
    const b = await p.state();
    assert.deepEqual(b.draft.burn, a.draft.burn); assert.equal(b.log, 0); assert.equal(b.step, a.step);
    await p.page.close();
  });

  await check(`${at}: a launch pressed in the same breath as a change does nothing; pressed twice, launches once`, async () => {
    const p = await open(w, h, 'risk');
    await p.click('Plan a burn');
    const [x, y] = p.free;
    await p.drag(x, y, -50, 20);
    await p.ready();
    const same = await p.page.evaluate(() => { window.app.setDraftBurn({ x: 4, y: 7 }); document.querySelector('#controls .launch').click(); return window.app.session.log.length; });
    assert.equal(same, 0);
    await p.ready();
    await p.page.evaluate(() => { const b = document.querySelector('#controls .launch'); b.click(); b.click(); });
    const s = await p.state();
    assert.equal(s.log, 1); assert.equal(s.draft, null);
    await p.page.close();
  });

  await check(`${at}: a tap chooses the body, a tap on nothing changes nothing, Escape leaves no trace`, async () => {
    const p = await open(w, h, 'risk');
    await p.click('Plan a burn');
    const [x, y] = await p.page.evaluate(() => window.app.bodyScreen(1001));
    await p.page.mouse.click(x, y);
    assert.equal((await p.state()).draft.target, 1001);
    const v = (await p.state()).draft.version;
    await p.page.mouse.click(...p.free);
    assert.equal((await p.state()).draft.version, v);
    await p.page.keyboard.press('Escape');
    const s = await p.state();
    assert.equal(s.draft, null); assert.equal(s.log, 0); assert.equal(s.paused, false);
    await p.page.close();
  });

  await check(`${at}: a later burn: placed on the path, slid, changed, removed, placed again and flown at its step`, async () => {
    const p = await open(w, h, 'node');
    await p.click('Plan a burn');
    await p.page.evaluate(() => window.app.setDraftBurn({ x: 3, y: 3 }));
    await p.ready();
    const spot = (k) => p.page.evaluate((k) => { const a = window.app, q = a.pathScreen(a.draft.node ? a.draftBase ?? a.aimPred : a.aimPred, 100), i = Math.floor((q.length / 2) * k); return [q[2 * i], q[2 * i + 1]]; }, k);
    await p.page.mouse.click(...(await spot(0.1)));
    let s = await p.state();
    assert.ok(s.draft.node); assert.equal(s.draft.sel, 'node'); assert.equal(len(s.draft.node), 0);
    await p.ready();
    // A drag anywhere now shapes the later burn, not the first.
    const [x, y] = p.free;
    await p.drag(x, y, 40, 15);
    s = await p.state();
    assert.ok(len(s.draft.node) > 0); near(s.draft.burn.x, 3);
    await p.ready();
    await p.until(() => !!window.app.draftBase && !!window.app.nodeScreen());
    await p.shot('later-burn');
    // Its handle slides it along the path, and leaves its burn alone.
    const h0 = await p.page.evaluate(() => window.app.nodeScreen()), to = await spot(0.16), was = s.draft.node;
    await p.page.mouse.move(...h0); await p.page.mouse.down();
    for (let k = 1; k <= 10; k++) await p.page.mouse.move(...(await spot(0.1 + 0.006 * k)));
    await p.page.mouse.move(...to); await p.page.mouse.up();
    s = await p.state();
    assert.ok(s.draft.node.at > was.at, `slid from ${was.at} to ${s.draft.node.at}`);
    near(s.draft.node.x, was.x); near(s.draft.node.y, was.y);
    await p.click('Remove the later burn');
    assert.equal((await p.state()).draft.node, null);
    await p.ready();
    await p.page.mouse.click(...(await spot(0.08)));
    await p.drag(x, y, 40, 15);
    await p.ready();
    s = await p.state();
    const due = s.step + s.draft.node.at;
    await p.click('Launch');
    await p.page.evaluate(() => { window.fired = []; const f = window.app.listeners.onEvents; window.app.listeners.onEvents = (e) => { for (const q of e) if (q.type === 'burnStart') window.fired.push(q.step); f?.(e); }; });
    await p.click('Fast coast to the next event');
    await p.until((d) => window.app.world.step > d + 5, due);
    assert.deepEqual(await p.page.evaluate(() => window.fired), [due]);
    await p.page.close();
  });

  await check(`${at}: a crash offers a retry, and the retry is back home with a full tank`, async () => {
    const p = await open(w, h, 'risk');
    await p.page.evaluate(() => { const a = window.app; a.startDraft(100); const b = a.world.body(100), v = Math.hypot(b.vx, b.vy); a.setDraftBurn({ x: (-b.vx / v) * 28, y: (-b.vy / v) * 28 }); });
    await p.ready();
    await p.click('Launch');
    await p.click('Fast coast to the next event');
    await p.until(() => { const a = window.app; if (!a.fast && !a.failed) a.fast = true; return a.failed === 'crash'; });
    await p.shot('crashed');
    await p.click('Try this trip again');
    const s = await p.state();
    assert.equal(s.failed, null); assert.equal(s.fuel, 40); assert.equal(s.log, 0);
    assert.equal(await p.page.evaluate(() => window.app.world.body(100).attach?.host), 3);
    await p.page.close();
  });

  await check(`${at}: by keyboard alone; buttons are named, big enough and on the screen`, async () => {
    const p = await open(w, h, 'node');
    await p.page.keyboard.press('e');
    for (let k = 0; k < 12; k++) await p.page.keyboard.press('ArrowUp');
    await p.page.keyboard.press('t'); await p.page.keyboard.press('n'); await p.page.keyboard.press('ArrowUp');
    await p.ready();
    const s = await p.state();
    near(len(s.draft.burn), 3); assert.ok(s.draft.target > 0 && s.draft.node);
    for (const b of await p.page.locator('#controls button:visible').all()) {
      const r = await b.boundingBox();
      assert.ok(r.width >= 44 && r.height >= 44 && r.x >= 0 && r.y >= 0 && r.x + r.width <= w && r.y + r.height <= h);
      assert.ok(await b.getAttribute('aria-label'));
    }
    await p.page.keyboard.press('Enter');
    assert.equal((await p.state()).log, 1);
    await p.page.close();
  });

  await check(`${at}: a press right after a quick drag counts, and so does one with another finger on the screen`, async () => {
    const p = await open(w, h, 'risk');
    const at = async (label) => { const r = await p.page.getByRole('button', { name: label }).boundingBox(); return [r.x + r.width / 2, r.y + r.height / 2]; };
    const [x, y] = p.free;
    const flick = async () => {
      await p.touch('touchStart', [[x, y]]);
      for (let k = 1; k <= 4; k++) await p.touch('touchMove', [[x - 12 * k, y - 14 * k]]);
      await p.touch('touchEnd', []);
    };
    for (let k = 0; k < 4; k++) {
      await p.click('Plan a burn');
      await flick();
      const c = await at('Discard the plan');
      await p.touch('touchStart', [c]); await p.touch('touchEnd', []);
      await p.until(() => !window.app.draft);
    }
    assert.equal((await p.state()).log, 0);
    await p.click('Plan a burn');
    const c = await at('Discard the plan');
    await p.touch('touchStart', [[x, y]]); await p.touch('touchStart', [[x, y], c]); await p.touch('touchEnd', []);
    await p.until(() => !window.app.draft);
    await p.click('Plan a burn');
    await flick();
    await p.ready();
    const l = await at('Launch');
    await p.touch('touchStart', [l]); await p.touch('touchEnd', []);
    await p.until(() => !window.app.draft);
    // One press, one launch: no click arrives late to open the editor that took the button's place.
    const from = (await p.state()).step;
    await p.until((n) => window.app.world.step > n + 60, from);
    const s = await p.state();
    assert.equal(s.log, 1); assert.equal(s.draft, null);
    await p.page.close();
  });

  await check(`${at}: while the launch is off the screen says why, and the open panel leaves the buttons in reach`, async () => {
    const p = await open(w, h, 'risk');
    const says = () => p.page.evaluate(() => { const e = document.getElementById('status'); return e.classList.contains('seen') ? e.textContent : ''; });
    await p.click('Plan a burn');
    await p.until(() => document.getElementById('status').classList.contains('seen'));
    assert.match(await says(), /set a burn/);
    await p.shot('why');
    await p.page.keyboard.press('g');
    for (const label of ['Discard the plan', 'Launch']) assert.ok(await p.page.getByRole('button', { name: label }).evaluate((b) => { const r = b.getBoundingClientRect(); return b.contains(document.elementFromPoint(r.x + r.width / 2, r.y + r.height / 2)); }), label);
    await p.page.keyboard.press('g');
    await p.page.evaluate(() => { const a = window.app; a.setDraftBurn({ x: 6, y: 4 }); });
    await p.ready();
    await p.until(() => !document.getElementById('status').classList.contains('seen'));
    await p.shot('driver');
    await p.click('Discard the plan');
    await p.page.close();
  });

  await check(`${at}: looking at a fleet robot, or giving up a plan for it, leaves it at its work; a launch takes it over`, async () => {
    const p = await open(w, h, 'lanes');
    await p.page.evaluate(() => window.app.action({ kind: 'build', market: 3 }));
    await p.until(() => window.app.game.ships.length === 2 && window.app.world.body(window.app.game.ships[1].id));
    const id = await p.page.evaluate(() => { const a = window.app, s = a.game.ships[1]; window.lab.robots.tapped(s.id); return s.id; });
    const look = () => p.page.evaluate(() => { const a = window.app; return { log: a.session.log.length, pilot: a.game.pilot, selected: a.selected, planned: a.draft?.ship ?? -1 }; });
    const was = await look();
    assert.equal(was.selected, id); assert.equal(was.pilot, 100);
    await p.click('Plan a burn');
    assert.equal((await look()).planned, id);
    await p.click('Discard the plan');
    await p.until((n) => window.app.world.step > n + 30, (await p.state()).step);
    assert.deepEqual(await look(), was);
    await p.click('Plan a burn');
    await p.page.evaluate(() => window.app.setDraftBurn({ x: 6, y: 4 }));
    await p.ready();
    await p.click('Launch');
    await p.until((n) => window.app.game.pilot === n, id);
    await p.page.close();
  });
}
await browser.close();
for (const e of errors) { failed++; console.log('PAGE ERROR', e); }
console.log(failed ? `${failed} failed` : 'all passed');
process.exit(failed ? 1 : 0);
