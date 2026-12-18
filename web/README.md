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
| **Logistics · First haul** | One robot docked at Tide, with $300. Fly to the Moon or a gold trojan rock, mine, and sell the ore at an inhabited planet. Then save that trip as a route and switch on autopilot. Goal: $600 earned. |
| **Logistics · Company (1 h)** | Earn $10,000 within an hour of game time. Buy more robots ($400 each) and teach more routes. |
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
| T · A · M | Save the last trip as a route · autopilot · sound |
| ? | Help |

A coach line at the bottom always names the next useful step. Turn it off under View → coach hints.

### The loop

1. Select the robot. Tap the Moon or a trojan to target it.
2. Drag until the preview reads **✓ docks**, then release. Mid-flight, ⌖ trims the approach.
3. Mining is automatic while docked at an uninhabited body with ore (the Moon, Dune, Pell, rocks).
   Target an inhabited planet and fly there; the whole cargo sells the moment you dock. Ore pays
   Vesper $16, Ember $14, Tide $10, Atlas $6 (its Moon supplies it, so it pays least).
4. Every trip you fly by hand is recorded. After docking, **＋ Save last trip as a route**. The burns
   are stored relative to the ship's own orbit (prograde / radial), along with the planets' alignment
   at launch.
5. Save the way back too. Both routes become the robot's orders. Turn on **autopilot**.
6. Spend the money on more robots, bought at any inhabited planet. Robots refuel there too, paying
   `fuelPrice` dollars per Δv.

## Arcade (`/arcade.html`)

An experiment toward a phone game with no controls and no words on screen. It uses its own
system on fixed circular **rails** (an engine `Rail`, a deliberate break from Newtonian planets).
The inner system has Ember, Tide, Dune, a belt, and Atlas with its moon and trojans. The outer
system has the giant Rime, the Drift (a far belt of big rocks whose ore counts double,
`Deposit.grade`) and lonely Pell at the edge. The planets are heavy enough that a near miss bends
into a slingshot: each one's pull reaches about its catch ring, Atlas's twice that and Rime's
2.5×. Leaving a base still costs only the Δv you aim, because its mass driver pays the climb out
(`Config.launchEscape`). Swing past a planet or moon without docking and you get up to 10 fuel
back (`Rules.grazeFuel`), more the closer you pass, once per body per flight. A cyan spark on the
predicted path marks where that will happen. There are no speed controls. The clock runs at 1×
zoomed in and up to 2.5× zoomed out to the whole system (`ARCADE_APP.zoomTimeMax`). The predicted
path looks further ahead on long orbits, up to 100 s (`horizonMaxSec`), and stops at the catch.
Time stops while you pull back to aim. The disc around the robot is your fuel: its area shrinks
as you burn, and it goes green → yellow → red. Every planet is a free-refuel base; fly into any
capture ring and you're caught (`Config.autoDock`). The path's end shows what happens: a green
ring and the planet's ghost for a catch, a red X for a crash. A crashed or stranded robot is
replaced at the last base it docked at. Pan, pinch, and double-tap-to-follow still work. The
knobs are in `arcadeConfig` / `arcadeRules` (scenarios.ts) and `ARCADE_APP` (src/arcade.ts).

