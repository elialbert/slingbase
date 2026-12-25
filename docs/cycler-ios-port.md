# Porting cycler to iOS

A brief for the factory workers who build **cycler**, the game the web prototype settled on, in the
native app. Written 2026-12-23 against `web/` at commit `0661a58`. It follows
[web-prototype-handoff.md](web-prototype-handoff.md): same semantics, same numbers, UI described in
words and pictures, one ticket per piece (`tasks/backlog/0017` to `0022`).

Read first, in this order:

1. [vision.md](vision.md), sections 1, 5, 6, 13.
2. [toy-cycler-skimming.md](toy-cycler-skimming.md): the game's design. Its anti-goals (§1) hold on iOS.
3. [cycler-evolution.md](cycler-evolution.md): seeds, stations, gates, flow.
4. [web-gameplay-play-log.md](web-gameplay-play-log.md), from "Cycler: the game" on: what was built,
   where it left the specs and why. **Where a spec and the play log disagree, the play log and the
   code are right.**
5. `web/README.md`, "The game: cycler": every control in one table.

The web code is the reference for behaviour and numbers. Read it; don't transliterate it. It is
written for a canvas and a JS heap, and the app has its own architecture (AGENTS.md).

## What the player gets

The app opens into cycler. No menus, no words. Tide (blue) is home; pull back from it to fling a
probe; probes never stop, skim ore off rocks they pass, and hand it over each time they swing
through Tide's aura. Ore lights more slots (up to ten probes) and wakes the system in stages
(five on the web, eight here: "The ladder" below).
From stage 2 the player builds: seeds flung from Tide and unfolded into relay stations and a sling
gate. Tide's light and sound follow what it takes in a minute. Pictures: `docs/cycler-shots/`.

