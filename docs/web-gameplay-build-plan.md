# Web gameplay build plan

> Implementation handoff, 2026-12-22. Web prototype only. Based on the review of
> `web/prototype` at `5991756` **and its uncommitted changes**. This document
> expands the investigation formerly in the git-excluded `.task-report.md`.
> The text below is the plan as proposed. **All stages are built; phone check
> pending**: results, changed seeds and open questions are in the
> [play log](web-gameplay-play-log.md).

## 1. Purpose and authority

Make a successful trip easy to execute, but a good trip hard to design.
The desired feel is arcadey, smooth and challenging: launch, swing through
gravity, make a deliberate correction, collect something, decide whether to
push farther, and get home. Complex routes should be valuable because they
use fuel, geometry and cargo well. They should risk recovery options and
unbanked cargo, rather than demand pixel hunting or fast fingers.

Eli requested this build plan for another agent. When assigned to implement it,
build the stages in order, each as an independently playable experiment. The
implementation scope is the web gameplay experiments below, within the
repository's branch/ticket rules. An iOS port, deployment, merge and TestFlight
upload are outside this handoff.

Related documents:

- [Product vision](vision.md), especially §§2, 4 and 6, remains the product brief.
- [Earlier core-loop notes](core-loop.md) preserve the December 18 phone-play
  history and the tether/snap/shift specifications. **This plan supersedes
  their future implementation order and conflicting proposals.** Keep the
  existing features available for comparison; do not rebuild them.
- [Performance plan](performance-plan.md) records existing budgets and tools.

Decisions made here to remove ambiguity for the implementing agent:

1. Editing freezes simulation. Finger lift saves a draft; an explicit launch
   control commits it. Keep the legacy release-to-fire mode as a preset.
2. Start with one ship in a compact test system. Fleet growth comes last.
3. A tank funds the whole sortie, including landing and the return home.
4. Add one future burn, not an unrestricted maneuver planner.
5. Capture is intentional in the test system; flybys must not snag a ship.
6. Do not impose a lower per-burn cap as the main difficulty mechanism.
7. Use quick whole-sortie retries for the risk experiment. Draft undo is free;
   arbitrary post-commit rewind remains a separate comparison mode.
8. Keep cheaper and faster lane alternatives when neither dominates the other.

Numbers marked as seeds are tuning hypotheses. Implement their controls and
measure the scenarios; do not present them as validated balance values.
Deliver working stages with reproducible presets even if phone play is
unavailable. Record phone checks as pending rather than claiming them or
stopping unrelated implementation work for approval.

## 2. What the investigation established

The branch has a deterministic engine, rail bodies, finite burns, prediction,
capture/braking, fuel, mining, cargo, route teaching, autopilot and fleet growth.
Recent committed changes improved robot lifecycle, indicator consistency,
whole-path previews on slow phones, and dev-server background continuity.
The working tree adds tethers, snap, the shift view, tap-before-aim and slow
rock capture. Preserve this work; the branch is dirty deliberately.

The remaining problems are structural:

- Default arcade has `maxDv = 30`, tank 60, free fuel at every planet,
  mass-driver escape, and a free base catcher accepting excess arrival speed
  up to 40. Direct base trips are forgiving once the finger finds them.
- Rocks already charge for braking; bases do not. Do not describe all arrivals
  as free, or implement a duplicate braking charge for rocks.
- A 20-unit full load normally earns the same robot. Cheap flights have little
  payoff beyond staying inside the tank and a shorter refuelling wait.
- One rock can fill the hold, leaving no reason to continue collecting.
- `learnLane` replaces the existing from→to route with the latest trip,
  regardless of whether it is better.
- At a 390 × 844 CSS-pixel viewport, a known 4 Δv Tide→rock shot has its
  finger endpoint at x ≈ 12.6. Stronger burns in that direction leave the
  screen. This is a control problem, independent of route difficulty.
- Time at 0.15× and delayed verdicts are interesting experiments, but can make
  holding/reading a shot harder without adding a route decision.

Evidence fixture: `web/test/arcade.test.ts` starts ship 100 at Tide (3), burns
at step 60 with direction `(0.9778630453949106, -0.2092459424958849)`, Δv 4,
acceleration 40. With the reviewed working tree, a paused browser preview
docked at rock 1007 at step 1248. This fixture is evidence of the current
baseline, not an acceptance target for the new test system.

Review validation: five focused test files (`aimhelp`, `shift`, `shiftnotes`,
`slowcatch`, `arcade`) passed, 43 tests total. The full suite, production build,
device lifecycle, accessibility and on-phone feel were not verified in that
review. Temporary screenshots are not durable handoff dependencies.

## 3. Build sequence and scope