Rocks (an asteroid belt plus clusters at Atlas's L4/L5 points) hold ore, which shows as a gold
glint that dulls as the rock is mined. Your hold is the gold arc around the robot. Selling at a
planet puts lights around it, one per load (`Rules.buildEvery`). Each load also builds a new
robot, up to `Rules.maxShips`. Every trip you fly becomes a **lane** (`Rules.lanes`), drawn as a
gold thread whose brightness is how likely it is to be flown soon (`Game.laneOdds`): faint with
no robot waiting, brighter as a waiting robot's window nears and its trial runs get close, solid
while flown. An idle robot at a planet takes the least-used loop out and back, and flies it with
the autopilot; on the way it is caught only by its own target (a locked target, so a crowded
belt doesn't snag it). A robot that can't fly its lane glows red: it missed its window (including one
where no trial run got near), it's stranded on a rock, it's at a planet with no loop to take,
or it's drifting. The console logs each flight's expected and actual outcome
(`window.arcadeDebug`). Touch any robot,
even one in flight, to take it over; the one you let go of joins the lanes.

## Tuning panel (G)

Every constant from the handoff and the vision is live in the panel:

- **Thrust:** gesture style, finite or impulse burns, acceleration, the Δv curve.
- **Prediction:** horizon, sampling, planet "futures", "budget ms/frame" (`predictBudgetMs`: how long previews may extend each frame), "robot plans ms/frame" (`planBudgetMs`).
- **Docking:** capture ring size.
- **Economy:** tank, cargo, mining, unloading, refuelling, costs.
- **Autopilot:** launch window, simulate before launch, correction budget.
- **View:** pull zones, labels, coach, assist, glow, starfield.
- **Time and sound.**

**Presets → copy link** puts the whole tuning into the URL (`?t=…`), so a variant can be shared.

## Performance

See `../docs/performance-plan.md` for what was done and the numbers.

- **`?perf`** shows a corner overlay with ms per frame for sim, previews, robot plans and drawing, plus the worst frame in the last 5 s.
- **`?noworker`** forecasts on the main thread instead of the worker. **`?dpr=1.5`** pins the pixel ratio; otherwise it drops in 0.25 steps while frames are slow.
- **`npx tsx scripts/bench.ts [minutes]`** gives engine step, prediction and robot planning costs, plus worst steps and frames. Headless.
- **`node scripts/fps.mjs [url]`** gives frame rate in headless Chrome with the CPU throttled (`RATE=4`; `PROFILE=dir` writes CPU profiles). It needs the dev server.
- **Robot plans are asked for ahead.** `Rules.planLatency` is the number of steps ahead a robot's window scans and course fixes are requested. They are worked on between frames (`Game.work`), and a plan not done by its step is finished there. It is 120 in the arcade and 0 (on the spot) in the main game. Results are the same either way.
- **`Config.minPullMass`:** bodies lighter than this don't pull. It is off (0) by default, because ships would stop feeling rocks.

## Code map

```
src/sim/       engine port of SlingCore: deterministic leapfrog, finite burns, docking, prediction
  world.ts       World.step, swept collisions, capture-zone docking, reduced() worlds for prediction
  predict.ts     same step function on a reduced world → tracks and events for previews
  forecast.ts    a prediction that grows and drops its past (followed previews; sent to the worker as data)
  rails.ts       futures of rail bodies from the formula, no simulation
  ephemeris.ts   shared cos/sin table of every rail's angle by step
  kepler.ts      circular and elliptical orbit setup
src/game/
  rules.ts       logistics rules (Game.preStep/postStep): mining, markets and cash, routes, autopilot, puzzles
  session.ts     timeline: input log + snapshots → rewind, undo, replay (bit-identical)
  scenarios.ts   Phase 1 system, System v2, logistics levels, puzzles
src/app/       browser shell: canvas renderer, gestures, HUD, coach, panel, WebAudio
  follow.ts      keeps a preview following the world; runner.ts + forecastworker.ts fill new ones in a worker
  perfhud.ts     the ?perf overlay
scripts/       headless tools: shot.mjs/drive.mjs (headless Chrome screenshots and UI scripts),
               loop.ts (plays the whole logistics loop), solve*.ts / puzzle.ts (transfer and medal search),
               bench.ts (engine and planner costs), fps.mjs (throttled-Chrome frame rate)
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
     Before launching it nudges the first burn (at most `launchAdjust`) until a simulation docks,
     or it skips the window and scans again after 10 s (`SKIP_COOLDOWN`). Usually the nudge zeroes
     the closest approach. Between two rocks it aims at the target's position at the taught
     arrival time instead: with no gravity at either end, the closest approach jumps between passes
     as the burn changes, and the nudge could not settle on it.
  3. In flight, every 3 s, the robot runs a **closed-loop Newton correction** on the miss vector at
     closest approach. The budget is `correctionBudget`.

  Headless, `scripts/loop.ts` teaches Tide⇄trojan and then lets autopilot finish the "First haul"
  goal. That takes about 2.3 s of wall time.
- **Fuel is a Δv budget** (`tank` 60). Tide → trojan costs about 15–17 one way, and about 9 of that
  is the prograde burn to climb out of Tide's well. Refuelling at an inhabited planet costs `fuelPrice` ($1.50) per Δv.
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
