# slingbase · web prototype

A browser build of slingbase for prototyping game mechanics quickly; the results get ported back to iOS.
It follows `docs/web-prototype-handoff.md` and the **Orbital Logistics** direction in `docs/vision.md` §6:
you are the planning AI of a robot company. You teach robot ships orbital routes, and they repeat
those routes on their own.

```sh
cd web
npm install
npm run dev        # http://localhost:5173 (also on your LAN, so a phone or iPad can open it)
npm test           # engine, session, and full-loop tests (about 2 min; the loop test runs a real company)
npm run build      # type-check and production bundle in dist/
```

## Playing

The scenario menu is at the top left.

| Scenario | What it is |
|---|---|
| **Logistics · First haul** | One robot docked at the Tide depot. Fly to the Moon or a gold trojan rock, mine, and bring the ore home. Then teach that trip as a route and switch on autopilot. Goal: 60 ore delivered. |
| **Logistics · Company (1 h)** | Deliver 1000 ore within an hour of game time. Build more robots (40 ore each), set up depots (20 ore of cargo), and teach more routes. |
| **Logistics · Free play** | No goal. |
| **Logistics · Running company (demo)** | Four robots already running two taught lanes on autopilot: the "aquarium" from vision §6. Speed time up and watch. |
| **Puzzle · Reach Pell / Escape the star / Trojan tour** | Daily-puzzle prototypes (vision §8). One robot with a fixed tank, scored by Δv spent, with 🥇🥈🥉 medals. |
| **Sandbox · System v2 / Phase 1 (iOS)** | Free flight with two ships. Phase 1 is the iOS demo system, number for number. |

### Controls

| Input | Effect |
|---|---|
| Drag from a robot | Aim a burn. Slingshot is the default: pull back like a catapult. The dotted line shows the future path. Release to commit; drag back onto the robot to cancel. |
| Tap a body (with a robot selected) | Target it. Docking happens at the closest approach inside the dashed capture ring, and you pay the relative speed in fuel. |
| Double-tap | Ride along with a body (reference frame). Double-tap empty space to return. |
| Drag empty space · wheel · pinch | Pan and zoom |
| Space · `[` `]` · hold R / ⟲ · Z / ↶ | Pause · slower / faster (up to 64×) · rewind · undo the last burn or action |
| Tab · F · H · G | Next robot · follow · home view · tuning panel |
| C / ⌖ | Correct course: a small Newton burn that puts the closest approach onto the target |
| T · A · M | Teach a route · autopilot · sound |
| ? | Help |

A coach line at the bottom always names the next useful step. Turn it off under View → coach hints.

### The loop

1. Select the robot. Tap the Moon or a trojan to target it.
2. Drag until the preview reads **✓ docks**, then release. Mid-flight, ⌖ trims the approach.
3. Mining is automatic while docked. Target Tide and fly home; unloading is automatic too.
4. **● Teach a route**, then fly the trip again. The burns are recorded relative to the ship's own
   orbit (prograde / radial), along with the planets' alignment at launch.
5. Teach the way back too. Both routes become the robot's orders. Turn on **autopilot**.
6. Spend the ore on more robots and depots. Robots refuel at depots by paying ore for Δv.

## Tuning panel (G)

Every constant from the handoff and the vision is live in the panel:

- **Thrust:** gesture style, finite or impulse burns, acceleration, the Δv curve.
- **Prediction:** horizon, sampling, planet "futures".
- **Docking:** capture ring size.
- **Economy:** tank, cargo, mining, unloading, refuelling, costs.
- **Autopilot:** launch window, simulate before launch, correction budget.
- **View:** pull zones, labels, coach, assist, glow, starfield.
- **Time and sound.**

**Presets → copy link** puts the whole tuning into the URL (`?t=…`), so a variant can be shared.

## Code map