| Stage | Deliverable | Depends on | Main question |
| --- | --- | --- | --- |
| 0 | Baselines, experiment presets, compact system and route probe | existing branch | Can we reproduce and compare the experiments? |
| 1 | Comfortable draft editor and explicit commit | 0 | Can the player express a burn without fighting the screen? |
| 2 | Whole-sortie fuel, intentional capture, paid arrival | 1 | Are there several worthwhile routes rather than one green answer? |
| 3 | One editable future burn | 2 | Does choosing where to burn matter? |
| 4 | Partial pickups, bank-or-continue choice, quick retry | 3 | Do ambitious routes carry understandable stakes? |
| 5 | Route alternatives and useful efficiency rewards in automation | 4 | Is improving a route worth doing repeatedly? |

Keep the existing large arcade system intact. The compact experiment is a
second preset of the same page and engine, not a new app with menus.
Do not add opponents, currencies, technology, accounts, procedural generation,
streaks, a leaderboard, countdown deadlines or a general mission editor.
Keep controls restrained; accessible icon buttons for launch, cancel and retry
are allowed and preferable to an invisible gesture vocabulary.

## 4. Shared implementation contracts

### Code ownership

| Area | Existing entry points | Intended work |
| --- | --- | --- |
| Input and editing | `web/src/app/input.ts`, `app.ts` | gesture state, draft ownership, explicit commit, camera/edit arbitration |
| Rendering and feedback | `render.ts`, `arcadelook.ts`, `audio.ts` | draft handles, node, fuel readout, capture intent, commit feedback |
| Settings and presets | `tuning.ts`, `arcadetuning.ts`, `panel.ts`, `main.ts` | opt-in experiment, URL settings, apply/restart behaviour |
| Scenario | `web/src/game/scenarios.ts` | small deterministic rail system, deposits, home |
| Game rules | `web/src/game/rules.ts` | planned courses, sortie bookkeeping, pickups, route alternatives |
| Timeline | `web/src/game/session.ts` | replayable commits/cancellations, retained retry checkpoint |
| Simulation | `web/src/sim/world.ts`, `config.ts` | optional paid base braking; preserve integrator and collision rules |
| Prediction | `forecast.ts`, `app/follow.ts`, `runner.ts` | future course inputs, versioning, bounded work |
| Tests and tools | `web/test/`, `web/scripts/` | behaviour, reachability evidence, browser interactions, perf |

Proposed new modules: `app/course.ts` for pure draft operations and validation;
`game/sortie.ts` for sortie transitions if `rules.ts` would otherwise grow too
large; `scripts/route-probe.ts` for offline search. Names are suggestions;
responsibility boundaries are requirements.

### Authoritative state and replay

- World state stays in the engine. Cargo, objectives, course queues and route
  policies belong to game/session state. Screen coordinates belong to the app.
- All physics-affecting changes use engine inputs, regenerated from replayable
  game actions where appropriate. Never directly set ship velocity or fuel from
  gestures, rendering, a retry callback or an animation.
- Keep fixed `dt = 1/120`, double precision and deterministic iteration.
  No new random outcomes, clock-based physics or different preview integrator.
- New game fields must be initialized and copied by `cloneGame`; new physics
  fields/config must survive cloning, reduction, snapshots and worker transport.
- Existing large-arcade behaviour is unchanged when the experiment is off.

### Draft model and prediction

Use a draft tied to `{ship, baseStep, sessionRevision, draftVersion}` with an
initial burn, optional future burn, capture target, and the pre-edit pause state.
Store burns in world coordinates and integer step offsets; screen handles are
derived. The draft is disposable and never part of authoritative game state.

Every prediction must identify the exact draft version, world revision,
baseline inputs and config it used. A completed old path may stay visible
while a new one fills, but cannot enable launch for a newer draft. Disable
commit until the current version has a complete validated forecast. A change
of ship, scenario, relevant settings or authoritative state invalidates it.
Do not synchronously finish a long forecast in the launch handler.
In the frozen editor, the initial input starts at `baseStep`; bypass the
legacy running-aim `leadSteps()` offset. Advancing the world to accommodate a
stale preview or shifting a validated course by a few steps is not permitted.

Preview all proposed inputs, including capture intent and future burns, on a
clone with the same existing pending inputs. Include the selected ship's
already committed future course when coasting. Avoid adding an input twice
when it exists in both a queue and a world snapshot.

`Forecast` steps physics, not the whole logistics game. It cannot certify
future refuels, mining, lane growth or hypothetical return legs by itself.
In this plan, a course ends at the first dock/collision. Resource collection
and the next departure are separate decisions. For measured complete sorties,
use a cloned `Session`/game run, rather than claiming a physics-only forecast
has simulated those rules. A return reserve is advisory unless an actual
return trajectory has been simulated and verified.

### Logging a course

The current `Session.commitInput` logs execution steps; repeated calls are not
an atomic course command, and `undo()` removes one log entry. Avoid building
course undo/cancellation by deleting future entries from the UI.

Recommended implementation:

1. Add one logged `GameAction` to commit a course, containing a deterministic
   course id, ship id, commit step and ordered engine inputs with absolute steps.
