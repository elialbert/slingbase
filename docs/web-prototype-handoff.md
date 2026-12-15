# Web prototype handoff

A brief for building a **web prototype of slingbase** for faster design
iteration, with the results ported back to the iOS app. Written 2026-12-14,
at the start of Phase 2. Read [vision.md](vision.md) first: it is the product
brief and applies to the web prototype unchanged.

## Why a web prototype

The iOS app builds only on a shared Mac mini, and every change goes through
CI, review and TestFlight. That is too slow for feel-tuning: scales, burn
gestures, camera, prediction display, and early game-mode experiments. The web
prototype is a **design sandbox**: change a number, reload, play. Whatever
feels right there gets written up as a ticket and ported back to iOS.

It is not a second product. Keep it small, keep it honest to the physics, and
don't polish what will be rebuilt natively.

## What exists on iOS today (Phase 1, done)

- A moving solar system the app opens straight into: a pinned star, four
  planets, one moon, two ships.
- Drag on a selected ship to plan a burn. A live predicted path updates while
  dragging, and release commits it.
- Time controls: pause, speeds ¼× to 16×, hold to rewind, undo the last burn.
- Pan and zoom, and reference frames: double-tap a body to follow it.
- Fading past trails and dotted predicted paths. Rings mark close approaches
  (within 4 radii) and red rings mark collisions.

Source: `SlingCore/` (engine, pure Swift) and `Slingbase/` (SpriteKit app).
The engine is about 1 000 lines and is the part to mirror carefully.

## The engine contract (port this exactly)

These rules are what make rewind, prediction and a future multiplayer mode
work. Keep them in the web version, so tuning found there transfers 1:1.

- **Units:** G = 1. A body's `mass` is its gravitational parameter. Length is
  in game units and time in game seconds.
- **Fixed timestep:** `dt = 1/120` game s (120 steps per game second). Never
  vary dt with the frame rate. Rendering interpolates between the last two
  steps.
- **Integrator:** kick–drift–kick leapfrog, double precision (JS `number` is
  float64, which is fine). One force evaluation per step, with the result
  cached for the next opening kick. The order within step `n → n+1`:
  0. A free ship already touching a massive body crashes now (reported at `n`).
  1. Impulses due at step `n` are applied, in the order they were scheduled.
  2. Half kick `v += a·dt/2`, then drift `x += v·dt`, for every free body.
  3. Recompute accelerations at the new positions, summed over massive bodies
     in **ascending id order**.
  4. Half kick `v += a·dt/2`.
  5. Crashed ships ride along with the body they hit. Collisions are found by
     sweeping each ship's segment across the step relative to each massive
     body, so ships can't tunnel through. The earliest contact wins, and ties
     go to the lower id.
- **Bodies:** massive (star, planets, moons; may be pinned) or ships, which
  are massless test particles: they feel gravity but exert none. Each has a
  collision radius. No softening. A minimum force distance of 1e-6 only guards
  against division by zero.
- **Determinism:** no wall clock, no randomness, no iteration over unordered
  maps, no concurrency inside a step. The same state plus the same inputs must
  give bit-identical results. In JS: use plain arrays sorted by id, never
  `Object.keys` order on numeric-ish keys, and no `Math.random` in the sim.
  Avoid `Math.fround` and float32 typed arrays for state.
- **Inputs:** an impulse is (ship, step, Δv), applied at a step boundary. All
  inputs go through one API so they can be logged and replayed.
- **Timeline:** rewind and undo restore the nearest snapshot, then replay the
  logged inputs. iOS snapshots every 120 steps, keeps 30 game minutes of
  history, and thins old snapshots. A world snapshot is just a deep copy.
- **Prediction:** run the same step function on a cloned world for N steps,
  sampling every 4 steps. A preview never mutates the real world, and a
  committed burn must follow the previewed path exactly. iOS predicts 60 game
  seconds (7 200 steps) and adds a short lead, based on preview latency, so
  the burn lands where the preview showed it. In a browser, run prediction in
  a Web Worker if it hitches the frame.

Rendering never owns physics. No physics-engine library (Matter, Box2D,
Rapier, …) touches orbital motion.

