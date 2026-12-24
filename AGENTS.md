# AGENTS.md: slingbase

An iOS orbital-mechanics toy that later becomes a strategy game. One player
(Eli), TestFlight only. The product brief is [docs/vision.md](docs/vision.md);
Phases 1 and 2 (the gravity toy and its refinement) are built. The current
work is porting **cycler**, the game the web prototype settled on, to the app:
[docs/cycler-ios-port.md](docs/cycler-ios-port.md) is the brief and the
`cycler-*` tickets ask for it piece by piece. Don't build game rules, economy,
opponents, menus or tutorials beyond what a ticket asks.

## Layout

- `project.yml`: source of truth for the Xcode project (XcodeGen). The
  `.xcodeproj` is generated and untracked: run `xcodegen generate` after
  cloning and after editing `project.yml`.
- `Slingbase/`: the app. SwiftUI shell hosting a SpriteKit scene.
  Rendering, camera, gestures, haptics. iOS 26 deployment target, Swift 6.
  It opens into cycler (`Slingbase/Cycler/`); the Phase 1–2 toy is still there
  in Debug builds with the launch argument `-SBToy YES`. `CyclerDemo.swift`
  lists the Debug arguments that set up a scene for a screenshot.
- `SlingbaseTests/`: app-level unit tests (Swift Testing), run in the simulator.
- `SlingCore/`: a standalone Swift package, the simulation engine. Pure
  Swift: imports Foundation at most. **Never UIKit, SwiftUI, SpriteKit,
  CoreGraphics or QuartzCore.** Its tests run with `swift test`, no simulator.
  A second target in the package, `CyclerCore`, is cycler's rules, session and
  predictor on top of the engine's public API, under the same import rule.
- `scripts/ci.sh`: everything CI checks. `scripts/testflight.sh`: Release
  archive + export (`--upload` sends it to TestFlight; coordinator only).
- `tasks/`: the factory's tickets.
- `web/`: the browser prototype (TypeScript, Vite, its own `package.json`,
  tests and README). A design sandbox and the reference for behaviour and
  numbers being ported; it follows the same engine contract. Nothing in it
  touches the Xcode project or `scripts/ci.sh`. iOS tickets read it and don't
  edit it.
- `fixtures/`: numbers shared by both sides. The web writes them
  (`fixtures/cycler/golden.json` from `web/scripts/cycler-golden.ts`); Swift
  tests read them. Don't edit them by hand. `fixtures/cycler/saves/` is the
  app's own: saved games of every format version, only ever added to.

## Architecture rules

- **The simulation is authoritative and deterministic.** SlingCore owns all
  physical state. Double precision, a fixed timestep, a symplectic integrator
  (leapfrog / velocity Verlet). No wall-clock time, no randomness, no
  `Float`, no dictionary/set iteration order in the step, no
  concurrency inside a step. Identical state + identical inputs gives
  bit-identical results, on every run.
- **Rendering consumes sim state; it never owns or mutates it.** The renderer
  reads snapshots and interpolates between the last two fixed steps for
  display. Frame rate and simulation rate are independent. Nothing in
  SpriteKit's physics (`SKPhysicsBody`) touches orbital mechanics.
- **Inputs go through the engine's input API** (e.g. impulses at a step
  index), so they can be logged and replayed. Rewind and undo are snapshot +
  input-log replay.
- **Prediction runs the same engine on a cloned state.** A preview never
  mutates the authoritative world; a committed action must follow the
  previewed path exactly (a test pins this). Cap preview horizons or cancel
  stale predictions to stay responsive; never use a different integrator.
- **Game rules stay out of the engine.** Scoring, resources, turns and
  objectives sit on top of SlingCore and use its public API; they don't add
  fields to its step. Cycler's rules are their own pure-Swift target beside
  SlingCore, under the same import rule, and are as deterministic: a rule that
  changes motion does it through an engine input at a step, and a preview runs
  the same rule function as the game.