2. Applying it installs a pending course in `GameState`. `preStep` emits its
   inputs only at their due steps. Call `onPlayerInput` for emitted player
   burns at execution time so trip recording captures each leg correctly.
3. Add a logged cancel/replace-course action. At an in-flight edit, preview
   cancellation of the selected ship's remaining old course plus the new draft;
   commit both as one semantic replacement. Cancelling the draft preserves the
   old course. Already active thrust is not retroactively removed.
4. Clone/snapshot the queue, including its execution cursor. Course ids use
   deterministic counters, not time or randomness. Expose a pure helper for
   previewing effective pending inputs in their stable execution order.
5. Remove remaining course inputs deterministically on docking, collision or
   scrapping, so a future burn cannot unexpectedly relaunch a docked ship.
6. Define same-step order: cancellation/replacement, target selection, initial
   burn; a future burn must be strictly later. Route the command through the
   same logged-action ordering on replay.

Test rewind across the commit and individual execution steps, replacement,
retry, and pending inputs. A course must not reappear after cancellation or be
duplicated by restoring a snapshot. It must replay identically whether the
session advances one step at a time or many steps per frame.

### Feedback and assistance

- Keep shift colouring as an option. In the new baseline, show exact dock,
  crash, fuel failure and too-fast verdicts while editing and coasting.
- Show a near-miss gradient for the intended target even when another body
  would be a closer miss. A flyby body must not steal the aim assistance.
- Snap remains off in the baseline. If enabled, it may only help a player-
  selected capture target; it must not choose a destination or optimize a route.
- The ribbon depicts sensitivity to a perturbation, not random outcome odds.
  Do not label it as a probability of success.
- Show fuel after the predicted landing, not just the sum of commanded burns.
  Include automatic steering/braking and active thrust already in progress.
  Show a reserve marker in a distinct shape; do not use green to promise a
  return home that has not been verified.
- Keep near-target capture generous and consistent. Surface collisions remain
  real, and can happen even if a target has been selected.

## 5. Stage 0 — reproducible experiment and small playground

### Build

1. Record the current settings and baseline test/perf output before code changes.
   Preserve the dirty work; do not reset or stash it away to get a clean branch.
2. Introduce named development presets: `legacy`, `draft`, `sortie`, `node`,
   `risk`, `lanes`. These are panel choices/shareable links, not a player menu.
   Store the experiment choice in a typed settings field and encode/decode it.
   Applying a named preset is an explicit restart; editing a live visual knob
   must not silently reapply the preset or erase other overrides.
3. Resolve the existing `main.ts` assignment forcing `settings.scenario` to
   arcade so the lab can be selected deliberately. Preserve old bare URLs.
   Saving/reopening a lab link must reconstruct its scenario and overrides.
4. Add a compact rail scenario with one ship and no automation/building in
   stages 0–4. Reuse existing constructors, graphics and fixed initial layout.

Seed layout, using arcade game units:

| Id | Role | Orbit radius / phase | Mass / radius | Rule role |
| --- | --- | --- | --- | --- |
| 1 | Star | pinned at origin | 270000 / 16 | existing central gravity |
| 3 | Tide, home | 171 / 3.6 rad | 5000 / 9 | only refuel and bank location; base |
| 4 | Dune, assist body | 252 / 1.3 rad | 3000 / 8 | gravity/flyby; no base or market |
| 1000 | Near deposit | 282 / 0.5 rad | 0.05 / 3 | ore 10, grade 1 |
| 1001 | Rich deposit | 338 / 2.0 rad | 0.05 / 4 | ore 10, grade 2 |
| 100 | Pilot | attached to Tide as in arcade | existing ship radius | one ship |

Rails orbit the star with the engine's existing expression. Seed extent 390;
start framing the whole small system so destinations are discoverable. Dune
is deliberately available as a bend in a route, not an automatic safe stop.
Its own surface remains dangerous. These phases and fuel values need probing;
adjust scenario constants if necessary and record the resulting fixture.

5. Add an offline route probe using the lab's **actual** settings. The existing
   `solve.ts`/`loop.ts` default to older logistics settings, so their answers
   are not evidence that the new lab works.
6. Search a bounded, reproducible set of departure phases, burn directions
   and magnitudes. Seed waits 0–24 game seconds in 3-second increments,
   angles at 10° intervals and Δv 2–30 in steps of 2; refine successful/near
   candidates locally. Cap candidate count and print it. Stop at first dock
   or collision; a horizon cutoff is **unknown**, not proof of impossibility.
7. Output best-found plans, commanded and total fuel cost including braking,
   flight steps, target, home-return fuel, and search coverage as JSON/console.
   Extend it in stage 3 to test a bounded set of one-node plans. Do not run
   route search in a render frame or add a route solver to normal player UI.

### Tests and completion

- Settings/preset round trips, malformed-link fallback, legacy bare link and
  explicit restart behaviour work; existing settings tests continue passing.