```
src/sim/       engine port of SlingCore: deterministic leapfrog, finite burns, docking, prediction
  world.ts       World.step, swept collisions, capture-zone docking, reduced() worlds for prediction
  predict.ts     same step function on a reduced world → tracks and events for previews
  kepler.ts      circular and elliptical orbit setup
src/game/
  rules.ts       logistics rules (Game.preStep/postStep): mining, depots, routes, autopilot, puzzles
  session.ts     timeline: input log + snapshots → rewind, undo, replay (bit-identical)
  scenarios.ts   Phase 1 system, System v2, logistics levels, puzzles
src/app/       browser shell: canvas renderer, gestures, HUD, coach, panel, WebAudio
scripts/       headless tools: shot.mjs/drive.mjs (headless Chrome screenshots and UI scripts),
               loop.ts (plays the whole logistics loop), solve*.ts / puzzle.ts (transfer and medal search)
test/          vitest: engine contract, System v2, session determinism, full loop
```

## Decisions worth porting back to iOS

- **Engine contract is unchanged:** G = 1, dt = 1/120, kick–drift–kick, forces summed in ascending id order,
  no softening, swept collisions, inputs at step boundaries. Rewind is a snapshot plus log replay.
- **Departing ships fall back.** A launch from inside a host's capture ring used to ignore collisions
  with that host until the ship cleared the ring. A launch too weak to climb out would then tunnel
  through the point mass and get flung out of the system for free; this was found by the escape-puzzle
  solver. Now the exemption ends as soon as the ship is coasting (no burn running) and moving back
  toward the host. (`World.detectShipEvents`.)
- **Robot autopilot is three layers.** Open-loop replay of the taught burns is not enough: trojans
  librate, and docking offsets differ.
  1. *Phase* is the relative longitude of origin and destination around their shared primary.
     The direction between the two bodies is not unique on eccentric orbits.
  2. Within ±`scanDeg` of the taught phase, the robot **simulates** the taught burns on a reduced
     world. It launches once the predicted score stops improving and the previous score was under
     `launchMiss`. Score = miss distance + 4 × relative speed above the taught docking cost.
  3. In flight, every 3 s, the robot runs a **closed-loop Newton correction** on the miss vector at
     closest approach. The budget is `correctionBudget`.

  Headless, `scripts/loop.ts` teaches Tide⇄trojan and then lets autopilot finish the "First haul"
  goal. That takes about 2.3 s of wall time.
- **Fuel is a Δv budget** (`tank` 60). Tide → trojan costs about 15–17 one way, and about 9 of that
  is the prograde burn to climb out of Tide's well. Refuelling at a depot costs `orePerDv` ore per Δv.
- **Docking** happens at the closest approach inside max(radius × 4, 3) and costs the relative speed.
  Docked ships ride their host. Trojans hold 60 ore.
- **Coach line plus ⌖ assist.** One sentence of context-sensitive guidance does most of the
  onboarding. The assist makes mid-flight corrections approachable without hiding the physics,
  because it spends real fuel.
- **Launch pads.** A docked robot keeps a fixed inertial offset on its host, but the host's
  prograde direction turns between windows (about 143° per window at Tide). So the same taught
  burn used to start from a different spot in Tide's well each time, and only every fifth window
  worked. Each route now stores its **pad**: angle from the host's prograde, plus distance. A robot
  waiting on autopilot rides to that pad before it scans. In the demo, deliveries went from 460
  to 700 ore per 20 min, and the starved lane went from 7 trips to 37. (`Route.pad`, `padOf`.)
- **Puzzle medals** come from a search: one burn plus up to two corrections (`scripts/puzzle.ts`).
  Gold sits at the best line the search found, so a player who reads gravity well can match it.
  Escape: 9.0. Pell: 16.4. The trojan tour's medals are estimates built from priced legs
  (Tide → L4-1 ≈ 11.3, L4-1 → L4-2 ≈ 9.8); the search found no L4-2 → L4-3 hop within 200 s.
- **Demo company** (`Logistics · Running company`): four robots on two taught lanes
  (Tide⇄L5-1, Tide⇄L5-2), with routes dumped by `DUMP=1 npx tsx scripts/loop.ts <trojan>`.
  `npx tsx scripts/demo.ts 20` runs it headless and reports deliveries and the worst compute
  time for one game-second.
