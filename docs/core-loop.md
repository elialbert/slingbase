# Core loop: easier to find, harder to earn

> **Current build handoff:** [Web gameplay build plan](web-gameplay-build-plan.md).
> It supersedes this document's future implementation order and conflicting
> proposals. The December 18 notes below remain the history/specification of
> the existing tether, snap and shift experiments; do not rebuild them.

> Written 2026-12-18 after Eli's phone play of the web prototype (`web/`,
> branch `web/prototype`). It is a plan for the web prototype only. Nothing
> here is ported to iOS until it has been played and kept.

## The problem

Eli's report: the game is "fun ish and interesting ish but not compelling
enough. It boils down to casting one's finger around, flailing for that moment
of green circle, then going back to hunt that perfect pixel and releasing
carefully."

The difficulty is in the wrong place. Finding a route is a motor problem, and
once a route is found there is nothing left to plan. Three causes in the code:

1. **The aim gives no gradient.** The end of the predicted path shows one of
   four things: a catch (green brackets), a crash (red X), too fast (amber
   diamond), or a dud (grey ring). Until it turns green, nothing says whether
   the finger is 5 px or 80 px off, or whether the robot arrives ahead of or
   behind the planet. (`Renderer.arcadeMarkers`, `web/src/app/render.ts`.)
2. **The solution is a sliver.** One 200 px drag covers 0 to 30 Δv in every
   direction (`maxDv` 30, `fullScale` 200, `exponent` 1.6: about 0.16 to 0.24
   Δv per pixel in the useful range). A capture ring on a moving target is a
   few pixels wide in that space.
3. **One burn solves every trip.** A base launch pays the climb out
   (`Config.launchEscape`), fuel is free at every planet, and a base catches
   arrivals at up to 40 relative speed (`baseDockSpeed`). No trip needs a
   second burn, so there is no course to chart.

`docs/vision.md` asks for the reverse: "intellectually demanding but
mechanically relaxing" (§2), "avoid precise or awkward gestures that require
significant dexterity" (§4), and decisions like "a fast, expensive route or a
slow, efficient one" (§6).

## The principle

**Aim generously, then plan a course.** Help the finger find *a* route.
Never show the *best* route. Make the best route worth working for.

The vision's own open question is the risk to watch: "Does trajectory
prediction make the optimal move too obvious?" (§7). Parts 1 and 4 only help
the player find a route. Parts 2 and 3 are what keep the best one from being
obvious.

## Order of work

| Part | What | Size | Status |
| --- | --- | --- | --- |
| 1 | Miss tether and release snap | small, reuses existing code | built 2026-12-18; snap superseded by 1.5 |
| 1.5 | Shift view: slow time, time as colour, a widening ribbon, no snap | changes the aim | **now** |
| 2 | Maneuver nodes, a cap on each burn, arrival speed counts | the loop change | after 1 is played |
| 3 | Lane efficiency pays forever; rewind | needs 2 | later |
| 4 | Outcome flower; prograde detents | separate experiments | any time |

Play each part on the phone before starting the next. Each part ships behind
panel knobs, so the old behaviour is one toggle away.

---

## Part 1: miss tether and release snap

Goal: the flailing stops. The player can see how a shot misses and steer
toward the catch, and a release near a catch takes the catch.

### 1a. Miss tether

While aiming, and while coasting with the robot selected, mark the nearest
misses on the predicted path.

**What it shows.** For a body the path passes near without docking:

- the robot's position on the path at the moment of closest approach (a dot),
- the body's position at that same moment (a dashed ghost of the body, and a
  faint ghost of its capture ring),
- a straight line joining the two: the tether.

The player reads it directly. The ghost sits ahead of the path: the body gets
there first, so arrive sooner. The tether is short: nearly there.

**Where the numbers come from.** Do not use the engine's `closestApproach`
events. They only fire within `closeEncounterFactor` (8) body radii, which is
about 2.3 capture radii: too narrow to be a gradient, and tiny for rocks.
Compute the miss from the prediction's samples instead:

- The ship's track is `p.tracks.get(ship)`, one x,y per sample, steps in
  `p.steps`.
- Every body in arcade is on a rail, so its position at any step is a closed
  form (`web/src/sim/rails.ts` shows the arithmetic; the renderer's `lookup`
  and `app.sysPred` already give positions by step). Use the engine's own
  expression so the ghost is exactly where the body will be.