- Two builds of the same lab have identical initial state and rails.
- Lab has one home market, no unintended refuelling/building, correct deposits.
- Record at least one reproducible local out-and-back. If absent, tune the
  seed layout before tightening budgets. Do not loosen physics tests to fit it.
- Capture a phone-sized overview and baseline perf. A small system must
  actually be readable on a phone; a desktop-only screenshot is insufficient.

## 6. Stage 1 — draft editing that fits the screen

### Interaction contract

Use the following states; launch is never a side effect of pointer-up in the
new preset:

| State | Input | Result |
| --- | --- | --- |
| Flying/idle | tap pilot | select it; expose a generous edit affordance |
| Selected | tap edit affordance or begin drag on pilot | enter editor, freeze sim at an exact step |
| Editing | one-finger drag in free scene area | adjust active burn relative to previous vector |
| Editing | lift finger | retain draft; stay paused |
| Editing | drag again | continue from stored vector; no jump or reset |
| Editing | tap eligible body | set intended capture target locally |
| Editing | two-finger pan/pinch | navigate without modifying the burn |
| Editing | tap cancel / Escape | discard draft and restore prior pause state |
| Editing | tap launch / Enter | commit current validated course once, leave editor, restore prior pause state |

A tap on empty space while editing does not launch or discard the draft.
Hit priority is controls, node handles, body taps, then free-space adjustment.
Treat pointer motion below a small threshold as a tap. Editing has an obvious
visual affordance; the selected state does not secretly turn all ordinary
panning into thrust. Outside the editor, retain existing one-finger pan.

Implement relative vector adjustment by accumulating CSS-pixel displacement
in a virtual drag vector, then passing it through the thrust curve. Re-grabs
reset the pointer origin but preserve the virtual vector. Invert the mapping
when entering an existing burn. The virtual vector may extend off screen;
the actual finger never needs to. Clamp magnitude to the configured maximum
with stable behaviour on reverse drag. No pointer-lock API is required.

### Build

- Extract pure draft operations and a controller; do not expand `Aim` into an
  unstructured collection of unrelated boolean flags.
- Retain the current 30 Δv maximum for now. Fix screen reach independently.
- Freeze all authoritative simulation while an editor is open, including when
  no pointer is down. Existing `aimTimeScale` alone does not accomplish this
  once the draft outlives `aim`.
- Restore prior pause state on exit. Clear/reset accumulator and interpolation
  state as needed so edit time never becomes a catch-up burst.
- Add small launch/cancel icon controls with at least 44 CSS px touch targets,
  accessible names and keyboard equivalents. Respect safe-area insets.
- Use clear verdicts, intended-target tether and existing fuel disc in this
  preset. Keep legacy shift/late-verdict/slow-time behaviour as a comparison.
- On pointer cancel or second-finger entry, revert the unfinished gesture to
  its last saved draft; never launch. Backgrounding retains a paused draft,
  clears active pointers, and requires a fresh gesture on return.
- A cold page reload starts a sane fresh scenario. Persisting an entire session
  across browser termination is outside this build plan.

### Tests and acceptance

Pure/controller tests: zero drag, reversal, saturation, cancel, re-grab,
finger lift, pause restoration, background interruption and draft invalidation.
Browser interaction tests must drive actual pointer events and controls:

- At 390 × 844 and 844 × 390, create equal vectors in eight directions with
  the ship near each edge. Re-grabbing reaches maximum thrust in all directions.
- Re-grabbing leaves the burn unchanged until motion; camera movement and zoom
  leave its world-space vector unchanged.
- Waiting in the editor does not advance the step or spend fuel. Pin this
  through frame ticks/events, without a fixed sleep.
- Launch is disabled for an incomplete/stale forecast. Rapid edits followed by
  an immediate launch tap cannot commit the last completed old preview.
- One launch creates one logged command; double activation cannot duplicate it.
- A validated single-burn preview and committed run match sample-by-sample and
  in dock/collision step. Use existing prediction tolerances with justification.

Phone question: can Eli create and revise the intended burn comfortably without
holding a thumb on one perfect pixel? Record whether the editor feels too
modal; do not respond by removing the separate commit before comparing it.

## 7. Stage 2 — fuel for the whole sortie

### Rules and seed settings

| Setting | Lab baseline | Comparison |
| --- | --- | --- |
| Tank | 40 Δv, seed; sweep 30/40/50 | legacy 60 |
| Commanded burn maximum | 30 Δv | optional 12/15, not default |
| Acceleration | 40 | existing arcade |
| Launch escape | on at home | retain easy departure |
| Capture geometry | existing arcade rings + slow catch | do not shrink to add difficulty |
| Automatic capture | off in lab | legacy on |
| Base brake fuel | charged to ship | legacy free |
| Arrival excess-speed limits | retain 40 base / 30 other initially | stricter 12/15 base only after comparison |
| Flyby fuel grant | 0 | legacy up to 10 |
| Markets | home only, free fuel | no refuel at assist body/deposits |
| Fleet/lanes/builds | off | stage 5 |
| Preview | 60 game seconds, capped 100 | mark cutoff as unknown |