## The demo system (current iOS numbers)

Star: mass 100 000, radius 10, pinned at the origin.

| Body | Orbit radius | Mass | Radius | Period |
|---|---|---|---|---|
| Ember | 90 | 5 | 2.8 | ≈ 17 s |
| Tide | 150 | 20 | 4.0 | ≈ 36 s |
| Dune | 205 | 15 | 3.6 | ≈ 58 s |
| Atlas | 345 | 250 | 5.2 | ≈ 127 s |
| Moon (around Atlas) | period 11 s | 2 | 1.3 | 11 s |
| Ship 1 | 120, circular | 0 | 0.2 | ≈ 26 s |
| Ship 2 | 245, circular, **retrograde** | 0 | 0.2 | ≈ 76 s |

Orbits are circular, and every orbit takes at least 10 game seconds, so it
gets enough steps. Atlas and its moon start on a shared barycentric orbit.
Neighbouring period ratios avoid strong resonances. The source of truth is
`Slingbase/Sim/DemoSystem.swift`.

**Known problem, the reason for Phase 2 ticket 0009:** the small planets'
Hill radii (pull zones) are about the size of the planets themselves. Ember's
is even smaller than Ember. So flybys barely bend a path, and only Atlas works
as a slingshot. The planets are drawn hundreds of times too big for their
orbits, which every space game does, but here the collision radius came along
with the drawn size.

## Interaction model (current iOS)

- **Tap** selects a body. **Double-tap** a body to follow it (reference
  frame); double-tap empty space to go back to the star frame.
- **Burn gesture:** on the selected ship, drag. The default style is
  **slingshot**: pull back, and the thrust points away from the finger. A
  toggle switches to "direct" (thrust toward the finger). The drag length in
  screen points maps to Δv: a dead zone of 14 pt, then
  `|Δv| = 24 · u^1.6`, where `u = (len − 14)/200` is clamped to 0…1. Drag
  back onto the ship to cancel.
- **Reference frames:** a frame is a body, and its origin moves with it (no
  rotation). Bodies, trails and predictions are drawn as
  `p(s) − origin(s)` at the same step, with exceptions: a trail's or
  prediction's own body (and any ship or pinned body that is part of the
  frame) uses its *current* position in the origin, so a followed ship's
  preview doesn't collapse to a point. Trails store every body's position per
  sample, so they can be re-expressed in any frame. A switch eases over 0.7 s.
  Panning keeps the frame (an owner-may-flip call).
- **Time:** speeds ¼, ½, 1, 2, 4, 8, 16×. Hold-to-rewind runs at 4×. Undo
  takes back the last burn. At most 64 steps per frame, so the sim slows
  rather than spirals.

## Decisions so far (Eli, 2026-12-14)

- **Theme:** robots. The player is a central planning AI teaching robot ships
  to fly transfers and logistics missions. Keep it minimal: it shows in ship
  shapes, sounds and haptics, never in story text (vision §5).