**Owner-may-flip defaults** (Eli hasn't ruled; say in the report if you flip one):

- Cycler replaces the gravity toy as what the app opens into. The Phase 1–2 scene stays reachable
  behind a `#if DEBUG` switch and its tests keep passing; nothing of it is deleted.
- No time controls, rewind or undo in cycler (the web has none: the clock runs at 1×, slows while a
  finger aims). `Timeline` stays for the old scene.
- No tuning panel on iOS. The web panel's defaults are the numbers; they live in one config struct.
- The web's `?x=arcade` and everything under `web/src/game/` other than `cycler.ts` and
  `toysystem.ts` is an older experiment. Don't port it.

## Where things are on the web, and where they go

| Web | What it is | iOS |
| --- | --- | --- |
| `web/src/sim/world.ts` | the engine (a superset of SlingCore: rails, fuel, docking, spawn) | SlingCore gains only what cycler needs: rails and adding/removing ships (0017) |
| `web/src/game/toysystem.ts` | circular tracks, seeded PRNG, the session (log, checkpoint, replay) | a new pure-Swift target beside SlingCore (0018) |
| `web/src/game/cycler.ts` | all the rules, `readPath`, the gate rule shared with previews | the same target (0018) |
| `web/src/sim/forecast.ts`, `app/runner.ts`, `forecastworker.ts` | previews off the main thread | a predictor in the rules target that steps a copied `World` and runs the gate rule after each step; run off the main actor, cancellable (0018, used by 0019) |
| `web/src/app/toyshell.ts` | canvas, camera, fingers, clock | the existing scene, camera and clock (0019) |
| `web/src/app/cyclerrender.ts`, `toydraw.ts`, `particles.ts` | the picture | SpriteKit (0019, 0020, 0021) |
| `web/src/app/cyclertoy.ts`, `toyaim.ts` | what a touch means | 0019 (launch), 0020 (pick, nudge, pill), 0021 (building) |
| `web/src/app/toysound.ts`, `audio.ts` | synthesised sound, `navigator.vibrate` | AVAudioEngine and Core Haptics (0022) |
| `web/test/cycler.test.ts` | 19 behaviour tests | the same behaviours as Swift Testing tests (0018) |
| `web/scripts/cycler-golden.ts` → `fixtures/cycler/golden.json` | numbers to match | read by the rules tests (0018) |

## The engine: what differs, and what to do about it

Both engines follow the same contract (handoff brief, "The engine contract"): G = 1, dt = 1/120,
kick–drift–kick, ascending id order, swept collisions. Cycler needs three things SlingCore lacks.

1. **Rails.** Cycler's planets are not integrated. Each rides a circle round the pinned star:
   `θ = phase + w·(step·dt)`, `x = r·cos θ`, `y = r·sin θ`, `w = √(M/r³)`; velocity is the
   derivative, `(−r·w·sin θ, r·w·cos θ)`. They still attract ships. This is what lets a preview, a rock or a
   station ask where a planet will be without simulating, and what keeps loops through a light Tide
   closed. In the web engine a rail body is placed at its track's position for the new step before
   forces are summed; mirror that order (`world.ts`, `placeRails`, and where it is called in
   `stepOnce`).
2. **Ships come and go.** A launch adds a ship at a step; a crash, an escape, a retirement or an
   unfolding removes one. Nothing is pulled by a ship, so the rest of the world must evolve
   bit-identically with or without it (web: `without()` and its test). The web spawns through an
   engine input (`spawn`); on iOS `World` is a value, so plain `adding`/`removing` between steps,
   called by the rules at a logged action's step, is enough.
3. **Fuel that refills.** The web engine keeps fuel on the ship and the rules top it up (`fuel`
   input). SlingCore keeps fuel out of the engine (0014: a function of the input log). **Keep it out:**
   make a probe's nudge fuel rule state. A nudge is a logged action; the rules check and deduct its
   Δv when it is committed and schedule a plain finite burn; recharging adds to the number; a
   gate's push is a plain instant impulse and costs nothing. This matches the web everywhere except
   one corner (two overlapping nudges that together ask for more than the tank: the web lets the
   second run dry mid-burn, reserving at commit refuses it; and SlingCore
   burns one at a time, so a nudge that would overlap an earlier one starts as that ends), and it removes the web's fuel
   bookkeeping round the gate. Trajectories are unaffected.

Things the web engine has that cycler turns off or never uses, so nothing to port: docking,
targets, bases, pads, slow catch, encounter events (`toyConfig()`), softening.

**Numbers.** The star is 270 000 with radius 16; Tide (id 2) r 165, mass 1, radius 0.5; Dune (3)
r 265, mass 2000, radius 5; Atlas (4) r 390, mass 6000, radius 8. These are not the demo system's
(`DemoSystem.swift`); cycler has its own. Planets are drawn bigger than they collide
(`CYCLER.drawn`). Every constant is in `cyclerConfig()` and `CYCLER` at the top of
`web/src/game/cycler.ts`, with a comment on what it controls, and all of them are in the fixture
under `config` and `constants`.

## The rules, in the order a step runs them

`cyclerRules.apply` (logged actions, before physics) and `cyclerRules.postStep` (after physics) in
`web/src/game/cycler.ts` are the specification. In brief, after each engine step, for each probe:

1. Lost if it has crashed or is beyond `lost` (574): its slot lights again after 2 s. A seed is back at Tide after 3 s.
2. Gates: a probe that has just come inside a gate (22) is pushed 5 along the gate's axis. Once a pass.
3. Skim: every rock within reach gives ore, more the nearer and the slower the relative speed
   (`skimFlow`). A full hold trades up to richer ore. A comet's dust the same, from further.
4. Home or a relay: inside Tide's aura (50, 62.5 from stage 1) or within 40 of a relay station, beam
   45 ore/s and recharge 18 Δv/s. Leaving after handing over counts toward attuning (3 in a row).
5. Slingshot: a closest pass inside Dune's or Atlas's zone gives 2 Δv and 15 s of doubled skimming.

Then slots, stages, rock regrowth, and the rolling minute of flow. Rocks, comets and stations are
**not engine bodies**: they are closed-form functions of the step (`trackAt`, `cometAt`, `orbitAt`).

Three things to get exactly right:

- **A preview is the flight.** A launch or nudge is planned 12 steps ahead (`LEAD`) and committed
  for that step, so what flies is what was drawn, to the bit. With gates, the predictor must run
  `gateStep` after each step exactly as the rules do. A test pins it (web: "the preview bends
  exactly as the probe will").
- **Replay.** Checkpoint + log reproduces state exactly. Everything the player does is a logged
  action or input at a step.
- **Order.** Probes, rocks and stations are walked in array order; inputs scheduled in one step
  apply in the order scheduled. No dictionaries in a step.

`readPath` is not a rule: it paints a predicted path (where it skims, passes home, threads a gate).
It samples every 8 steps, so its amounts are estimates; the path under it is exact.

## Matching the web: the fixture

`fixtures/cycler/golden.json` is written by `web/scripts/cycler-golden.ts` (deterministic; rerun it
if the web rules change, and say so in the PR). It holds the config and constants, the seeded
PRNG's first values, every rock, six comets, four closed-form orbits, a launch sampled each second
for 30 s, a probe through a gate (game and preview), and a scripted three-minute game.

What must match, and how closely, is for 0018 to establish and justify in a comment (AGENTS.md:
tolerances are stated, not loosened):

- **Exactly:** the PRNG (integer arithmetic), rock grades and caps, comet grades and directions.
- **To rounding (about 1e-9 relative):** rock radii and phases, planet positions at step 0, comet
  elements, orbit elements. These pass through `sin`, `cos`, `atan2`, `cbrt`, which Swift and V8
  don't promise to round alike.
- **Closely, and less so with time:** trajectories. The engine's own arithmetic is exact, but
  planets on rails take a `sin` and `cos` each step, so a last-bit difference there grows along an
  orbit, fast near a planet. The 30 s launch should agree far better than a pixel; the three-minute
  game's totals are there to catch a wrong rule (a factor of two, a missed delivery), not a wrong bit.
- **Within the port, always exactly:** its own replay and its own preview against its own flight.

## The picture and the hand

Described in `web/README.md` (controls), the play log (why each is as it is) and the pictures.
`cyclerrender.ts` says what is drawn; `cyclertoy.ts` says what a touch means, and its header
comment is the model in two paragraphs. What doesn't carry over unchanged:

- **Points, not CSS pixels.** The web's touch numbers (`TOUCH` in `cyclertoy.ts`: on-it 56, a tap
  with nothing nearer 84, on Tide 30, dead zone 16, full pull 130 launch and 160 nudge, power 1.45)
  were tuned in CSS px on a 390-wide phone. Start from the same numbers in points and say what you
  changed. Buttons are at least 44 pt (0011).
- **The pill** sits above the home indicator (safe area), 292 × 58. It is drawn, not UIKit; on iOS
  its buttons need accessibility labels (below).
- **No words** on screen. The only numbers: a probe's lifetime worth and a relay's on their pills,
  and Tide's flow on Tide's pill.
- **Light.** The web bakes glow sprites and stamps them additively, with no blur filters, and
  allocates nothing per frame. Do the SpriteKit equivalent (textures made once, additive blend) and
  hold 120 fps on the phone with ten probes, a comet and everything built (FrameStats).
- **A thumb is late.** Hit-testing a moving probe looks along where it was over the last 0.25 s
  (`miss()`); picking happens when the finger lands, not when it lifts. Keep both.
- **Random numbers** appear only in sparks and sound choices (app side). None in the rules.
- **Background and relaunch.** After a gap the game goes on from where it was and never races to
  catch up (web: a frame is never more than 0.1 s). State survives backgrounding, and
  since 0026 everything else too: see "The saved game".

**VoiceOver.** The web has only a label on the canvas. On iOS: the scene has a label saying what
it is; each pill button is an accessibility element with a label and, where it must be held, a hint
("Unfold", "Hold to unfold the seed into a station"); Tide, probes and stations are elements that
can be picked. Holding still applies under VoiceOver through the element's activation.

## The saved game

(0026; the web has none.) There is one game, and it goes on for ever: the app killed, a crash, a
reboot, an update, a phone restored from its backup.

- **Where.** `Application Support/cycler/game.sav`, with the save before it beside it as
  `game.sav.prev`. A new one is written out in full, flushed, and moved into place. One that was read
  and has no game in it is moved aside (`game.sav.unreadable.<date>`), never deleted, and the previous
  one is played; if there is none of those either, a fresh game begins. `CyclerSaveFiles` is the disk,
  `CyclerKeeper` says when.
- **One that can't be read now.** A newer build's save, or one the system won't give (any I/O error),
  may be a good game. It stays where it is, and that launch plays a fresh game and writes
  nothing, so the good one is there for the next launch that can read it. For that, the first line of
  a save and what its checksum is of stay the same in every version.
- **Whole, but absurd.** What a save says is checked field by field as it is loaded, so that nothing in
  it can trap or hang the rules or the picture. The ranges are far wider than any game. A new config or
  state field needs one too, and one that no real game can leave: a save that wouldn't open isn't written.
- **When.** After every action the player commits, every 5 s of play, and as the app leaves the
  screen. The main thread only takes a copy of the session, a value.
- **What.** The world, `CyclerState` whole (the system too), the actions asked for and not yet done, the config; and the
  app's home view and what was chosen on Tide's pill. Not what is in hand, sparks, wakes or sound.
  Loaded and run on, it equals to the bit the game that was never saved (a test pins it).
- **The format, for ever.** A line `cycler-save <version> <checksum>`, then JSON with every number
  that isn't whole as its bit pattern in hex. `CyclerSave` reads and writes it; `SaveV1` is version
  1, `SaveV2` version 2 (0027: the system is in it, whole, and not only its seed),
  `SaveV3` version 3 (0028: the builder, the rings, the end), `SaveV4` version 4 (0033: the same
  fields, with the stage counted on the ladder of eight).
  **A save made by any build opens in every later one.** So a version that has shipped is never
  edited. A change of what is saved adds a version (new types beside `SaveV1`), keeps reading the
  older ones, and adds fixtures of the new one to `fixtures/cycler/saves/`
  (`CYCLER_WRITE_SAVES=1 swift test --package-path SlingCore --filter writeTheFixtures`, then what it
  prints goes in `SaveFixtures.swift`). `everySaveEverMadeOpens` is the promise. A version 1 save is of
  the classic system, and is brought up to version 2 as it is read (`SaveV1.upgraded`), as one of version 2 is to 3: with no builder out and no rings. One of version 3 is brought to 4
  by its stage (`SaveV3.upgraded`): see "The ladder".
- **In Debug.** A launch with an `-SB…` argument, or for unit tests, neither loads nor saves, unless
  `-SBSave YES`. `-SBFresh YES` moves the game aside and starts over.
- **Long games.** A step is an `Int`; a time is `step·dt`. After a hundred years without a pause the
  angles' last bit is 1e-4 units at the system's edge, and nothing shows. The session's log of done
  actions is trimmed (`trimLog`); nothing else grows but the numbers.

## The ladder

(0033; the web has five of these, 1, 2, 4, 5 and 6 here, and `golden.json` is about those.) What Tide earns, by all it has
ever banked or by its best minute, whichever comes first (`Cycler.stages`, `Cycler.seedStages`):

| Stage | Gives | Total | Flow |
| --- | --- | --- | --- |
| 1 | a wider aura | 120 | |
| 2 | a relay seed | 400 | |
| 3 | a gate seed | 650 | |
| 4 | heavy probes | 900 | |
| 5 | a second gate seed | 1800 | 700 |
| 6 | a second relay seed | 3200 | 1100 |
| 7 | a third gate seed | 4000 | 1250 |
| 8 | the builder | 5000 | 1400 |

- Three gates and two relays are five stations; there is room for six (`Cycler.stationSlots`).
- **Older games.** Up to save version 3 there were six stages, without 3 and 7. A game from then opens at the stage where it has
  all it had: 3 is 4 now, 4 is 5, 5 is 6 and 6 is 8. So a gate seed from below that stage is simply at Tide as the game opens. One
  from above it, that the game's total or best minute has already earned, comes with the first step, told as any stage is.
- **The golden games** are played on this ladder as it is: what the web has costs and gives the same here, and the test counts
  only the web's stages (`GoldenTests.webStage`).
- If the ladder changes again, the number in a save means something else: that takes a new save version.

## Systems, and starting over

(0027; the web has one system.) Where a game is played is data, `CyclerSystem`: the star, home and the
other planets on their rails, belts, trojans, comets, how far out it goes. It is in `CyclerState`,
and never changes while a game lasts. Rules, previews and the picture ask the game's own.
`CyclerSystem.classic` is the web's, the one `golden.json` is about; the first game ever is in it, and so
is every game from before 0027.

- **From a seed.** `CyclerSystem.generated(seed:)` draws drafts from the seed (SplitMix64) until one
  passes `Proof`: it has room; a plain throw skims a belt and comes home; another whips round a planet and
  flies on; the builder can be flung to every other planet; and that first throw, repeated whenever there is a probe, makes the first stage within
  180 s. So every seed gives a good system. About two drafts in five are refused, most for want of room.
  The generator may change from one version of the app to the next: a save has the system in it.
- **What varies.** Planets beyond home, 2 to 4, one of them heavy (1.4–2.3% of the star, anywhere in the order), the
  rest light (0.4–1%); every track and phase; home's track 140–180; the star's mass ±10%; belts (the inner
  one is missing in one system of seven; the rich one lies beyond any of the planets), their rocks and ore; trojans;
  comets; colours, names, bands and rings. **What doesn't:** Tide's mass, size, colour and
  name; the rules, the stages and what they take.
- **What holds in all of them.** Slingshot zones and belts are each to themselves (in classic they overlap); nothing
  is further out than 510, and the opening view shows all of it, either way up. `SystemTests` checks
  this and more by other means than the generator's: 2000 seeds optimised (`scripts/ci.sh`), 16 in a debug build.
- **Starting over.** On Tide's pill, at the far end: held for 1.5 s, while the light and the game's clock go down.
  Under VoiceOver it asks once, and a second activation answers. `CyclerGames` makes the next system during the
  hold, and changes the scenes in the dark, once the new game is on disk and not before. If it can't be written, the
  light comes back and the old game goes on. On disk there is one deciding move, of the new game onto
  `game.sav`: what fails before it calls the start-over off, and after it nothing is undone. If the game that was left can't be
  put in its place then, or the app is killed, it waits as `game.sav.last.new` for the next launch or start-over
  (`CyclerSaveFiles.startOver`). So the game on screen is always the one in `game.sav`.
- **The last game.** The game that was left is kept as `game.sav.last`: one, and the next start-over takes its
  place. There is no way back to it in the app. By hand: put it in the place of `game.sav`.
- **In Debug.** `-SBSeed 7` starts in the system of that seed.

## The endgame

(0028: the rules; the web has none of it, and `golden.json` never comes to it.) Stage 8 (5000 banked, or a peak
flow of 1400) gives Tide one **builder**, a `Load` of its own with no slot. `EndgameTests` is the specification.

- **The builder** flies as a ship does, slow to turn (12 u/s², a tank of 30). It skims nothing, gates and slingshots do
  nothing to it; Tide, relays and panels recharge it. The first planet it touches (`arrival`, checked after a step and before
  the loss check, in the game and in the predictor) is converted, and it is gone. Lost, called home or done, it is back in 10 s,
  while there is a planet left.
- **Rings** (`CyclerState.rings`, in the order they were begun) are an arc of a planet's track, centred on the planet and
  turning with it: `Ring.built` of `Ring.length`. The engine knows nothing of them. All worth handed over, anywhere, also
  grows the oldest open one, by `1 / CyclerSystem.ringCost`. All the rings of a system together take `Cycler.ringsWorth`
  (13 000), however many there are: some 10 to 15 minutes. Within 12 of the built arc a probe hands over and recharges
  as at a relay (`Haven.panel`).
- **The end.** When every other ring is closed, Tide's own begins; when that closes, `CyclerState.finished` is the step. Then
  nothing can be launched, and a step only flies what is flying (gates still push it; it can be lost). It still saves and loads.

How it looks and is played (0029):

- **The hand.** The builder is a chip on Tide's pill (which is longer with it: six buttons), there while there is a planet left for
  it, dim while it is away. Flung, it is in hand like a seed until it is let go of. A chosen builder isn't saved: the format has only
  a seed there, and after a relaunch a probe is next.
- **Its road** ends on the planet as it will be then, in two rings of the panel's colour with panel reaching out along the track on both sides; nothing crosses the rings (a barred circle forbids).
- **Arrival.** `.convert` tells the picture where the builder was; the planet folds open for 1.5 s, and the camera looks at it if
  nothing else is in hand, no finger is down and the player hasn't moved the view since the last pick or pull, whether or not the builder is still in hand (`CyclerFraming.behold`).
- **Rings** are one sprite each with a shader (`CyclerRingsView`): the band is worked out in every pixel from the track's radius, how far it reaches and a
  rotation. So it is sharp at any zoom, and nothing is made or laid out as it grows, turns or is zoomed. `CyclerRingLight` is how they look
  from frame to frame: what is drawn follows what is built by about a second, so bursts of ore lay tile steadily.
- **In Debug.** `-SBStage 8`, `-SBRings "1,0.4"`, `-SBArrive Dune` and `-SBAimAt Dune`, `-SBOpen a.sav`: see `CyclerDemo`.

The ending (0030). Picture and sound only: nothing in it changes a game.

- **Driver.** `CyclerEnding` is a value the scene moves on in `update`: power up 3 s, fall 2.5 s, wink 0.6 s, grow 2 s, then the
  curtain's 0.7 s under the black. The game stands still meanwhile and touches do nothing. Positions are drawn in toward the star by
  `CyclerProjection.pull`; the black disc (`CyclerHole`) is a shader node over everything but the pill.
- **Next game** goes by the start-over path: the finished one is on disk as finished when the ending begins and is kept as the
  last game. An opened finished game plays the ending from the start. If the new one can't be saved, the screen stays black and it
  is tried again every 4 s.
- **Reduce Motion:** the rings brighten for 2.5 s, then the plain fade.
- **Sound.** Panel deliveries are capped at six a second. The wink silences the bed. The starfield is not bent.
- **In Debug.** `-SBEndingAt 5.7` holds the ending there.

The light of closed rings (0034). Picture only.

- **The level**, 0 to 1 (`CyclerFrenzy`): closed rings over all of them, and home's part built once the rest are closed. It drives the
  rings' halos and running beads, the arcs, the sparkles, the star's size, the sky's glow, rays and shimmer. The ending's power-up adds to it.
- **A flare** begins as a ring's seam is seen to close: a wave from the seam to the hub, then a shock across the system, and the
  star's answer. An opened game has none; it comes up lit at its level.
- **Drawn** by `CyclerFrenzyView` as one sheet with a shader and two fixed pools, all under the roads, stations and probes. It
  draws back while a probe is in hand or a finger pulls.
- **Reduce Motion:** a steady light, brighter with the level, and nothing that moves.
- **In Debug.** `-SBRings "1,1,0.5"` sets the level, `-SBFlareAt 0.7` holds the last ring's flare there, `-SBCalm YES` is Reduce Motion.

## Not in scope

The outer system (cycler-evolution.md part 3) is not built on the web. The numbers marked "not
tuned by play" in the play log (gate size, stage pace, flow thresholds) may move; they are config,
so a later ticket can change them without touching code.