One sortie starts on departure from home and ends on return, failure or retry.
Intermediate docking does not reset the tank or erase carried cargo. Home
still refuels; departure is not allowed to assume refuelling that has not yet
applied in the authoritative state. Waiting at home for a better phase is
allowed; there is no reflex-based launch window.

### Build

1. Add a config option such as `baseBrakeFree`, defaulting to true for backward
   compatibility. In the lab set it false. Keep it separate from `base` and
   `launchEscape`: home may retain a launch driver without a free arrival brake.
2. In docking checks, use an explicit pays-for-braking condition for fuel
   eligibility and active brake `free` status. Audit final settling, low-speed
   contact docking, reported `docked.cost`, fuel exhaustion and previews so
   there is no free-arrival bypass or double payment. The limit is currently
   **excess** speed after accounting for the body's gravity, not raw speed.
3. Set `autoDock = false` in the lab. A course installs the chosen `target`
   input at its start; only that body can catch it. No target means coast/
   flyby. Capture intent changes must be included in both preview and commit.
4. Bodies used only for flybys remain solid. A locked target does not make
   other surfaces transparent. Retain slow-catch steering and charge it normally.
5. Show remaining fuel after the predicted first landing and an optional
   reserve marker. Do not invent an estimated return cost from straight-line
   distance. A debug-selected verified return course can show a certified margin.
6. Disable the graze refund in this experiment so measured fuel savings come
   from the actual trajectory. Keep the refund in the legacy preset.
7. Add an opt-in sortie controller around the existing lifecycle watcher.
   Stages 0–4 must not trigger a second robot, a 3-second rebuild or an unrelated
   take-over when the sole ship fails. Stage 4 supplies the retry UI.

### Tests and acceptance

- Identical arrival at home costs fuel in the lab and remains free in legacy.
  Verify enough-fuel success, insufficient-fuel refusal, low-speed contact and
  final brake settling. Fuel never becomes negative or gets charged twice.
- Intended flyby passes through another body's capture ring without docking;
  selecting it as the destination permits capture. Surface collision still fires.
- Preview and commit agree for steering, paid braking, failed landing and tank.
- Docking at a deposit neither refuels nor resets sortie state. Home refuels
  through logged/generated engine inputs. Replay is bit-identical.
- Route probe records at least two feasible round trips with different fuel/
  duration tradeoffs, plus a tempting outward trip whose naive return is not
  affordable. Pin explicit routes, not a claim that a coarse search is optimal.
- Avoid an impossible trap: a straightforward safe return must exist for at
  least one deposit under the selected baseline. Adjust the scenario/budget
  using evidence rather than making every capture narrower.

Phone question: does “how much will I have left after arriving?” affect the
choice of route? If no, tune the shared budget before adding a hard speed cap.

## 8. Stage 3 — one future maneuver

### Interaction and behaviour

While editing the initial burn, tap its predicted path to add one future node.
The node is associated with an integer execution step; its world position is
derived from the simulated path. Once selected, free-space relative dragging
edits its burn using the same controller as stage 1. A separate visible handle
slides its timing along the path. Do not make the same drag ambiguously mean
both time and thrust. Controls select initial burn / node and delete the node.

Commit contains the initial burn, the future burn and capture intent as one
course. The node executes automatically; the player need not grab a moving
ship at an exact instant. In flight, the editor can replace remaining future
burns and add a correction while preserving already spent fuel and active thrust.

### Build

- Limit to one future node plus the current burn. A zero current burn is valid
  when a future burn exists; use coast-until-node rather than a zero-norm input.
- Select the nearest segment of the displayed path within 24 CSS px. Interpolate
  its time, round to a step and verify by simulation. The 24 px is interaction
  tolerance, not a physics tolerance. Prefer current handles over path hits.
- Keep node timing strictly after the initial active burn ends and before the
  first docking/collision or horizon. Inspect actual active-burn completion;
  a base driver may deliver its launch immediately. Refuse overlapping thrust
  rather than silently changing the user's vector or adding two burns together.
- Moving the initial burn keeps the node's time offset, then recomputes its
  position. If it becomes invalid, show it as invalid and disable launch until
  adjusted/deleted. Do not silently slide it to a different physical moment.
- If editing mid-burn, the existing active thrust remains part of the forecast.
  A new immediate burn that overlaps it is invalid. The player can use a zero
  immediate burn and put the future node after its end, or cancel the draft
  and resume flight. Do not freeze the user in an editor with no valid exit.
- A side preview terminating before the node cannot be joined to a fictitious
  later ribbon. Rendering must end edges at their real terminal events.
- Use the shared course action/queue contract. Record future legs at execution,
  not at commit. Coasting forecasts include exactly the remaining inputs.
- Bound work to the existing prediction budgets; cancel stale versions. Cache
  the prefix before the node only if measured performance warrants it.