- For each candidate body, find the sample with the least ship-to-body
  distance before the path's end (the first dock or collision). Refine
  between samples (a parabola through the three samples around the minimum is
  enough) so the tether doesn't jitter as the finger moves.
- Do this once per finished preview (where `aimReadouts` / `coastReadouts`
  are rebuilt in `App.updatePredictions`), never per frame. Cost is about
  70 bodies × 3000 samples for a 100 s path. Measure it with `?perf`; if it
  shows, cull bodies by orbit radius against the path's radial range first.

**Which bodies.** Any body with a capture ring (planets, the moon, rocks).
Skip:

- the star,
- the body the robot is leaving (docked host, or `departing`), for the first
  few seconds of the path, as `readouts` already does,
- any body the path docks with or crashes into (it already has its marker),
- a miss wider than `tetherReach` capture radii (default 6).

Rank the rest by miss distance ÷ capture radius and show the best
`tetherMax` (default 2). A dud path (falls back home) shows none.

**Stability.** The set of tethered bodies must not flicker as the finger
moves. Give the current ones a little hysteresis (a newcomer must beat an
incumbent by a margin, say 15%, to replace it).

**Look.** Follow `ARCADE_LOOK`'s language (`web/src/app/arcadelook.ts`):
colour is meaning, three loudness tiers, no text, no `shadowBlur`.

- Tether line and the dot on the path: SELF colour, STATUS tier while aiming,
  quieter while coasting.
- Body ghost: dashed, as the dock ghost is drawn today (`marker.ghostA`), in
  SELF, not SAFE. SAFE means "this will catch you" and a miss must not look
  like a catch.
- Capture ring ghost: AMBIENT tier.
- As the miss shrinks toward the ring, the tether brightens (alpha from
  ambient up to status). No colour change until it is actually a catch, when
  the existing green brackets take over.
- Add the new sizes and alphas to `ARCADE_LOOK` under a `tether` key.

### 1b. Release snap

When the aim is close to a catch, the aim takes the catch.

**Behaviour.**

1. The finger slows or stops near a miss (a tether is showing).
2. A solver looks for a burn close to the finger's burn that docks with the
   tethered body.
3. If it finds one within the snap radius, the aim *is* that burn: the
   candidate, the previewed path, and what a release commits. The path turns
   green with the existing brackets. One haptic tick and one soft sound mark
   the moment (`Sound`, `web/src/app/audio.ts`).
4. The snap holds while the finger stays within `snapHoldPx` of the screen
   point that maps to the snapped burn. Move past that and the aim is the
   finger again. This is a magnet, with hysteresis: `snapHoldPx` is larger
   than the radius that started the snap, so it doesn't chatter.
5. A release while snapped commits the snapped burn.

**Hard rules.**

- **What is previewed is what is committed.** While snapped, `aim.candidate`
  is the snapped burn, `aimPred` is its prediction, and `releaseAim` commits
  exactly that input. `releaseAim` today recomputes the burn from the finger
  position at lift; while snapped it must commit the snapped candidate
  instead. A test pins this.
- **Verified by a real prediction.** A burn is only offered as a snap if a
  full prediction of it (same `Forecast`, same inputs the aim preview uses)
  ends in a dock with a body that is not the one it left, with no crash and no
  "too fast" first. Never snap on a linear estimate alone.
- **It finds a catch near the finger, never the best catch.** The solver
  starts from the finger's burn and takes the smallest change that docks. It
  does not search for cheaper routes, other targets, or slingshots.
- **Within the tank and the drag.** The snapped Δv is at most `maxDv` and at
  most the robot's fuel.
- **Deterministic.** Predictions on cloned worlds only; no clock or random
  numbers in the result.
- **Cancel still cancels.** The dead zone and `cancelPx` win over a snap.

**The solver.** `Game.correction` / `correctionGen` in
`web/src/game/rules.ts` is the model: one Newton step on the miss vector at
closest approach, a finite-difference Jacobian from two extra predictions, and
a fourth prediction to check. Differences for the snap:

- It varies the *launch burn itself* (the aim's candidate), not an extra burn
  added to a coasting ship. For a docked robot the candidate is the launch.
- The target is the tethered body (the best-ranked one), not `b.target`.
- Take up to `snapIters` (default 3) Newton steps, checking after each
  whether the prediction docks. Aim the step at the body's centre scaled back
  so the path lands inside the ring, not through the surface: a path through
  the centre is a crash on planets.
- Reject the result if the change in Δv is more than `snapDv` (see knobs),
  or if the verifying prediction doesn't dock cleanly.

**Budget.** Time stands still while aiming (`aimTimeScale` 0), and the aim
preview has `aimBudgetMs` (12 ms) a frame. The solver must share that budget:
run it as a generator sliced across frames, as `correctionGen` already is
(`SLICE`, `drain`). Start it when the aim preview for the current finger
position is complete and a tether is showing; drop it and start over when the
finger moves more than a pixel or two. A finger in motion never snaps; a
finger that pauses near a catch snaps within a few frames. On a slow phone it
just takes a few more frames. The aim path must never stall waiting for the
solver.

**In flight too.** A robot grabbed mid-flight aims a correction burn. The same
tether and snap apply; the solver varies that burn.

### Knobs

All in `ARCADE_APP` (`web/src/app/arcadetuning.ts`, type `ArcadeApp` in
`tuning.ts`), each with a comment saying what it controls, each in the panel
(`arcadeLayout`, `web/src/app/panel.ts`) under "Aim and thrust":

| Knob | Default | Controls |
| --- | --- | --- |
| `tether` | true | Draw miss tethers. |
| `tetherReach` | 6 | Show a miss within this many capture radii. |
| `tetherMax` | 2 | Most tethers at once. |
| `snap` | true | Snap the aim to a nearby catch. |
| `snapPx` | 14 | The finger must be within this many px of the catching burn's screen point to snap. |
| `snapHoldPx` | 22 | The snap lets go beyond this many px. |
| `snapIters` | 3 | Newton steps tried. |

`snapDv` is not a knob: it is `snapPx` converted through the thrust curve at
the finger's current drag length, so the snap radius is a constant size under
the finger.

With `tether` and `snap` both off the game must behave exactly as it does now.

### Tests (vitest, `web/test/`)

Behaviour only; never read source as text.

- **Tether maths**: a known near miss (set up a shot from Tide that passes a
  planet at a known distance) reports that body, with a miss distance that
  agrees with a brute-force step-by-step minimum to within the sampling
  tolerance (state the tolerance and why).
- **Tether filtering**: the star, the home body just after launch, a docked
  body and a body beyond `tetherReach` are not reported; at most `tetherMax`.
- **Snap finds a catch**: from a burn that misses a base by about one capture
  radius, the solver returns a burn within `snapDv` whose prediction docks
  with that base.
- **Snap refuses**: a miss too wide for `snapDv`, a fix needing more fuel than
  the tank holds, and a fix whose only solution crashes all return no snap.
- **Preview equals commit**: snap, release, run the world forward; the robot
  docks with the previewed body at the previewed step, and its track matches
  the snapped preview sample for sample (the existing "committed action
  follows the previewed path" tolerance).
- **Off means off**: with both knobs off, `releaseAim` commits the same input
  as before for the same finger positions.
- **Determinism**: the same aim state gives the same snap, twice.

### Checks before handing in

- `npm test` and `npm run build` pass in `web/`.
- `?perf` while aiming a long outer-system shot: the worst frame is no worse
  than before with the finger moving, and the snap arrives within about a
  quarter of a second of the finger stopping on a desktop with 4× CPU
  throttle (`node scripts/fps.mjs`).
- Screenshots (`npm run shot`, `scripts/drive.mjs`): a tethered miss, a
  snapped catch, a two-tether case in the belt.
- README: add the tether and the snap to "The game", and the knobs to the
  panel section.

### What to watch for when playing

- Does the flailing stop? Can you say why a shot missed?
- Does the snap feel like help or like the game playing itself? If the
  second, shrink `snapPx` before turning it off.
- In the belt, do tethers to rocks clutter the aim? Tune `tetherMax` and
  `tetherReach`.

---

## Part 1.5: the shift view

Played 2026-12-18: Part 1 is "definitely a lot more fun", but the verb is
still "drag the finger around", and the snap gets snagged on the belt when
aiming from the outer system at an inner planet (it takes the catch nearest
the finger, and a rock always is). Eli's direction:

- time slows while aiming instead of stopping,
- no snapping and no exact verdicts: a guide to where you will go,
- as you pull back the picture changes to a "shift" view: every body,
  everywhere, shows its path forward in time, in redshift-inspired colours,
- the robot's path is a ribbon that widens with distance.

Goal: aiming is hands-on. You lay your path across the sky's future and judge
the meeting yourself, then correct in flight.

### The one idea: time is colour

One colour ramp maps "seconds from now" to a colour: the near future blue-white,
the far future deep red (the redshift). Everything drawn in the shift view uses
this one ramp:

- each body's future path (its **streak**) is coloured by time along it,
- the robot's ribbon is coloured by time along it,
- so where the ribbon crosses a streak **in the same colour**, robot and body
  are there at the same moment. Same place and same colour is a meeting.
  Different colours: one of you is early.

The player learns one thing, with no words: match the colours.

### 1.5a. Slow time while aiming

- `tuning.aimTimeScale` defaults to 0.15 in arcade (was 0: stopped). The knob
  already exists in the panel ("time while aiming").
- The world keeps stepping while the finger is down, so the candidate burn's
  start step moves on and the aim path changes every step. Finishing a full
  100 s prediction every step is too slow on a phone. Rules:
  - The finger's path is never allowed to hitch the frame. Previews fill in
    inside `aimBudgetMs`; the path shown may be a few steps stale while it is
    replaced. Keep showing the last complete one until the next is ready (the
    existing "the aim path is always whole" behaviour, commit cff3937).
  - On release the burn is committed at the release step, as now. The coast
    preview that follows is the truth. A test pins that the committed burn
    is the finger's burn at the release step (no snap, no stale candidate).
- Everything else (robots, lanes, autopilot planning) keeps running at the
  slowed rate.

### 1.5b. Streaks: every body's future

While aiming, every rail body (planets, the moon, every rock) draws its path
from now forward, coloured by the ramp.

- **Length.** From now to the aim path's horizon: `horizonFor(ship, dv)`, the
  same length as the robot's predicted path, which already grows with the
  burn (a harder pull to a longer orbit looks further ahead). So the streaks
  lengthen as you pull back. Cap with a knob (`shiftMaxSec`, default: the
  aim horizon's own cap).
- **Maths.** Rails are closed form (`web/src/sim/rails.ts`,
  `ephemeris.ts`); no simulation. Positions must use the engine's own
  expression so a streak is exactly where the body will be.
- **Drawing cost** is the risk: about 60 bodies. Do not stroke a gradient per
  body. Split the horizon into `shiftBands` time bands (default 16) and build
  **one path per band** containing that band's piece of every body's streak:
  16 strokes a frame, not 960. In the sun frame a planet's piece is a
  circular arc (`ctx.arc`); the moon, and any followed frame, need short
  polylines. Cull streaks that are off screen.
- The streaks move as the slowed clock runs. Recompute from the closed form
  each frame (it is cheap), or shift cached samples; never run a prediction
  for them.
- **Rocks.** Thinner and fainter than planets, so the belt reads as a soft
  band of colour and planets read as clear strokes.
- If, after batching and culling, a 4×-throttled run (`scripts/fps.mjs`)
  still can't hold the frame rate while aiming, reduce the rock counts in
  `ARCADE` (`belt.count`, `drift.count`) and say so in the report. Eli has
  agreed to that. Try everything else first: tests and taught lanes name rock
  ids.

### 1.5c. The ribbon

The robot's predicted path while aiming is a band, not a line.

- Predict the finger's burn (the centre path) and two side burns: the finger
  moved `ribbonPx` (default 6) either way across the drag. The ribbon at each
  sample is the span between the two side paths. It is narrow near the robot
  and wide far away, because far ends really are that sensitive to the
  thumb. This is real information, not blur.
- Fill it at low alpha, coloured by the ramp in the same time bands as the
  streaks; draw the centre path as the existing dots over it, also
  ramp-coloured.
- The side paths may be coarser than the centre (larger `sampleEvery`) and
  may arrive a few frames later. The centre path is never delayed for them.
- Where a side path docks or crashes early, end that edge there; don't
  connect across.

### 1.5d. Ghosts in the ribbon

When a body will be inside the ribbon at the moment the robot passes, draw the
body's ghost there.

- Reuse `findTethers` (`web/src/app/tether.ts`): it already gives each body's
  closest pass and its time. A body gets a ghost when its miss at closest
  pass is within the ribbon's half-width at that time plus the body's capture
  radius.
- The ghost is the body's disc (dashed, as the dock ghost) and its capture
  ring, in the ramp colour of that moment. No line to the path, no cap of
  two (cap at `ghostMax`, default 8, nearest first).
- The ghost slides along the body's streak as the pull changes the arrival
  time. That motion is the feel of the thing: you work the line and the ghost
  together by hand.

### 1.5e. No verdicts, no snap

- **Snap** defaults to off (`snap: false`). The code and knob stay for
  comparison.
- **Tether lines** default to off while aiming (ghosts replace them). They
  stay on while coasting: they are the steering aid for a mid-flight
  correction.
- **While aiming**, the path end shows no catch brackets, no amber diamond,
  no grey dud ring. The crash X stays: a crash loses the robot for good.
- **While coasting**, a verdict marker (brackets, diamond, X) shows only when
  its event is within `verdictSec` (default 6) game seconds. Further out the
  path just fades. So the answer arrives late in the flight, when a nudge can
  still fix it.
- Knob `verdicts` ('always' | 'late' | 'never', default 'late') so the old
  behaviour is one toggle away.

### 1.5f. Entering and leaving the view

- On aim start the scene eases into the shift view over about 0.2 s: the
  normal orbit rings, lanes and body futures dim, the streaks and ribbon fade
  in. On release it eases back.
- No `shadowBlur`, no text. The ramp, band count, widths and alphas live in
  `ARCADE_LOOK` under a `shift` key.
- The ramp ends in red, and red already means DANGER in `ARCADE_LOOK`. Keep
  the crash X unmistakable (shape, ACT tier, full brightness against low-alpha
  streaks), and keep the ramp's far end a deep, dim red, not the DANGER red.
  Fuel's cyan and SELF's pale blue sit near the ramp's near end: check the
  fuel disc and the robot still read.

### Knobs

In `ARCADE_APP` / `ArcadeApp`, commented, in the panel under a new "Shift
view" folder, carried by `?p=`:

| Knob | Default | Controls |
| --- | --- | --- |
| `shift` | true | The shift view while aiming (streaks, ribbon, ghosts). |
| `shiftBands` | 16 | Time bands the ramp is drawn in. |
| `shiftMaxSec` | 100 | Longest look ahead for streaks. |
| `ribbonPx` | 6 | Finger offset of the ribbon's side paths. |
| `ghostMax` | 8 | Most ghosts at once. |
| `verdicts` | 'late' | When path-end verdicts show. |
| `verdictSec` | 6 | 'late': within this many game seconds. |

Changed defaults: `aimTimeScale` 0.15, `snap` false. With `shift` off,
`verdicts` 'always', `snap` true and `aimTimeScale` 0 the game is Part 1 as
built.

### Tests

- **Streak positions**: a streak sample at step s equals the body's position
  after stepping the world to s (bit for bit, or state the tolerance).
- **Ramp**: one function, time to colour; monotonic; the ribbon and the
  streaks use the same function (test through the public helper both call).
- **Ribbon**: half-width grows along a typical shot; zero-length drags and a
  burn over the tank give no ribbon and no crash.
- **Ghosts**: a body inside the ribbon at passing time is reported with that
  time; one outside is not; `ghostMax` holds.
- **Verdict gating**: 'late' hides a dock 20 s out and shows it at 5 s;
  'always' and 'never' do what they say; the crash X shows while aiming in
  every mode.
- **Slow-time commit**: with `aimTimeScale` 0.15, hold for a second of real
  time, release; the committed burn starts at the release step with the
  finger's Δv.
- **Old behaviour**: the Part 1 tests still pass with the Part 1 settings
  given explicitly.

### Checks before handing in

- `npm test`, `npm run build`.
- `node scripts/fps.mjs` at 4× throttle, aiming a long outer-system shot with
  the finger moving, zoomed out to the whole system: frame rate before and
  after, and the `?perf` split (prediction, draw).
- Screenshots: the shift view zoomed in (Tide to Dune), zoomed out (the
  whole system), a ghost in the ribbon, and a coasting path with a late
  verdict.
- README updated.

### Play notes, 2026-12-18 (built the same day)

- **Tap first** (`tapFirst`, default on). A drag on a robot aims only if that
  robot is selected; a tap selects it (and takes it over). The game starts,
  and a replacement robot arrives, with nothing selected. A drag on an
  unselected robot pans.
- **Coasting tethers are quieter.** None on a path that already docks; else
  only within `tetherCoastReach` (2.5) capture radii.
- **Fuel is always shown.** The tank disc and its alarm were never hidden. A
  path that reaches a rock's ring but can't pay for the landing now shows a
  red diamond with a dot, while aiming too (verdict kind 'fuel').
- **No catch marker** (`dockGhost`, default off): the body the path will dock
  with gets no dashed marker of its own. It shows as an ordinary crossing.
- **Streaks only at real crossings** (`streaks`: 'near' default, 'all'). A
  body's future is drawn only when the body will be near the robot's path *at
  the moment the robot is there* (time-matched: `findCrossings`, within
  `ARCADE_LOOK.shift.nearReachPx` of the meeting's width). There it shows a
  ghost of the body itself, its disc in its own colour with no ring or other
  marking, on its streak. The body the path docks with shows the same way. An
  orbit the path crosses while the body is elsewhere shows nothing. (A first
  version drew every spatial crossing; it read as meetings that never happen.)
- **No rings round matches.** The dashed ghosts inside the ribbon are off
  (`ghostMax` 0) and the crossing ghost has no outline
  (`ARCADE_LOOK.shift.crossRingA` 0).
- **The present is the past.** A body with a ghost on the path has its
  present disc dimmed, and its streak runs from where it is now to the ghost
  (`ARCADE_LOOK.shift.pastDim`, `fromNow`).
- **The ribbon in flight** (`coastRibbonDv`, default 0.6). A selected robot in
  flight keeps the ribbon, ghosts and crossings. Its ribbon is the span of a
  small nudge now, either way across its motion, redone once a game second.
  The scene is not dimmed.
- **A rock's ring grows as you slow down** (`Config.slowCatch` 2,
  `slowCatchSpeed` 25; arcade only, bases unaffected). The plain ring is 8.
  For a robot at relative speed v it reaches 8·(1 + 2·(1 − v/25)): 24 at
  rest, 8 at 25 u/s and faster. A robot inside the grown ring that would pass
  outside the plain one turns onto the rock, keeping its speed, if its tank
  covers the turn and the brake (`World.dockCheck`, event `dockSteer`).
  Previews run the same rule, so the path shows the turn.

### What to watch for when playing

- Can you read a meeting from the colours without thinking about it?
- Is the whole sky of streaks beautiful or noisy? Try fewer bands, fainter
  rocks.
- Is 0.15 the right slowness? Does a held aim feel alive or rushed?
- Do long shots that miss feel like "correct it" or like "wasted a minute"?
  If the second, rewind (Part 3b) moves up.

---

## Part 2: chart a course

Goal: trips worth planning. Three changes that only make sense together.

### 2a. Maneuver nodes

While aiming, with time stopped, the player can place a second burn on the
predicted path and pull it like the first.

- Touch a point on the path (not near the robot) and drag: a node appears at
  the nearest path sample, and the drag aims a burn there. The path after the
  node redraws live. The first burn stays as set.
- Tethers and the snap (Part 1) apply to the burn being dragged.
- A node can be grabbed again and re-aimed, or dragged back onto itself to
  delete it. Two nodes at most to start with.
- The course is committed as a whole. Open question: what commits it. Options
  are a tap on the robot, lifting the finger from the *first* burn with nodes
  already placed, or a tap anywhere off the path. Try the tap on the robot
  first: it is the same place the gesture started.
- Each node is an engine `burn` input at a future step, committed through the
  session like any other, so rewind and replay work unchanged.
- Fuel: the disc shows the tank after the whole course. A course that needs
  more than the tank shows the existing DANGER alarm at the node that runs
  dry.
- Lanes already store multi-leg routes (`Route.legs: [{at, pro, rad}]`), and
  the autopilot replays and corrects them. A charted course becomes a lane
  with the legs the player set. Check that trip recording captures planned
  burns the same way it captures burns made in flight.

### 2b. A cap on each burn

`maxDv` drops from 30 to about 12 (tank stays 60). The outer system then
needs burn, coast, burn, or a real slingshot. It also makes the drag finer:
the same 200 px covers 12 Δv, so each pixel matters less.

Before choosing the number, run the transfer search (`web/scripts/solve.ts`,
`solve2.ts`, `puzzle.ts`) to list what one burn of 10, 12 and 15 can reach
from Tide, and what two burns can. The inner system should stay one-burn
reachable; Rime, the Drift and Pell should not.

### 2c. Arrival speed counts

`baseDockSpeed` drops from 40 to about 12 to 15. A fast direct shot now ends
in the amber diamond. The player brakes with a node near arrival, or finds the
slow transfer that arrives gently.

Consider instead (or as well) letting a base catch any arrival but charging
the excess speed to the tank, as rocks do. Decide after trying the strict
version.

Also reconsider `Rules.grazeFuel` (fuel back for a close pass). With a cap on
each burn, a slingshot is worth doing for the speed alone, which is the real
physics. The bonus may no longer be needed.

### Risks

- Three gestures on one path (aim, node, pan) is a lot for a finger. If nodes
  feel fiddly, the fallback is in-flight burns only: launch, coast, grab the
  robot again at the right moment. That already works today and needs only 2b
  and 2c.
- Lanes fly these courses on autopilot. Tighter arrival speeds may strand
  robots that could dock before. Run `scripts/loop.ts` and the loop test.

---

## Part 3: efficiency pays forever

Goal: a reason to fly a route well, not just to fly it.

### 3a. A lane is worth what it costs

Every trip becomes a lane that robots repeat. Let the Δv of the taught course
set what the lane is worth. The simplest physical version: fuel and cargo
share the hold, so a robot on a cheap lane carries more ore per trip. A
sloppy route works; a good one compounds; re-teaching a lane is the mastery
loop. This is §6: "whether to take a fast, expensive route or a slow,
efficient one", "how to create reusable transportation routes".

Show it without words: the lane's thread is finer and brighter the cheaper
the course. Flying a lane's trip again on less Δv replaces the lane.

No scores, medals or par numbers on screen. The system running better is the
reward.

### 3b. Rewind

The vision requires rewind (§4: "There should never be a strategic
disadvantage to spending time thinking") and arcade has none. The session
already supports it (`web/src/game/session.ts`: snapshots and input-log
replay). A gesture to try: two fingers held, drag left to pull time back. It
makes failure cheap, which is what lets Part 2 be strict.

---

## Part 4: experiments

Independent of the rest. Try either when there is a free afternoon.

### 4a. Outcome flower

The pull space *is* the parameter space: every finger position is one burn. So
paint the outcome under the finger. Around the robot, faint SAFE-coloured
lobes mark the finger positions where a release catches something; the finger
goes to a lobe instead of hunting.

- A coarse polar grid over the drag (say 32 directions × 10 lengths = 320
  predictions), filled in progressively while time is stopped, in the forecast
  worker (`web/src/app/forecastworker.ts`, `runner.ts`). Refine cells next to
  a catch.
- Invalidated when the world steps or the robot changes.
- With a cap on each burn (2b) the grid gets cheaper and the lobes larger.
- Risk: this is the idea most likely to make the move too obvious. It shows
  where catches are, not which is good, and not what a second burn could do.
  If it kills the search entirely, keep it as a learner's aid behind a knob.

It could be the signature visual: a slowly blooming instrument around the
robot.

### 4b. Prograde detents

A tick on the fuel disc at prograde and retrograde (relative to the body the
robot orbits), and a light magnetic pull on the aim's direction near them.
Most good transfers are prograde or retrograde burns. Learning that is real
physical intuition, and it turns a two-dimensional search into a
one-dimensional one when the player wants it.

---

## What stays fixed

- Deterministic engine; previews run the same engine on a clone; a committed
  action follows its preview exactly.
- No words on screen in arcade. Every new indicator goes through
  `ARCADE_LOOK`.
- No scores, streaks, timers or currencies (vision §2).
- Thinking is free: time stays stopped while aiming.
- Every new behaviour has a knob in the panel and is off-able.
