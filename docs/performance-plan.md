# Performance plan: web prototype first, carried over to native

Status: Phases 0–5 built on `web/prototype`, 2026-12-17 (uncommitted). What
was built, what was left out, and the numbers are in "Status and results"
just below. The plan itself is kept as written.

The arcade prototype stutters on phones. This plan says why, with measurements,
and sets out phased fixes. Each phase has an acceptance test. The same ideas
then carry over to the native app (SlingCore + SpriteKit), which will hit the
same walls once it has the prototype's system size, robots and long previews.

## Status and results

All numbers are from this machine: `npx tsx web/scripts/bench.ts 10` (node)
and `node web/scripts/fps.mjs` (headless Chrome, 390×844, DPR 3, CPU
throttled). **None are from a phone.** Real-device numbers need Safari Web
Inspector over USB (Phase 0's acceptance), which can't be done from here.

| Bench (desktop node) | Before | After |
|---|---|---|
| One engine step | 5.7 µs | 2.9 µs |
| Prediction, 36 s | 24.5 ms | 7.8 ms |
| Prediction, 100 s | 70 ms | 18.5 ms |
| Followed coast path, per 60 fps frame | (full recompute) | 17 µs |
| Game, 10 min with robots, mean per step | 95 µs | 48 µs |
| Worst single game step | 368 ms | 1.3 ms |
| Game steps over 4 ms | 75 | 0 |
| Worst frame (2 steps + ≤ 3 ms of robot plans) | — | 6.0 ms, none over 8 ms |
| Robot trips / dockings / crashes in 10 min | 2 / 2 / 0 (5 min) | 4 / 4 / 0 |

| Throttled Chrome | Before (4×) | After (4×) | After (6×) |
|---|---|---|---|
| Robot in flight, selected | 6–7 fps, p95 450 ms | 60 fps, max 17 ms | 60 fps, max 33 ms |
| Zoomed out | 6 fps, p95 467 ms | 60 fps, max 17 ms | 60 fps, max 17 ms |
| Aiming, finger moving | 53 fps, p95 50 ms | 60 fps, max 17 ms | 60 fps, max 17 ms |
| Flying, selected | 52 fps, p95 50 ms | 60 fps, max 17 ms | 60 fps, max 17 ms |

Aim previews stay on the main thread (see Phase 4 below): 6.8 ms a frame
with the finger moving at 4×, inside the 6 ms budget plus overhead. Drawing went
from about 25% of CPU to about 16% in the throttled profiles (trails from
6.4% to 1.6%).

**Phase 0, measure: built.**
- `?perf` overlay (`web/src/app/perfhud.ts`): frame, sim, previews, robot
  plans, draw, worst frame in 5 s.
- `web/scripts/bench.ts` and `web/scripts/fps.mjs` (`RATE=`, `PROFILE=dir`
  writes `.cpuprofile`s).
- The phone recording is still to do.

**Phase 1, stop recomputing paths: built as planned.**
- `Forecast` (`web/src/sim/forecast.ts`) is a prediction that grows and drops
  its past. `Follower` (`web/src/app/follow.ts`) keeps the coast and aim
  paths following the world.
- `railFutures` (`web/src/sim/rails.ts`) computes system futures from the
  formula.
- `predictBudgetMs` (default 6) replaces the 0.15 s refresh.
- Tests: `web/test/forecast.test.ts`, including bit-for-bit
  extended-vs-fresh.

**Phase 2, cheaper step: items 1–3 and 5 built; item 4 partly.**
1. Ephemeris (`web/src/sim/ephemeris.ts`): cos and sin per rail per step,
   shared by every world with the same rails. It's in blocks of 512 steps,
   at most 32 blocks (≈ 13 MB for the arcade). The forecast worker keeps its
   own table.
2. Contact pairs pruned by annulus, parent/child and same-host geometry.
   Pairs that can't touch yet sleep until they could (186 pairs down to 83).
3. Encounter, overlap and sweep culls use the exact rail-circle bound.
4. Only the rail table (resolved host indices) is struct-of-arrays. Bodies
   are still objects.
5. `Config.minPullMass` exists, default **0 (off)**. Turning it on is a
   design call.

All shortcuts can be switched off (`World.noShortcuts`), and
`web/test/shortcuts.test.ts` checks they change nothing. **The 2 µs target
isn't met (2.9 µs).** The rest is mostly ship gravity sums and object
access, which item 4 would address.

**Phase 3, robot planning: item 1 built; items 2–4 not needed so far.**
- Robots ask for each launch-window scan and course fix `Rules.planLatency`
  steps ahead, from a snapshot. The app works on them in slices
  (`Game.work`, `planBudgetMs` per frame, default 3).
  - The arcade uses **120** steps (1 game s). At 60, a scan at a busy moment
    sometimes wasn't done in time and finished in one 64 ms step.
  - The main game keeps **0**: plans are worked out on the spot, as before.
- A scan also works out the launch nudge, speculatively. Scans overlap and
  chain, so no window is lost to the latency.
- Results don't depend on when the work is done: `web/test/plans.test.ts`
  checks sliced against on-the-spot, and rewind-and-replay.
- Trips and dockings over 10 minutes are unchanged against latency 0. The
  same windows are taken, some launches a few steps later.
- The accept test asked for 6 robots; this bench reaches 3 in 10 minutes.

**Phase 4, threads: item 1 built; item 2 deferred.**
- A prediction worker (`web/src/app/forecastworker.ts`, `runner.ts`). A new
  aim or coast path is built on the main thread (cheap), sent out as
  `Forecast.toData()` with its buffers transferred, stepped to the horizon,
  and sent back. The follower then keeps it moving forward as before.
- One request per channel can be out at a time; a newer one replaces any
  waiting. The old path stays up meanwhile.
- **Only the coast path uses the worker.** The aim path stays on the main
  thread, redrawn from the first frame of every finger move and growing by a
  budgeted slice a frame. Through the worker it lagged the finger and jumped
  when each answer came back. That costs about 7 ms a frame while dragging,
  still 60 fps at 4× and 6×.
- `?noworker`, or a worker error, falls back to the main thread.
- Tests: round trip through `structuredClone` stays bit for bit, and the
  follower with a stand-in worker.
- **Item 2, the session in a worker, is deferred.** The real step now costs
  about 0.1 ms a frame on desktop, so it isn't needed. It would change
  input, rewind and interpolation code throughout `app.ts`.

**Phase 5, rendering: built, except static-layer caching and WebGL.**
- Path dots, small rocks and the starfield are batched into one fill per
  colour step.
- Trails off screen are skipped, and short ones use fewer fade chunks.
- Radial glows (planet halos, ship glows, ore glints, stuck-robot glow) are
  cached sprites stamped with `drawImage`.
- Colour strings are memoised, and the background gradient is cached.
- Adaptive pixel ratio: if the median frame over 90 frames is above 22 ms,
  the ratio drops by 0.25, down to 1. A steady 30 fps (iOS Low Power Mode)
  doesn't count as slow. `?dpr=` pins it.
- Not done:
  - Static-layer caching: the background is 1–1.6% of the profile.
  - WebGL: Canvas 2D isn't the bottleneck in throttled Chrome. That still
    needs checking on a phone's GPU.

## 1. What is slow (measured)

Measured on the arcade build of `web/prototype` as of 2026-12-17:
- **Node:** the engine and rules run headless.
- **Headless Chrome with 4× CPU throttling:** a stand-in for a mid-range phone.
  It is only a stand-in; real iPhone numbers come from Safari Web Inspector
  (Phase 0).

The world has 51 bodies: the star, 6 planets, 1 moon, 16 belt rocks, 8
trojans and 18 Drift rocks. Fifty of them are "massive" bodies on rails.

| What | Cost (desktop node) | At 4× (≈ phone) |
|---|---|---|
| One engine step, all 50 massive bodies | 4.5 µs | ~18 µs |
| Prediction, 36 s ahead (4 320 steps) | 21 ms | ~85 ms |
| Prediction, 100 s ahead (12 000 steps) | 56 ms | ~225 ms |
| Robot `flyLegs` (one simulated route flight) | 23 ms avg, 58 ms max | ~90–230 ms |
| Robot `planLaunch` (≤ ~20 flyLegs) | up to 178 ms | ~700 ms |
| Worst single game step with 3 robots | 338 ms | ~1.3 s freeze |

Frame rate in throttled Chrome at 390×844, DPR 3 (capped to 2 in code):

| State | fps | p95 frame |
|---|---|---|
| A robot in flight and selected (the default after a launch) | **6–7** | 450 ms |
| Same, zoomed out to the whole system | **6** | 467 ms |
| Aiming with the finger moving (after today's aim cache) | 53 | 50 ms |
| Flying, path selected, path short | 52 | 50 ms |

Where the frame time goes, from a CPU profile of the 7 fps state:

- **87% predictions** (`updatePredictions` → `predict` → `stepOnce`), split as:
  - the selected ship's coast path: 100 s ahead, recomputed from scratch every 0.15 s;
  - "system futures": 20 s of every massive body, every 0.5 s.
- Inside the engine step:
  - `placeRails` 31%;
  - `detectShipEvents` (close-encounter tracking against all 50 massive bodies) 24%;
  - `updateMassiveContacts` 15%.
- **~5% rendering.** Canvas 2D drawing is not the bottleneck in this profile.
  This needs confirming on a real GPU (see Phase 0).

There is also a feedback loop. The coast path refreshes when 0.15 s has
passed, and a slow frame is longer than 0.15 s. So once the phone falls
behind, the path is recomputed every frame and it never catches up.

Over a 5-minute game the robot autopilot uses about 3 s of desktop CPU, about
1% on average. That cost arrives as **spikes**: a launch-window scan or plan
runs 1–20 whole-route simulations inside one game step. On a phone that is a
visible freeze each time a robot considers launching. The cost grows with the
number of robots.

**Native or web?** Native helps less than you'd expect. The cost is
algorithmic: whole simulations repeated many times per frame. Swift would
make each step perhaps 1.5–3× cheaper, but repeating 12 000 steps every 0.15 s
on the main thread would still stutter. Everything below applies to both
codebases.

## 2. Principles

1. **Don't redo work the past already did.** The coast path from 0.15 s ago is
   still correct for everything except its last 0.15 s. The simulation is
   deterministic, so extend it rather than recompute it.
2. **Never block a frame on a prediction.** Previews and plans run in slices
   under a time budget, or on another thread. The frame shows the latest
   finished result.
3. **Keep determinism exact.**
   - Caches must return bit-identical values to what they replace.
   - Off-thread work that changes the simulation (robot decisions) lands at a
     fixed step, never "when it finishes".
4. **Count work, not milliseconds, in tests.** Engine steps per frame and
   steps per game second are deterministic, so CI can pin them. Milliseconds
   are measured on the device.

## 3. Phases

The phases are in payoff order. Each lands with tests (AGENTS.md:
determinism, tolerances stated) and an acceptance check.

### Phase 0: measure (½ day)

- **A debug perf overlay** (behind a flag, `?perf`) showing:
  - frame ms;
  - predict ms and steps this frame;
  - rules ms this step;
  - worst frame in the last 5 s.
  It is drawn in a corner and doesn't count as on-screen text in the arcade.
- **`web/scripts/bench.ts`**: the hand-flown loop from the arcade tests, then
  5 game minutes. It prints µs per engine step, prediction cost per horizon,
  and planner time per call (max and total). It becomes the before/after for
  every phase.
- **`web/scripts/fps.mjs`**: the throttled-Chrome frame-rate script used for
  this plan (states: robot selected, zoomed out, aiming, flying).
- **On the phone:** Safari Web Inspector over USB from the Mac mini, with the
  Timelines → JavaScript & Events and Rendering Frames tracks. Record the same
  four states once now and again after each phase.
  This is the only place GPU and fill cost show up.

**Accept:** numbers for all four states on the actual phone, written into
this doc.

### Phase 1: stop recomputing paths (1–2 days, biggest win)

1. **Coast paths extend instead of recomputing.**
   - Keep the prediction's working world (`Prediction.final`) alive.
   - Each frame, drop the samples that have passed and step the working world
     forward by the steps the real world just took, appending samples.
   - Cost per frame becomes the 1–5 steps that passed, not 12 000.
   - Recompute from scratch only when the inputs change: `session.revision`
     (commit, undo, rewind), a selection or target change, a stop at
     dock/crash, or a horizon change.
   - The result is exactly what a fresh predict would give, by determinism.
     **Test:** an extended path equals a fresh prediction made at the later
     step, sample for sample, bit for bit.
   - Rules-made inputs (an autopilot correction, a graze refund) bump the
     revision so the path reflects them, as today.
2. **System futures stop simulating.**
   - Rail bodies are a closed-form function of the step, so their future
     positions need no simulation: draw them from the rail formula.
   - Keep simulated futures only for free massive bodies, which the arcade
     has none of.
3. **No refresh feedback loop.** Even where a full recompute remains, run
   it at most once per N frames, never "whenever 0.15 s passed".
4. **Progressive aim preview.**
   - On a finger move, first compute the first ~3 s of path within a budget of
     about 4 ms, draw it, and extend it by budgeted slices on later frames
     until the horizon or the catch.
   - A new finger position restarts the computation; the old partial path stays
     drawn until the new one is longer.
   - Time is paused while aiming, so the world doesn't move under the slices.

**Accept:**
- **Throttled Chrome:** the robot-selected and zoomed-out states hold
  ≥ 50 fps with no frame over 50 ms.
- **CI:** a work-count test shows coast refresh doing ≤ 10 engine steps
  per frame in steady flight.

### Phase 2: a cheaper engine step (2–3 days, everything gets faster)

Every prediction, robot plan and real step goes through `World.stepOnce`, so
this multiplies everything else.

1. **Rail position cache (an ephemeris).**
   - Rails depend only on the step and their host's rail, so a table of every
     rail body's x, y, vx, vy per step can be shared by the real world and all
     reduced clones.
   - Use a ring buffer of the next ~H steps, filled lazily, with the same
     arithmetic as `placeRails`, so the values are bit-identical.
   - It removes `placeRails` (31%) from every prediction after the first.
   - Memory: 50 bodies × 4 doubles × 12 000 steps ≈ 19 MB. That's too much on a
     phone, so either cache only the sampled steps plus the hosts actually near
     the ship, or cap the cache at ~3 000 steps (≈ 5 MB) and recompute beyond
     that.
   - **Test:** a world with the cache steps bit-identically to one without.
2. **Massive-body contacts from geometry.**
   - Two rail bodies on fixed circles can touch only if their circles come
     within their summed radii. That is decided once at build time per pair, not
     every step. Today's pair cache already skips some pairs; extend it to all
     pairs whose annuli can't meet.
   - Rocks in the same belt can meet: keep those, or decide the arcade's rocks
     never collide with each other (a design call).
3. **Close-encounter culling.**
   - A ship only needs encounter tracking for bodies within
     `radius × closeEncounterFactor`.
   - Cull with the rail circle: a body on a circle of radius r around host h
     can be within D of the ship only if |dist(ship, h) − r| ≤ D. That is one
     subtraction per body instead of a hypot, and an exact test.
   - Use squared distances elsewhere.
4. **Data layout.**
   - Move the hot path (positions, velocities, masses, radii) to a
     struct-of-arrays layout in `Float64Array`s indexed by body slot, with host
     indices resolved once.
   - Today `this.body(id)` lookups run inside the step loop.
   - This is also the layout that ports directly to Swift (`ContiguousArray`)
     and to a Wasm or Metal future. Do it alongside items 1–3, not as a
     separate rewrite.
5. **Rocks as gravity sources (design call).**
   - The 42 rocks pull with masses of 0.5–20 against planets of 2 000–16 000.
   - Skipping their gravity (mass under a threshold) halves the
     gravity sum and contacts.
   - This changes physics slightly: rock catches are by capture ring anyway.
     Decide on feel and pin it with a test.

**Accept:** `bench.ts` shows ≤ 2 µs per engine step (from 4.5), with all
determinism and replay tests unchanged.

### Phase 3: robot planning without freezes (2–3 days)

The autopilot's search (`simulateRoute`, `planLaunch`, `planRendezvous`,
`correction`, `alignmentAfter`) is deterministic and runs inside
`rules.preStep`, so its whole cost lands on one step.

1. **Deferred decisions at a fixed latency.**
   - A plan is *requested* at step s, computed from a snapshot of the world at
     s, and *applied* at step s + L (e.g. L = 60 steps = 0.5 game s). The plan
     already assumes its launch happens at the step it simulated from; make it
     simulate from s + L instead.
   - The result is the same no matter when or where it was computed, so
     determinism holds.
   - Until s + L, the work can be sliced across frames, run in a worker (Phase
     4), or run all at once in tests and headless scripts.
   - If the result isn't ready at s + L, the simulation waits for it. On a
     phone that is a stall, not a different outcome, and with L = 0.5 s it
     should be rare.
2. **Cheaper trial flights.**
   - `flyLegs` simulates the whole world for ~1.6× the route time.
   - With Phase 2 it gets the rail cache.
   - It can also drop the other robots, and every rock except the destination,
     from its reduced world (already partly so), and stop at the first
     encounter whose score can't improve.
3. **Fewer trial flights.**
   - The window scan reruns the route every 30–180 steps around each launch
     window.
   - Start from the previous scan's best and use a golden-section search on
     the launch step instead of a fixed cadence.
   - For `planLaunch`, use the Jacobian from the previous window as a warm
     start.
4. **Budget per step.** At most one trial flight per robot per step. Queue the
   rest. This removes the stacking of 3 robots × several flights.

**Accept:** in `bench.ts`, no game step over 5 ms desktop (≈ 20 ms phone)
with 6 robots; routes flown and skipped stay within ±1 of today over 10
minutes (pinned in the existing autopilot tests).

### Phase 4: threads (3–5 days)

After Phases 1–3 the main thread should be well inside budget. Threads are
for headroom (more robots, longer horizons, bigger systems) and for keeping
input latency flat.

1. **A prediction worker.**
   - Aim and coast previews run in a Web Worker.
   - The main thread sends a compact world snapshot, plus inputs, horizon and
     sampling, as transferable `Float64Array`s. That's cheap once Phase 2's
     layout exists.
   - It receives sampled tracks and events.
   - Stale requests are dropped by key, as the native `PreviewRequest` does.
2. **The authoritative simulation in a worker.**
   - The session (engine + rules + robot planning) runs in a worker. Inputs go
     in, step-stamped.
   - Snapshots come out at the step rate; the main thread renders by
     interpolating the last two, exactly as AGENTS.md describes for native.
   - Option: a `SharedArrayBuffer` double-buffer instead of messages. iOS
     Safari supports it, but it needs cross-origin isolation (COOP/COEP
     headers, set in `vite.config.ts` and on any host).
3. Determinism doesn't change: one thread owns the step, and the rest are
   readers or deferred planners (Phase 3).

**Accept:** with 8 robots and a 100 s preview, main-thread frame time stays
under 8 ms on the phone (Safari timeline).

### Phase 5: rendering (as measured, 1–3 days)

Only after Phase 0 has shown real-device GPU cost. Likely candidates:

- **Path dots:**
  - batch all dots of one colour into one `Path2D` and one `fill()`, instead of
    a `beginPath`/`arc`/`fill` per dot (hundreds a frame);
  - or draw a dashed polyline.
- **Static layers:** the starfield, orbit circles and capture rings change only
  when the camera moves. Cache them on an offscreen canvas and redraw on camera
  change.
- **Gradients:** about 10 `createRadialGradient` calls per frame. Cache them by
  size and colour.
- **Resolution:** DPR is already capped at 2. Drop to 1.5 automatically when
  frame time exceeds budget, or when zoomed out.
- **WebGL (PixiJS or raw):** only if Canvas 2D is still the bottleneck after
  the above. That's a bigger change and a dependency decision.

## 4. Carrying it to native

The iOS app (SlingCore + SpriteKit) already:
- computes previews off the main actor (`Task.detached`) and cancels stale
  ones;
- predicts 7 200 steps in ~1–2 ms in Release, but only for the 9-body demo
  system.

It has none of the prototype's rails, rocks, robots or long horizons yet. When
those land, each phase above maps directly:

| Web phase | Native equivalent |
|---|---|
| 1: extend coast paths | Same, in SlingCore's `Prediction`: keep the working `World`, step it on. The same bit-identical test. |
| 2: ephemeris, culling, SoA | Same algorithms in `World.swift`; Swift arrays of doubles are the natural layout. |
| 3: deferred robot plans | A `Sendable` plan request; a detached task computes it; the result applies at s + L. Strict concurrency fits this well. |
| 4: workers | Actors/tasks: the sim on its own actor, rendering reads snapshots. |
| 5: rendering | SpriteKit node reuse (already done for trails); paths via `SKShapeNode` sparingly, or a Metal layer if it measures slow. |

**One engine or two?** Today the TS engine and SlingCore are separate and have
already diverged: rails, autoDock, launchEscape and target locks are TS only.
Options:

1. **Keep two engines; port from the TS design** once a mechanic settles. This
   is the cheapest now. It's the right choice while the prototype changes
   daily, as long as Phase 2's data layout keeps the port mechanical.
2. **One core compiled to both**: Swift to Wasm (supported by the Swift
   toolchain), or Rust/C to Wasm plus a Swift binding.
   - This gives one source of truth, and identical results across platforms
     if trig is done in the core rather than by each platform's math library.
   - The cost is a new toolchain in CI and losing TypeScript's edit-reload
     speed for design work.
   - Revisit when the game rules stop moving.

Cross-platform determinism only matters if replays or saves move between web
and iOS. Within one platform both engines are already deterministic.

## 5. Order and size

| Phase | Effort | Expected effect |
|---|---|---|
| 0 Measure | ½ day | Real-device baseline |
| 1 Stop recomputing paths | 1–2 days | 7 → ~50+ fps in the worst state |
| 2 Cheaper step | 2–3 days | ~2× on every simulation |
| 3 Robot planning | 2–3 days | No freezes from launch-window scans |
| 4 Threads | 3–5 days | Headroom; flat input latency |
| 5 Rendering | 1–3 days | Depends on Phase 0 findings |

Phases 1 and 3 fix what you feel. Phase 2 makes everything after it cheaper.
Phase 4 is for scale.

## 6. Risks

- **The extended coast path must match a fresh prediction exactly.** If any
  hidden state (encounter trackers, burns in progress, pending inputs) isn't
  carried over, the path drifts. The bit-identical test catches this.
- **Ephemeris memory on phones.** Keep the cap from Phase 2 item 1.
- **Deferred robot plans change behaviour slightly**, because a launch moves
  L steps later than it would today. The autopilot tests pin routes flown and
  skipped, and some test burns may need re-tuning, as the arcade loop needed
  this week.
- **Throttled desktop Chrome isn't an iPhone.** JIT behaviour, thermal
  throttling and the GPU all differ. Accept on device.
- **Cross-origin isolation** (for `SharedArrayBuffer`) can break third-party
  embeds and some hosting. Use messages unless shared memory proves
  necessary.
