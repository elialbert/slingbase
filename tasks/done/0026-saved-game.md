---
id: 0026
title: The game is saved: a relaunch goes on from where it was, for ever
owner: slingbase-0026 worker (opus) (coordinator t18f)
depends-on: 0025
model: opus
branch: task/0026-saved-game
---

# 0026: The game is saved

Eli on the phone (2026-12-24): "i thought the game saved state? i just re opened and it was
restarted. it needs to save for literally ever."

Nothing is saved today. The port brief left it open ("a cold relaunch may start a fresh system
unless a ticket says otherwise"); this is that ticket. iOS kills a backgrounded app whenever it
likes, so today a game lasts until the phone needs memory.

## Goal

There is one game, and it is never lost: not to iOS ending the app, a crash, a reboot, an app
update (TestFlight or store), nor a new phone restored from backup. Opening the app always goes
on from the last moment played. And a save written by this build can be opened by every later
build.

## Scope

- **What is saved.** Everything the rules need to go on bit for bit: the world (step, every body:
  place, velocity, rails, ids, the next id), `CyclerState` whole (probes and their cargo and fuel,
  seeds, stations, gate aims, the comet, returning seeds, flow, stage, slots, counters), actions
  logged for steps not yet done, and the config the game was made with. Plus the little of the
  app's own that would be missed: the camera's home view (0025) and the heavy/light and chip
  choice if they outlive a launch today. Not saved: what is in hand (pick, pull), sparks, sound.
- **Exact.** A game saved and loaded, then run N steps with the same actions, equals bit for bit
  the same game never saved (test over a few thousand steps with launches, nudges, a seed, a gate,
  the comet, across stage changes). So doubles are stored exactly (bit patterns or a format proven
  to round-trip; test with awkward values), and nothing depends on dictionary order.
- **Format, for ever.** Types in `CyclerCore` get an explicit, versioned save form (don't lean on
  synthesized `Codable` of internal layouts that a refactor would silently change). The file has
  a format version. Commit a save made by this build under `fixtures/cycler/saves/v1-*.sav` (two
  or three: early game, everything built, mid-comet) with a test that loads each and checks what
  it holds; **that test is the promise**: later tickets may add versions and migrations, never
  drop one. Write the rule into `AGENTS.md` (one short paragraph) and `docs/cycler-ios-port.md`.
  Unknown fields from a newer build's save are an error handled as below, not a crash.
- **When.** Written when the app stops being active (scenePhase inactive/background: finished
  before the app is suspended, using a background task assertion if needed), after every action
  the player commits, and every few seconds of play (default 5 s) so a crash loses almost
  nothing. Encoding and writing happen off the main thread from a value copy; **no frame hitch**
  (measure the main-thread cost of taking the copy with everything built; say what it is).
- **How.** Application Support (included in device backups; not Caches, not tmp, not
  UserDefaults), written atomically (temp file then replace), keeping the previous good save
  beside it (`.prev`). Load tries the newest, then the previous. A file that can't be read is
  moved aside (kept, named with the date), never deleted, and the game starts fresh only if
  neither loads. Never crash on a bad file: fuzz the loader in a test (truncated, flipped bytes,
  empty, huge counts).
- **Coming back.** The game doesn't run while the app is closed: it resumes at the step it
  stopped, paused-as-it-was clock, and the first frame after any gap is still at most 0.1 s (as
  now). The view opens at the saved home. Roads and pills rebuild from the state. Nothing plays a
  sound for events that happened before the save.
- **Long games.** A game that lasts for ever must stay sound: check and fix what grows without
  bound (the session's log of done actions, wakes, any history kept per probe), and say how step
  count and rail angles hold up over years of play (120 steps a second: say when anything loses
  precision, and fix or note it).
- **Debug/demo launches** (`-SB…` arguments, UI tests, screenshots) neither load nor save unless
  asked (`-SBSave YES`), so tests stay hermetic. Add `-SBFresh YES` to start over (Debug only).

## Not here

- No menu, no "new game" button, no iCloud sync between devices. If you think the player needs a
  way to start over, say so in the report with a suggestion; don't build it.
- No change to rules or to `fixtures/cycler/golden.json`. `web/` untouched.

## Acceptance

- Play, kill the app from the switcher, open: same step, same probes in the same places, same
  stations, same flow and stage, same view. (UI or scene-level test that tears the game down and
  builds it again from disk; and by hand in the simulator: terminate, relaunch, screenshot before
  and after as `.task-shot-*.png`.)
- Kill it mid-pull and with a pill button held: reopens with nothing in hand, nothing launched.
- Crash (simulate: no background notice): at most ~5 s of play lost, and no action the player
  committed is lost.
- A torn or garbage save: the previous one loads; with both bad, a fresh game, and the bad files
  are still on disk.
- The v1 fixture saves load and match. The saved-then-run equals never-saved test passes.
- No per-frame allocation added; frame time with everything built is unchanged within noise.
- `scripts/ci.sh` passes.
- Report: the format (a short description), file place and size with everything built, the
  measured costs, what was bounded for long games, Owner-may-flip (cadence, what of the view is
  kept), and what to try on the phone.