### Tests and acceptance

- Pure path→step selection, handle hit priority, integer rounding, zero burn,
  node deletion, invalidation, burn overlap and horizon boundaries.
- Exact same course run twice gives bit-identical state. Full-world and preview
  samples agree through both burns and paid landing, with existing tolerances.
- All legs are recorded with correct execution offsets and local-frame vectors.
- Rewind before commit removes the semantic course on branching; rewind within
  it and replay executes each remaining burn once. Replacement does not retain
  an obsolete node. A cancelled draft retains the already committed course.
- Early dock/collision cancels the node; no accidental relaunch happens later.
- Drive the editor in a browser: add, retime, re-grab, delete, commit, interrupt
  with pinch and background, then inspect engine events.
- Route probe finds one explicit equal-or-better-fuel route improved by node
  timing, and one case where moving a burn around Dune changes the result.
  Record numeric fuel/time deltas. Merely splitting a burn into consecutive
  pieces is a negative control and is not evidence of strategic depth.

Phone question: is choosing the node location more interesting than choosing
the first launch vector? If retiming is fiddly, enlarge/separate its handle.
Do not replace it with a requirement to react quickly during flight.

## 9. Stage 4 — bank or continue, with quick retries

### Rules

Use the two finite 10-unit deposits from stage 0 and a 20-unit cargo cap.
Near ore is grade 1; rich ore is grade 2. One stop leaves room for another.
Collect normally while docked; the player can depart early with a partial
pickup. Picking up ore does not refill fuel. Cargo is banked only at home.

One near load is worth 10, one rich load 20, both 30. Keep actual ore quantity
and delivered worth distinct as existing `cargo`/`haul` do. Deposit grade
changes worth, not occupied cargo space. Do not add combo multipliers or a
second currency. Banked worth can use the existing home lights/delivery effect;
there is no fleet growth yet.

The risk is committing valuable cargo and fuel farther from home. There is no
random failure, hidden perturbation, shortened thinking time or punishment for
pausing. Deterministic prediction can prove a well-planned course safe; this
is intended. The open decision is which plan to pursue and how much recovery
fuel to keep. More burns are not automatically better or worse.

### Retry/checkpoint contract

- Retain an explicit session checkpoint just before home departure, including
  world, game, carry inputs and the relevant log/sequence state. It must remain
  usable after ordinary rolling snapshots have been thinned.
  Capture it before admitting that departure's course action, not after its
  queue has been installed; retry must not immediately relaunch the old plan.
- A failure freezes the run and exposes an immediate retry affordance; it
  does not scrap/replace the player through real-time callbacks. A debug/manual
  abandon action can produce the same state when the player is stranded.
- Retry restores the sortie checkpoint: same initial phase, fuel, resources,
  banked prior deliveries, ship and pending-input state. Remove all failed-sortie
  cargo, mining depletion, taught routes and future burns. No phantom delivery,
  extra robot or duplicated ore may survive.
- A new checkpoint is captured at the next departure after a successful return
  and any actual refuelling. Preserve completed deliveries and real depletion
  from prior successful sorties. If deposits are exhausted, allow explicit
  whole-lab restart; do not silently regenerate them.
- Reset editor, watch state, hidden/wreck sets, effects, interpolation and cached
  predictions. Engine/game state comes from the checkpoint, not ad-hoc repairs.
- Draft undo/cancel remains free. In the risk preset, expose whole-sortie retry
  instead of arbitrary in-flight rewind. Keep a separate development rewind
  toggle to compare with the vision's more permissive time manipulation. This
  is a prototype tradeoff to play-test, not a permanent removal from the product.

### Tests and acceptance

- A 10-unit pickup leaves 10 capacity; a second grade-2 pickup fits and total
  cargo is 20 / worth 30. Partial departures and empty deposits work.
- Only home banks cargo. Docking elsewhere cannot create delivery credit.
- Crash with cargo does not bank it. Retry restores the exact pre-departure
  state and reproduces a known plan, even after snapshot thinning.
- Repeated retries neither manufacture ore/fuel nor erase prior banked loads.
  Failure after a future burn has been committed clears that course completely.
- Rewind/replay of a completed sortie preserves pickup, worth and banked state.
- Provide three recorded demonstrations: safe near-and-home, rich-and-home,
  near→rich→home using a useful maneuver/assist. Record fuel and duration.
- Show a tempting continuation that leaves inadequate recovery fuel; let the
  player discover/repair it in a truthful preview. Do not hide the answer until
  a point where only fast reflexes could rescue it.

Two safe sorties may eventually collect the same ore as one ambitious sortie.
That is fine: the latter should save travel/fuel or deliver a larger haul at
once, not manufacture value. If it saves neither in the measured scenario,
tune geometry before adding arbitrary multipliers.