- **Burns:** the default burn becomes a finite, constant-thrust burn with an
  acceleration cap (the ship's "20 g"). The cap is in game units, tuned so a
  typical burn lasts about 0.5–2 game s at 1×. A physically true 20 g burn
  would finish within one frame at this time compression. The burn direction
  is fixed in space during a burn (owner-may-flip).
- **Fuel:** each ship has a Δv budget, and burns spend it. This is what makes
  slingshots matter.
- **System:** smaller collision radii (3–5×) with a minimum on-screen size,
  heavier small planets, 2–3 planets on eccentric orbits, a Neptune–Pluto
  style **3:2 resonant pair** whose orbits cross without the bodies meeting,
  and a far-out **asteroid belt** of massless bodies.
- **Visibility:** you can see any body's coasting future path without planning
  a burn. A ship can have a target whose path stays visible while you aim.
  Bodies get faint pull-zone circles, and the preview gets a closest-approach
  readout ("Tide · 2.3 radii").
- **No g-limit beyond the thrust cap, and no tutorials or menus yet.**
- **Open question:** close-in mechanics such as landing and docking. This is
  the weakest part of the toy, and nothing is designed yet. It is a good thing
  to explore on the web.

## In flight on iOS (Phase 2 tickets, `tasks/`)

| Ticket | What | Status |
|---|---|---|
| 0009 | System v2 (scales, eccentric planets, 3:2 pair, belt) | ready (in `tasks/ready`; a worker is on it) |
| 0010 | Future paths for any body; ship targets | ready, after 0009 |
| 0011 | 44 pt tap targets on the time controls | ready |
| 0012 | Pull-zone circles | ready, after 0009 |
| 0013 | Finite burns with an acceleration cap | ready, after 0009 |
| 0014 | Δv budget and fuel gauge | ready, after 0013 |
| 0015 | Closest-approach readout | ready, after 0010 |

The web prototype can run ahead of these. When it settles a question (a cap
value, a gesture, a system layout), write the numbers down. iOS tickets that
haven't started yet take the web's answer.

## Repo layout for the web prototype (Eli, 2026-12-14: same repo)

- Everything web lives in **`web/`**, with its own `package.json`, tests and
  README. Nothing there touches the Xcode project or `scripts/ci.sh`.
- **CI should be split by path** (not done yet: today `.github/workflows/ci.yml`
  is one macOS job running `scripts/ci.sh`; the first web PR adds this):
  web-only PRs skip the iOS build on the mini and run
  a light lint + Vitest job instead (a GitHub-hosted Linux runner is fine for
  this). Changes under `SlingCore/`, `Slingbase/` or `project.yml` still run
  the mini build.
- **Shared engine fixtures** live in `fixtures/engine/` at the repo root
  (JSON: initial state + inputs + step count → expected final state). The web
  tests write or check them; the SlingCore tests read the same files.
- `AGENTS.md` gets a short `web/` section: the same engine contract applies,
  and the fixtures are the shared truth.

## Suggested web stack

- TypeScript, Vite, and a single `<canvas>` (2D context is enough; WebGL only
  if the belt or trails get slow). No framework is needed beyond a few DOM
  controls.
- `src/sim/`: the engine, as a direct port of SlingCore with no DOM imports.
  It should run under Node for tests (Vitest).
- `src/app/`: canvas rendering, camera, pointer/touch gestures, time controls.
- **A tuning panel** (e.g. lil-gui or Tweakpane) exposing every constant:
  masses, radii, thrust cap, Δv curve, prediction horizon, trail lengths, frame
  easing. This is the point of the prototype.
- URL or JSON scenario presets, so a configuration can be shared and
  reproduced exactly.
- Touch support from day one, so it can be tried on a phone browser; the game
  is designed for fingers.

## Porting back to iOS

- **Same semantics, same numbers.** Because both engines follow the contract
  above, a constant that feels right on the web should feel the same on iOS.
  The exceptions are anything tied to screen points vs CSS pixels, and to
  display refresh rate.
- **Shared test vectors:** export a few JSON fixtures from the web engine
  (initial state + inputs + step count → final positions). The iOS SlingCore
  tests should match them to about 1e-9. That catches port drift in both
  directions. Bit-exact matching across JS and Swift isn't guaranteed: `sqrt`
  is exact, but summation order must match.
- **One ticket per finding.** Each port-back is a normal factory task (`tasks/`
  in this repo) that cites the web experiment and its numbers. UI behaviour
  is described in words and screenshots, not copied code.
- Game-mode experiments (vision §9 Phase 3: Logistics vs Orbital Go) can be
  built on the web first. Only the chosen direction gets built natively.

## Where things live

- Product brief: `docs/vision.md`. This file: `docs/web-prototype-handoff.md`.
- Engine: `SlingCore/Sources/SlingCore/` (`World.swift` is the step function;
  `Inputs.swift`, `Prediction.swift`, `Scenario.swift` holds Kepler helpers).
- App: `Slingbase/Sim/` (system, clock, timeline, trails, ephemeris),
  `Slingbase/Impulse/` (gesture, thrust mapping, preview), `Slingbase/Render/`
  (scene, camera, frames, renderers).
- Working agreement for agents: `AGENTS.md`.
