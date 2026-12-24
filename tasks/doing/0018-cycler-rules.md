---
id: 0018
title: Cycler rules in pure Swift: skimming, home, comets, stages, seeds, stations, gates, flow
owner: claude-opus (coordinator t18f)
depends-on: 0017
model: opus
branch: task/0018-cycler-rules
---

# 0018: Cycler rules in pure Swift: skimming, home, comets, stages, seeds, stations, gates, flow

Part of the cycler port. Read [docs/cycler-ios-port.md](../../docs/cycler-ios-port.md) first; it
says where everything is on the web and what differs on iOS. Web reference: `web/` at `0661a58`.
Don't edit anything under `web/` or `fixtures/`.

## Goal

The whole game as rules above SlingCore, with no UI: a new pure-Swift library target in the
`SlingCore` package (suggested name `CyclerCore`; Foundation at most, the same import rule as
SlingCore). Port `web/src/game/cycler.ts` and the session in `web/src/game/toysystem.ts`.

## Scope

- **System and session.** The cycler system (star, Tide, Dune, Atlas on rails; 78 rocks from the
  seeded PRNG, seed 20261), the config struct with every default from `cyclerConfig()` and
  `CYCLER`, each with a comment on what it controls. A session: world + rules state + a log of
  actions and inputs by step; `step`, `checkpoint`, `replay` (web: `ToySession`).
- **Rules** (port brief, "The rules, in the order a step runs them"): launch (light, heavy, relay
  seed, gate seed; `probeBody` for the launch state), retire, loss and slot cooldown, skimming and
  trading up, Tide's aura and relay stations (beam, recharge), attunement and the gentle nudge,
  slingshot overdrive, comets (closed-form parabola), slots, the five stages (by total or best
  minute), rock regrowth, seeds and their counts, `deployOrbit` and `orbitAt` (ellipse or L4/L5
  snap), reclaim, gate aim, the gate's push, the rolling minute of flow. Events for the app
  (`CyclerEvent`) as values.
- **Fuel is rule state** (port brief, "Fuel that refills"): a nudge is a logged action, checked
  and deducted at commit; a gate's push is a plain instant impulse.
- **Prediction.** A predictor that copies the world, steps it, and runs the gate rule after each
  step, sampling the tracked probe every 8 steps; cancellable; safe to run off the main actor.
  The one gate function is called by the rules and by the predictor.
- **Reading a path** (`readPath`): what a predicted path skims, where it passes home or a relay,
  which gates it threads, where it meets the comet. The app paints with it.

## Acceptance criteria

- Every behaviour in `web/test/cycler.test.ts` (19 tests) has a Swift Testing counterpart that
  pins the same thing. List them in the report against the web test names.
- Replay from a checkpoint and the log is bit-identical, through skims, deliveries, a nudge, a
  retirement, an unfolding, a reclaim, a gate push and a comet.
- A previewed launch, a previewed nudge, and a previewed path through a gate and past a relay
  each equal the flight sample for sample (exact equality).
- `fixtures/cycler/golden.json` is read by the tests (as a test resource, not copied into source)
  and matched: exact, to rounding, or closely, as the port brief's "Matching the web" sets out, each
  tolerance stated and justified in a comment. The three-minute game's totals, stage, slots and
  event counts are compared; say how close they come.
- No clock, no randomness, no dictionary or set iteration in a step.
- Benchmark: one step with ten probes, three stations and a comet in the system; one 90 s preview
  (10 800 steps). State both; the preview must be comfortably under a tenth of a second on the mini.
- `scripts/ci.sh` runs the new target's tests.
