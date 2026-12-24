---
id: 0017
title: Engine for cycler: bodies on rails, ships that come and go
owner: claude-opus (coordinator t18f)
depends-on: 0016
model: opus
branch: task/0017-cycler-engine
---

# 0017: Engine for cycler: bodies on rails, ships that come and go

Part of the cycler port. Read [docs/cycler-ios-port.md](../../docs/cycler-ios-port.md) first; it
says where everything is on the web and what differs on iOS. Web reference: `web/` at `0661a58`.
Don't edit anything under `web/` or `fixtures/`.

## Goal

Give SlingCore the two things cycler's rules need and it lacks (port brief, "The engine"): massive
bodies on closed-form circular rails, and adding and removing ships between steps. Nothing about
the game itself; no app changes.

## Scope

- **Rails.** A massive body may carry a rail: host (the pinned star; a railed host with a lower id
  if that costs nothing), radius, angular speed, phase. A railed body is never integrated. At each
  step it is placed at `θ = phase + w·(step·dt)` with velocity `(−r·w·sin θ, r·w·cos θ)`, before
  forces are summed for that step (web: `placeRails` in `web/src/sim/world.ts`, called in the
  constructor and after the drift). It attracts as any massive body does. A public function gives a
  rail's position at any step without a world (previews and rules ask where a planet will be).
- **Adding and removing ships.** `World` can return a copy with a ship added, or with ships
  removed, at its current step. Pending inputs and active burns of a removed ship go with it. The
  remaining bodies evolve bit-identically to how they would have with the ship present.
- Existing worlds with no rails behave exactly as before: every existing test passes unchanged.
- Fuel stays out of the engine (0014; the port brief says why).

## Acceptance criteria

- Tests: a railed planet is where the closed form says at steps 0, 1, 7200 and 1e6, bit for bit
  against the public function; a ship orbiting a railed planet's star for 60 s stays within the
  existing drift bounds; determinism and replay with rails; a world with a ship removed steps on
  bit-identically for every other body (compare against the full world for 2000 steps, as
  `web/test/cycler.test.ts` "taking a probe away" does); a ship added at step n follows exactly
  the path of the same ship present from a snapshot at n; removing a ship mid-burn drops its burn.
- `fixtures/cycler/golden.json` `setup.planetsAtStep0` (position, velocity, `w`) matches a world
  built from `constants.star` and `constants.planets`, to a stated tolerance (trig is involved).
- Benchmark: a step with three railed planets and ten ships costs no more than the same with three
  integrated planets (state both).
- `scripts/ci.sh` passes.