- **A save opens for ever.** The game on a phone is never lost: a save made
  by any build that was out opens in every later one. The file says its
  version, and each version is its own frozen set of types (`SaveV1`, `SaveV2`, `SaveV3` in
  `CyclerCore`; never edit one that has shipped). Anything new that the rules
  need to go on (a field of `CyclerState`, a config number) means a new
  version, a way to it from every older one, and a fixture of it in
  `fixtures/cycler/saves/`. The test that opens every fixture is the promise:
  never change or drop a fixture or what the test says of it.
- Units are game units (tuned for play, not astronomy). Keep constants in one
  place with a comment saying what they control.

## Build and test (on the Mac mini)

- Everything: `scripts/ci.sh`. Run it before every push; CI runs the same script.
- Engine only: `buildq swift test --package-path SlingCore --scratch-path build/slingcore`.
- Every `xcodebuild` and `swift test` goes through `buildq` (it shares the
  mini's cores; pass `-jobs 4` to direct `xcodebuild` calls). Use your own
  simulator named after your worktree (e.g. `slingbase-0003`) and keep
  DerivedData inside the worktree (`.derived/`). Never touch other workers'
  simulators.
- Simulator tests run with `-parallel-testing-enabled NO` (the default in
  `ci.sh`) so the one booted simulator is reused and no clone sims cold-boot.
- Workers don't install on the phone or upload to TestFlight; the
  coordinator does.

## Rules

- Swift 6 language mode, strict concurrency. No new `@unchecked Sendable`.
- No third-party packages without a decision in the ticket. Prefer system
  frameworks.
- Tests check behaviour, never read source files as text. Wait on events
  with a deadline, never a fixed sleep.
- Engine tests are the safety net: every engine feature lands with tests
  (replay, conservation bounds, edge cases). Tolerances are stated and
  justified in a comment, not loosened to make a test pass.
- Debug-only overlays and hooks live behind `#if DEBUG`.
- Minimal chrome: dark background, restrained type, no dashboards (vision §5).

## Self-review before handing in

Check the diff against this list and say in the report what you checked:

- **Determinism**: same inputs replay bit-identically; nothing reads the
  clock, random numbers or unordered collections inside the sim.
- **Energy / angular-momentum drift** stays within the bounds the engine
  tests pin, at the timestep the app uses.
- **Frame rate**: no per-frame allocation storms or O(n²) work in the render
  loop; prediction work is bounded. Note anything that needs a 60/120 fps
  check on the phone (the coordinator measures on device).
- **Relaunch and background**: the app comes back to a sane, moving state
  after backgrounding, a locked phone and a cold relaunch; no time jump
  explodes the sim (clamp the catch-up steps).
- **VoiceOver basics**: controls have labels; the scene doesn't trap focus.
- Short / edge cases: zero-length drags, huge drags, a ship inside a planet,
  extreme zoom, paused while dragging.

## Tickets and branches

- Tickets live in `tasks/{ready,doing,done}/` as `<id>-<slug>.md`; the folder
  is the status. Frontmatter: `id`, `title`, `owner`, `depends-on`, `model`,
  `branch`. The coordinator claims (`ready/` to `doing/`, fills `owner` and
  `branch`); the task's PR moves it to `done/`.
- One ticket, one branch: `task/<id>-<slug>`. Commit in small steps; push
  the branch. Don't open PRs or merge: the coordinator does.

## Report

When done, write `.task-report.md` in the worktree root (git-excluded, never
committed) with these headings: **Changes**, **Gates** (what `scripts/ci.sh`
printed), **Tests** (added/changed, and what they pin), **Risks** (including
anything to check on the phone), and **Left out** (what the ticket asked for
that you didn't do, and why).

## Merge gate

A PR merges when CI (GitHub Actions, check `ci`) is green and another vendor
has approved it (the `review/cross-vendor` status). The coordinator merges.
