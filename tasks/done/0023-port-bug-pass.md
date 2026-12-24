---
id: 0023
title: Cycler port bug pass: read the port, find the bugs, fix them
owner: slingbase-0023 worker (opus) (coordinator t18f)
depends-on: 0022
model: opus
branch: task/0023-port-bug-pass
---

# 0023: Cycler port bug pass

Eli (2026-12-24): "slingbase for ios is working great. … go thru the port code, find and fix bugs."

The cycler port (0017 to 0022) went in overnight in six tickets, each reviewed alone. Nobody has
yet read the whole of it as one program. Do that, and fix what is wrong.

## Scope

Read all of the port: `SlingCore/Sources/CyclerCore/`, the rails and come-and-go parts of
`SlingCore/Sources/SlingCore/` that 0017 added, `Slingbase/Cycler/` (with `Sound/`), and how the
app opens into it. The web game (`web/` at `0661a58`) and `docs/cycler-ios-port.md` say what it
should do; where the port and the web differ and the port brief doesn't say why, that is a
candidate bug. Don't edit `web/` or `fixtures/`.

Where to look hardest (seams between tickets, and what a single-ticket review can't see):

- **Hand and state across tickets:** pick, pull, nudge, gate turn, pill presses, pinch call-off and
  `restorePick`, a thing that is lost (retired, crashed, delivered, folded up) while it is picked,
  pulled, followed by the camera, or under a held pill button; pick lapse timers against the paused
  or fast clock; two fingers landing together; a finger down when the app is backgrounded or the
  phone locks.
- **Life cycle:** background and foreground, lock mid-pull, rotation and size changes (portrait and
  both landscapes), a long pause (the first frame after it must not step a huge time), relaunch.
- **Pools:** every fixed pool (sparks, rings, ribbon pieces, probes, stations, flashes) at and past
  its limit: nothing drawn stale, nothing indexing out of range, nothing left visible.
- **Rules and preview:** the predictor and the flight agree (preview is flight), including through
  the gate, a relay, a delivery, and a body that comes or goes mid-preview; event order; anything
  that depends on dictionary or set order; counters that can go negative or overflow a slot count.
- **Sound and haptics:** audio session interruptions (a call, headphones out, Siri), the silent
  switch, engine restart after a route change, voices that never stop, haptics off the main
  thread, sound started before the first touch.
- **Numbers:** division by zero and NaN at zero-length pulls, zero speed, a probe exactly on a
  body, scale limits; anything force-unwrapped or `try!`.

Not here: the camera and how fingers are split between camera and hand are being reworked by
**0024 (active camera)** in parallel. Fix a real bug in `CyclerFingers.swift` or the camera part of
`CyclerScene.swift` only with the smallest change, and don't restructure either. Don't change how
the game plays or looks; a product or feel question goes in the report, not in the code.

## What a fix is

- One bug, one commit, with a test that fails before it and passes after, wherever a test can
  reach (most of this is pure code with tests already beside it). Where only a device can show it,
  say so in the report under Phone check.
- Verify before fixing: reproduce it in a test or trace the path through the code until it is
  certain. A bug found by reading whose reachability is not confirmed is listed in the report
  ("Not confirmed"), not fixed.
- Skip style, renames, and refactors. Skip what is theoretical for one player on one phone.
- Known and parked, don't redo: the Tide-with-no-slot touch (Eli's call), the synth's render lock,
  per-frame array literals in draw loops.

## Acceptance

- `.task-report.md` lists every bug found: what, where, how it shows to the player, fixed (commit)
  or not (why). Ordered by how much the player would feel it.
- Each fixed bug has its test, or a reason there can't be one.
- `fixtures/cycler/golden.json` still passes untouched. If a rules fix would change it, don't make
  the fix: report it (the web may want it too).
- `scripts/ci.sh` passes. Frame cost is no worse (nothing new made per frame).