Phone question: does returning now versus continuing feel like a real choice?
Record whether failure means “interesting plan to revise” or “tedious trip to
repeat.” If travel is tedious, add a bounded fast-coast control that stops at
the next node, encounter, dock or failure, using the same fixed-step session;
it must yield between frame budgets, not skip physical simulation.

## 10. Stage 5 — efficient routes improve the fleet

Only add this after the single-ship stages are playable and documented. Use a
`lanes` preset with the same compact geometry, existing robot production and
a small fleet cap (seed 4). Keep the risk preset available without automation.
Give each deposit 200 ore in this preset, rather than stage 4's finite 10, so
the different 10–20 unit payloads can actually be filled and compared over
several runs. Retain grades 1 and 2. Do not replenish a deposit during a run.

### Preserve competing designs

- Keep route identity stable for robots already in flight. Learning a new
  candidate must not mutate their stored legs halfway through the trip.
- Group candidates by from/to and reference-frame/capture semantics. Keep up
  to three nondominated candidates per group. Compare total measured fuel
  including arrival against flight steps; lower is better in each.
- A candidate replaces an equivalent/worse one only if it is no worse in both
  metrics and strictly better in at least one. Use a documented tiny numerical
  equality tolerance; do not use an arbitrary 10% “close enough” balance rule.
- Equal candidates retain the older id. If more than three nondominated routes
  remain, retain the cheapest, fastest, then the lowest-id remaining candidate.
  This is a bounded retention policy, not a claim of optimality.
- Apply route changes to idle robots at a safe transition. Existing active
  flights retain their own legs, target and fuel plan.

### Give fuel efficiency a concrete payoff

Build one experiment rather than a suite of economies: fuel and cargo share a
fixed launch allowance. The engine's gravity/mass rules remain unchanged.

- Plan an entire existing-style home→deposit→home loop before assigning a bot.
  Derive fuel load from a validated full-loop trial including launch adjustment,
  corrections, steering and landing, plus a configurable reserve (seed 4 Δv).
  Reject a loop needing more than the tank. A one-way route cost is insufficient.
- Refuel to that ship's assigned load, not automatically to `Rules.tank`.
  This changes the current refuel/readiness checks; audit `readyToLeave`,
  `nextLaunch`, `inTrouble` and lane indicators together so bots do not wait
  forever for a deliberately less-than-full tank.
- Seed payload formula: `min(cargoCap, floor(max(0, bayUnits - fuelSpace * fuelLoad)))`,
  with `bayUnits = 30`, `fuelSpace = 0.5`, `cargoCap = 20`. Thus loads 40/30/20
  allow cargo 10/15/20. Tune these values using measured feasible loops.
- Lock that sortie's capacity at departure until home. Spending fuel in flight
  does not expand cargo capacity at the next rock; no dumping fuel to exploit
  a larger hold. Snapshot/clone the assigned load and capacity.
  Audit mining, loading completion and autopilot departure readiness to use
  this per-ship capacity rather than the global `Rules.cargoCap`.
- Use the same rule for a player teaching a loop when this preset is enabled.
  A loop estimate must be verified before displaying its payload as available.
  No fake fuel/cargo adjustment is made by the renderer.
- When a loop is re-planned, recompute a validated load/capacity at home. Extra
  safety reserve reduces payload transparently; it does not produce magic fuel.

Select among safe loops by measured worth delivered per simulated second,
including phase wait, refuelling, mining and flight; deterministic ties use lower
fuel then older id. Keep computations in bounded planning jobs, not per frame.
Continue the existing least-used-loop distribution where the alternatives are
effectively equal. Report underlying measurements in debug tools so the choice
can be audited. A quick route can beat a frugal one; neither is always correct.

Validate candidates at deterministic nearby departure phases before describing
them as robust (seed taught phase and ±5°; bounded trial horizons). Successful
samples are evidence of those samples only. If today's exact trial fails or
needs too much fuel, skip safely as the existing autopilot does. Do not attach
a made-up probability to a deterministic lane.

### UI, tests and acceptance

- Use existing lane threads, cargo arcs, delivery effects and home lights. Show
  the currently adopted alternative more prominently. The panel/debug log can
  expose numeric comparisons; do not add a permanent statistics dashboard.
- Pure tests pin dominance, equal-candidate ties, bounded retention and stable
  ids. An active bot completes its old plan after a better candidate is taught.
- Full-loop tests prove a cheaper validated loop loads less fuel, carries more
  cargo, and actually delivers it without exceeding the tank. A fast expensive
  alternative can win on throughput in a separate fixture.
- Refuel and readiness accept assigned loads; partial tanks, empty deposits,
  corrections, skipped windows and a replacement plan cannot deadlock the fleet.
- Trial and actual autopilot share capture, fuel and payload rules. Flyby
  grants remain off; the legacy pilot-only graze bonus must not corrupt metrics.
- Snapshot/replay includes alternatives, adoption, assigned loads and capacity.
  Run the existing logistics loop tests as well as the new lab loop tests.

