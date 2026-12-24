# slingbase · web prototype

A browser build of slingbase for prototyping game mechanics quickly; the results get ported back to iOS.
The game is **cycler** ([spec](../docs/toy-cycler-skimming.md), [what was built and why](../docs/web-gameplay-play-log.md)):
probes that never stop, flung from a home planet onto loops that skim ore off rocks and bring it back.
The older prototype, the arcade and its route experiments, is still here at `?x=arcade`
([build plan](../docs/web-gameplay-build-plan.md)); it will be cleaned out later.

```sh
cd web
npm install
npm run dev        # http://localhost:5173 (also on your LAN, so a phone or iPad can open it)
npm test           # engine, session, and full-loop tests (about 2 min; the loop test runs a real company)
npm run build      # type-check and production bundle in dist/
```

## The game: cycler

No menus and no words on screen. Tide (the blue planet) is home. Pull back from it to fling a probe; the
ribbon shows the next 90 s of its flight, gold where it will skim a rock, with a diamond and a ghost of Tide
at every pass home. A probe skims every rock within reach (more when it goes the rock's way), and beams its
hold home and recharges its nudges each time it passes through Tide's aura. Ore brought home lights more
slots (the pips round Tide), up to ten probes. A full hold still trades up: richer ore pushes out as much
of what it held, so a full probe gains from the outer ring, the trojans or a comet, and poorer ore is left alone.

| | |
| --- | --- |
| pull back from Tide | fling a probe (and let go of whichever was picked) |
| touch a probe | pick it: a turning reticle in its colour, everything else dims, its road shows, and a pill appears at the bottom |
| pull back on a picked probe, or anywhere on empty space while one is picked | bend its orbit; an arrow at the probe shows the push, the band is under the thumb |
| back to where the pull began, or a second finger | call it off |
| the pill | ✕ lets go of the probe; the red button, held half a second, retires it (Delete on a keyboard). Between them, the probe at a glance: a gold bar for its hold (brighter the richer the ore), a bar in its own colour for nudge fuel, a pip for each untouched load home on the way to attuning, and the worth it has brought home in all |
| a pick | lapses by itself: 4 s after a nudge, 12 s if nothing is done with it; Esc or a tap on empty space ends it now |
| tap Tide | the next pull anywhere launches. Its pill: what Tide is taking in a minute (the only place that is a number), and a chip for each thing it can fling. The chosen chip is lit and stays chosen until it is flung or changed |
| Tide's chips | the dart (tap it again for heavy or light, when a heavy probe is due), a relay seed (gold diamond), a gate seed (cyan ring). A seed is never chosen for you |
| a seed in flight | a probe to the thumb: picked as it leaves, steered the same way (a bigger tank), and it stays picked until let go of. A dashed line is the track it would settle on now; rings mark every L4 and L5, and the one that would take it lights up. Its pill's big button, held 0.4 s, unfolds it there (Enter); the red one calls it home |
| touch a station | pick it. Its pill's amber button, held, folds it up: the seed is back at Tide 8 s later (Delete) |
| pull anywhere while a gate is picked | turn it: the arrow at the gate is the way it will push. It leans to ahead, out, back and in |
| drag on empty space, nothing picked | move the camera; pinch or wheel to zoom |
| double tap | follow a planet or probe; empty space: back to the star |
| three fingers, or G | tuning panel (M: sound) |

Each probe has its own colour (five of them in turn; heavy probes are gold). Its dart points where it is
going and its wake runs from its own colour when empty to molten gold when full. Threads of light join it to
whatever it is skimming, and to Tide or a relay while it hands over.

**What unfolds as it is played** (all of it rules, in `src/game/cycler.ts`, so all of it replays):

- **Comets.** About once a minute one sweeps through on a parabola, trailing motes of grade 6 to 8 dust (belt
  rocks are 1, the outer ring 3, Atlas's trojans 5). Its path ahead is a faint violet line, brighter while a
  probe is in hand. Once it is in the system a preview that crosses its tail lights up violet, with a ghost of
  the comet where they meet; one that has yet to arrive is not foreseen.
- **Attunement.** Three loads handed over in a row with no nudge between and a probe attunes: a gold-white
  wake, a skim reach 20% wider, a fuller chord at home. A nudge undoes it, unless it is a light one (up to
  `gentleNudge`, 2.5): the arrow is gold-white up to a notch across it, which is how far that goes.
- **Slingshot overdrive.** A pass round Dune or Atlas gives 2 nudge fuel as before, and doubles the probe's
  skim rate for 15 s: its halo turns electric cyan.
- **Stages**, by all Tide has ever banked (`CYCLER.stages`: 120, 400, 900, 1800, 3200; the rim of Tide's aura
  fills toward the next). The last two also come from Tide's best minute (700, 1100 worth), whichever is first.
  1, Tide's aura grows by a quarter. 2, a relay seed. 3, every fourth slot can fly a heavy probe: a hold three
  times the size, a reach half again as wide, slower to turn. 4, a gate seed. 5, a second relay seed.
  `stageScale` in the panel scales them (0: none).
- **Building** ([spec](../docs/cycler-evolution.md)). A seed is flung from Tide, steered, and unfolded where it
  is. A **relay station** takes ore and recharges probes that pass within 40 of it, and throws the ore home in
  a long gold arc. A **sling gate** pushes whatever threads it (within 22) by 5 along its axis, once a pass, for
  no fuel; a previewed road bends through it exactly as the probe will, and shows the gate where it will be
  then. What is unfolded keeps to a closed-form track from then on: the ellipse the seed was on round the star
  alone, or a planet's L4 or L5 if it was within 36 of one (among Atlas's trojans, say). Nothing flings it
  away. Folded up, its seed comes home; a seed is never lost.
- **Flow.** What Tide took in over the last minute (`flow`, in the rules, so it replays). It is drawn as
  Tide's light, in four parts as it rises toward 1300 a minute: a gold rim, a second ring turning outside it,
  glints running round both, a white heart; and heard as a fuller chord at each delivery and, from about half,
  a pad under everything. It fades when the loops drift.

Knobs changed in the panel (G) go in the address (`?t=`). `node scripts/toys-check.mjs` plays the game in
headless Chrome with real pointer input; `npx tsx scripts/cycler-probe.ts` flies hundreds of launches without
a screen, for tuning masses (`FLOW=1`: a bot plays ten minutes and prints Tide's flow, which the stage and
light thresholds are set against); `node scripts/fps.mjs` measures the frame rate with the CPU throttled.

## The old arcade (`?x=arcade`)

Arcade was the whole prototype before cycler (the old logistics page with menus, HUD and scenarios is gone;
its engine, rules and scenarios remain in `src/`). An experiment toward a phone game with no controls and no words on screen. It uses its own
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
Time runs slow while you pull back to aim (`aimTimeScale` 0.15; 0 stops it). The disc around the robot is your fuel: its area shrinks
as you burn, and it turns amber when low. Every planet is a free-refuel base; fly into any
capture ring and you're caught (`Config.autoDock`). The path's end shows what happens: closing
brackets and the planet's ghost for a catch, a red X for a crash, an amber diamond for too fast.
While aiming, the view **shifts** (docs/core-loop.md, Part 1.5; src/app/shift.ts): the usual
markings dim and every planet, moon and rock draws its future as a streak from now to the path's
horizon, coloured by time like light from the future: white-hot now, then warm white, amber,
orange, red, and a deep dim red that nearly fades out (`ARCADE_LOOK.shift`). Your path's dots
use the same colours, so a body's streak and your path are the same colour where you meet. A
faint **ribbon** around the path is where it would go if your finger moved `ribbonPx` either
way: it widens the further ahead it looks. A body that will be inside the ribbon when you pass
shows as a dashed **ghost** in the colour of that moment. Only the crash X is shown at the path's
end while aiming; once flying, verdicts show only in the last `verdictSec` seconds
(`ARCADE_APP.verdicts`: always, late, never). Tap a robot to select it before a drag on it aims (`tapFirst`); the game starts with none selected. Streaks are drawn only for bodies that will be near your path when you are there, each with a ghost of the body at that moment (`streaks`: near / all). A rock's catch ring grows as the robot slows beside it (`Config.slowCatch`, `slowCatchSpeed`): inside the grown ring a robot that would miss turns onto the rock, paid from its tank. A selected robot in flight keeps the ribbon and ghosts: its ribbon is what a small nudge now would reach (`coastRibbonDv`). While flying, a miss tether shows only on a path that doesn't dock, within `tetherCoastReach` capture radii. A red diamond with a dot marks a ring you reach but can't afford to land in, shown while aiming too. Tether lines are off while aiming in the shift view
and the snap is off by default. Settings for the Part 1 game: shift off, verdicts always, snap
on, `aimTimeScale` 0.
A near miss gets a **tether** (src/app/tether.ts): a dot on the path where it passes closest, a
line to a dashed ghost of the body where the body will be then, and a faint ghost of its catch
ring. It brightens as the miss shrinks. The two best misses within 6 catch radii are shown, while
aiming and (dimmer) while flying (`ARCADE_APP.tether`, `tetherReach`, `tetherMax`). Hold the
finger still near a catch and the aim **snaps** to it (src/app/snap.ts): a solver looks for the
smallest change to your burn that docks with the best-tethered body, checks it with a full
prediction, and, if that burn is within `snapPx` of your finger on screen, it becomes the aim (a
soft click and a haptic tick). The path turns green, and letting go launches exactly that burn.
Move more than `snapHoldPx` away and the aim follows your finger again. Pulling back into the
dead zone still cancels.
The indicator palette and loudness levels are `ARCADE_LOOK` (src/app/arcadelook.ts). A crashed or stranded robot is
written off for good: grab another robot of the fleet. Only with none left does the last base you
docked at build you a new one. Pan, pinch, and double-tap-to-follow still work. The
knobs are in `arcadeConfig` / `arcadeRules` (scenarios.ts) and `ARCADE_APP` (src/app/arcadetuning.ts).

Rocks (an asteroid belt plus clusters at Atlas's L4/L5 points) hold ore, which shows as a gold
glint that dulls as the rock is mined. Your hold is the gold arc around the robot. Selling at a
planet puts lights around it, one per load (`Rules.buildEvery`). Each load also builds a new
robot, up to `Rules.maxShips`: a ring fills round the planet for `Rules.buildTime` game seconds, then
it appears. Every trip you fly becomes a **lane** (`Rules.lanes`), drawn as a
gold thread whose brightness is how likely it is to be flown soon (`Game.laneOdds`): faint with
no robot waiting, brighter as a waiting robot's window nears and its trial runs get close, solid
while flown. An idle robot at a planet takes the least-used loop out and back, and flies it with
the autopilot; on the way it is caught only by its own target (a locked target, so a crowded
belt doesn't snag it). A robot that can't fly its lane glows red: it missed its window (including one
where no trial run got near), it's stranded on a rock, it's at a planet with no loop to take,
or it's drifting. The console logs each flight's expected and actual outcome
(`window.arcadeDebug`). Touch any robot,
even one in flight, to take it over; the one you let go of joins the lanes.

## Tuning panel (G, or a three-finger tap)

Hidden until opened. Every knob the game plays on, live: robots and the zoomed-out clock, aim and
thrust (including the miss tethers and the snap: on/off, reach, how many, snap and hold radius in
px, Newton steps), the shift view (on/off, time bands, how far ahead, ribbon px, most ghosts, ghost the catch, streaks near/all,
verdicts and their seconds), prediction, docking, fuel, lanes, view (including the perf overlay) and sound, plus
↺ restart. Changes go in the URL (`?p=`), relative to the game's defaults, so an untouched link
stays bare and a changed one is a preset. **Presets** copies the link or JSON and resets to defaults.

## Route experiments

Seven presets in the panel's **Experiments** folder, or `?x=draft|sortie|node|risk|lanes|trips` in the address.
`?x=arcade` is the arcade. What each is for, what was measured and what to look for on a phone:
[play log](../docs/web-gameplay-play-log.md). The panel's **Try** folder has their switches.

In all but the arcade the clock stops while you plan and nothing launches by itself. Drag on your robot or press
the pencil; drag anywhere to change the burn; tap a body to choose what catches you; tap the path to add a later
burn (presets 3 to 5) and drag its handle to slide it; press the arrow to launch. While it can't be launched, a line on screen says why.
Leaving home, the dashed arrow is what its launcher adds for nothing. Where a path lands, the number is the fuel left;
under it, by a house, the least any trip so far took home from there (orange: more than you'd have).
Tapping a fleet robot only looks at it, and planning for it changes nothing: a launch is what takes it over.
Keys: E plan, arrows burn (Shift: ×10), T target, N later burn, [ ] slide it, Delete remove it, Enter launch, Esc cancel, R retry.

## Performance

See `../docs/performance-plan.md` for what was done and the numbers.

- **`?perf`** (or panel → View → perf overlay) shows a corner overlay with ms per frame for sim, previews, robot plans and drawing, plus the worst frame in the last 5 s.
- **`?noworker`** forecasts on the main thread instead of the worker. **`?dpr=1.5`** pins the pixel ratio; otherwise it drops in 0.25 steps while frames are slow.
- **`npx tsx scripts/bench.ts [minutes]`** gives engine step, prediction and robot planning costs, plus worst steps and frames. Headless.
- **`node scripts/fps.mjs [url]`** gives frame rate in headless Chrome with the CPU throttled (`RATE=4`; `PROFILE=dir` writes CPU profiles). It needs the dev server.
- **Robot plans are asked for ahead.** `Rules.planLatency` is the number of steps ahead a robot's window scans and course fixes are requested. They are worked on between frames (`Game.work`), and a plan not done by its step is finished there. It is 120 in the game (0, on the spot, is the rules default). Results are the same either way.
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
  course.ts      a player's plan as one logged action: target, burn now, burn later
  sortie.ts      what a trip from home to home used and banked
  trips.ts         the burn for being somewhere at a given moment, checked against the engine (rules.trips)
  fleet.ts         robots' runs under rules.trips: a trip like the player's, found afresh each time
  lanevariants.ts  which taught lanes are kept, and how much ore fits beside a loop's fuel
  session.ts     timeline: input log + snapshots → rewind, undo, replay (bit-identical)
  scenarios.ts   Phase 1 system, System v2, logistics levels, puzzles
src/boot.ts    picks the page: the game (cycler), or main.ts for the old arcade
src/main.ts    the arcade's page: wires app, renderer, gestures, sound, panel
src/app/       the arcade's browser shell: canvas renderer, gestures, panel, WebAudio
  arcadeplay.ts  the player's robot: take-overs, crashes, write-offs, the last-robot rebuild
  arcadetuning.ts the game's default settings and ARCADE_APP knobs
  experiments.ts the route experiments' presets
  draft.ts       the draft editor's pure parts: drag ↔ burn, draft → inputs, what makes it unflyable, picking on the path
  controls.ts    the experiments' buttons; sortiewatch.ts: their one robot, its failures and retries
  arcadelook.ts  indicator palette and loudness levels
  tether.ts      miss tethers: nearest misses on a predicted path, from its samples
  snap.ts        the aim's snap to a nearby catch: Newton steps on the burn, verified by a real forecast
  shift.ts       the shift view's pure parts: time→colour ramp, closed-form rail positions, ribbon, ghosts, verdict gating
  follow.ts      keeps a preview following the world; runner.ts + forecastworker.ts fill new ones in a worker
  perfhud.ts     the perf overlay
Cycler (the game):
  game/toysystem.ts    planets on rails, closed-form tracks, and a small session: logged inputs → bit-identical replay
  game/cycler.ts       its rules, above World.step: skimming, home, comets, attunement, overdrive, stages, seeds, stations, gates, flow
  app/toyshell.ts      canvas, camera, fingers, clock, panel; toyaim.ts: thumb → push
  app/cyclertoy.ts     what a touch means: picking and its lifetime, the pills, launches and nudges, seeds and gates, previews
  app/cyclerrender.ts  the picture: reticle, darts and wakes, siphon threads, comet, stations, Tide's light, the road ahead
  app/particles.ts, app/toydraw.ts, app/toysound.ts    sparks and glow; sky, dust, planets and ribbons; sound
scripts/       headless tools: shot.mjs/drive.mjs (headless Chrome screenshots and UI scripts),
               loop.ts (plays the whole logistics loop), solve*.ts / puzzle.ts (transfer and medal search),
               bench.ts (engine and planner costs), fps.mjs (throttled-Chrome frame rate),
               route-probe.ts (routes and their fuel in the lab), edit-check.mjs (drives the draft editor in Chrome),
               edit-monkey.mjs (random touches at it: is the player ever stuck? PRESETS=trips for that one),
               trips-check.mjs (plays ?x=trips in Chrome), fleet-run.ts (its fleet without a screen, minute by minute),
               toys-check.mjs (plays cycler in Chrome), cycler-probe.ts (its launches without a screen)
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
