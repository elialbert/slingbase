---
id: 0002
title: SlingCore simulation engine
owner: claude-opus (worker slingbase-0002)
depends-on: 0001
model: opus
branch: task/0002-simulation-engine
---

# 0002 — Simulation engine

## Goal

The authoritative, deterministic 2D gravity engine in `SlingCore`, fully
unit-tested. No rendering work in this ticket. See docs/vision.md §3 and §10
and the architecture rules in AGENTS.md.

## Scope

- **Bodies**: id (stable, ordered), position, velocity (`Vec2`, Double),
  mass, radius. Two kinds: **massive bodies** (star, planets, moons) that
  attract and are attracted by each other, and **massless spacecraft** that
  feel gravity but exert none. Optional `pinned` for a fixed star is fine.
- **World state**: a value type holding bodies in a fixed order, the step
  index, and the configuration (G, dt, softening if any). Cheap to copy
  (it is the snapshot).
- **Integrator**: fixed `dt`, kick-drift-kick leapfrog (velocity Verlet).
  Accelerations summed in a fixed body order. Optional small softening
  length, documented.
- **Inputs**: `Impulse(shipID, deltaV, atStep)`. An input log applied at
  exact step boundaries (between the closing kick of step n and the opening
  kick of n+1, documented). Inputs for unknown ids or steps in the past are
  rejected with an error, not ignored silently.
- **Advance**: `advance(steps:)` and `advance(to step:)`.
- **Events**: collisions (a ship or body within the sum of radii of a massive
  body) and close encounters (configurable threshold) reported per step as
  values. Collision policy for now: the ship is marked crashed and stops
  moving with the body it hit (keep it simple and documented); massive-massive
  collisions are reported only.
- **Snapshots and replay**: snapshot = state copy; `replay(from: snapshot,
  inputs:, to: step)` reproduces a run exactly.
- **Prediction**: `predict(from: state, extraInputs:, steps:, sampleEvery:)`
  returns sampled positions for chosen ids (plus events), running the same
  step function on a copy. It must not mutate the source state.
- **Scenario helpers**: build a body in a circular orbit around another
  (given radius, direction); used by tests now and by 0003's demo system.
- Keep it `Sendable`, allocation-light in the step (no per-step arrays
  created when avoidable), and fast enough to predict ~10k steps of a few
  ships against ~10 massive bodies in well under a frame budget on a phone
  (add a simple benchmark test that just logs timing; don't gate on it).

## Acceptance criteria / tests

- **Bit-identical replay**: run with a sequence of impulses, snapshot midway,
  replay from the snapshot with the remaining inputs; positions and
  velocities are `==` (exact, not approximate) at the end.
- **Run twice**: the same scenario run twice gives exact equality.
- **Circular orbit**: relative energy drift and angular-momentum drift stay
  under stated bounds over 100+ orbits at the default dt; the orbit radius
  stays within a stated tolerance.
- **Elliptical orbit** (e ≈ 0.5–0.7): energy drift bounded (no secular
  growth: compare drift at 10 vs 100 orbits), period matches Kepler within
  tolerance.
- **Escape**: a ship given more than escape velocity leaves and its distance
  keeps growing; one given less stays bound.
- **Prediction equals committed run**: predict with an impulse, then apply the
  same impulse to the real world and advance; sampled positions are exactly
  equal.
- **Prediction doesn't mutate** the source state.
- **Collision**: a ship aimed at a planet reports a collision at the right
  step; close-encounter event fires on a flyby.
- Massless ships don't perturb massive bodies (exact equality with/without ships).

## Dependencies

0001 (package exists). Blocks 0003, 0005.