Phone question: does teaching an improved route produce an improvement the
player notices in the running system? If it takes numeric explanations to see
any effect, tune the scale/feedback before adding another management feature.

## 11. Settings, validation and delivery checklist

Put every experiment switch and tuning seed in typed settings with comments.
Use a cohesive experiment settings object rather than unrelated magic values.
Add its section to URL encode/decode/defaults and test older presets with absent
fields. Simulation settings live in config; game settings in rules; editing
and display settings in app settings. Keep read-only named presets distinct
from the mutable current settings.

| Control | Seed | Apply |
| --- | --- | --- |
| Experiment preset | legacy for existing bare URL | explicit restart |
| Editor mode | draft in new presets | cancel draft, then change |
| Shift / verdict mode / snap | shift optional, always, off | live, invalidate affected previews |
| Future node count | 0 before stage 3, then 1 | cancel draft, then change |
| Tank | 40 | restart |
| Base brake free | false in lab | restart |
| Capture policy | explicit target | restart |
| Graze fuel | 0 | restart |
| Deposit amount / grade | 10 each / 1 and 2 | restart |
| Risk mode / rewind comparison | retry / off | restart |
| Reserve / bay units / fuel space | 4 / 30 / 0.5 | restart |

As stages land, add behaviour tests alongside the changed feature. Suggested
files: `course.test.ts`, `course-input.test.ts` (actual browser pointers in a
browser harness), `lab.test.ts`, `sortie.test.ts`, `lanevariants.test.ts`.
Names may differ. Tests assert results and events, never read source as text.
Browser readiness waits use a condition/event and a deadline, not a fixed sleep.
If extending the old perf scripts, adapt their release-to-fire assumptions so
they actually exercise the new editor, commit control and future node.

Per implementation stage, from `web/`:

```sh
npm test
npm run build
npm run dev
# In another terminal, after server readiness:
RATE=4 node scripts/fps.mjs http://localhost:5173/?perf
```

Use an available local port if 5173 is occupied. Keep browser executable
selection configurable; existing scripts default to Linux Google Chrome.
Record median/p95/max frame times for edit, retiming, flight and automation
against the stage-0 baseline. Predictions/planning must retain bounded per-frame
work; no route-grid search or synchronous full forecast on a pointer event.
The coordinator measures 60/120 fps and tactile feel on the actual phone.

Run the repository's `scripts/ci.sh` before any push on the Mac build host,
as required by AGENTS.md. It currently covers native/engine gates rather than
the web suite, so web tests/build are also required. All direct Swift tests or
Xcode builds use `buildq`, isolated DerivedData and the worker's own simulator.
If the build host is unavailable, report that gate as unavailable; do not claim
success, upload, or modify other workers' simulators to get around it.

Self-review every stage:

- Determinism: replay exact state, course ordering, resource changes and retries.
- Conservation: unchanged engine drift bounds at the app timestep. Paid-brake
  work must not change the integrator or loosen engine tolerances.
- Performance: bounded previews/planners, no new per-frame allocation storm.
- Lifecycle: background/lock interrupts input safely, draft cannot fire on
  resume, no catch-up jump, sane fresh cold launch.
- Accessibility: controls named, keyboard usable, focus can leave the canvas;
  reserve/catch/crash distinctions do not rely only on hue.
- Edges: zero/huge/reversed drag, screen corners, invalid node, mid-burn edit,
  empty tank, unaffordable landing, ship inside a planet, extreme zoom, paused
  editor, pinch cancellation, early dock, retry after snapshot thinning.

For each stage deliver code, tests, the preset link/JSON, screenshots of its
new interactions, and a short result entry here or in a linked tracked play
log: what was tried, settings, measurable routes/costs, phone observations,
and retained/changed assumptions. Use status “built; phone check pending” when
appropriate. The transient `.task-report.md` is still required by AGENTS.md
for changes/gates/tests/risks/left-out; durable build/play knowledge belongs in
tracked docs. Do not commit that report.

Suggested small commit sequence follows the six stages, with stage 3 split
into replayable course queue, node interaction, and preview/commit coverage.
Follow the existing one-ticket/one-branch convention when tickets are assigned;
do not silently claim unrelated tickets, open PRs or merge. Preserve unrelated
working-tree changes and identify the exact paths committed.

## 12. Completion standard and deferred ideas

This build is successful when a player can comfortably express a plan, compare
at least two sensible routes, use a timed future burn to improve one, choose
between banking and continuing, retry a failed sortie quickly, and then see
an improved taught route help a small automated fleet.

Keep outcome-flower search, prograde detents, multiple future nodes, hard burn
caps, strict base arrival limits, expanded outer planets and universal in-flight
rewind out of the main sequence. Existing versions stay available where
already built. Each can become a later isolated experiment if the measured
results justify it. They are not prerequisites for completing these stages.

Do not equate more burns, more indicators or less information with more depth.
The evidence to seek is that players discover different useful plans, understand
what they give up, and enjoy executing them with relaxed hands.
