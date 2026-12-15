---
id: 0009
title: Demo system v2 (smaller planets, eccentric planets, resonant pair, far asteroid belt)
owner: mini/slingbase-0009 (worker, coordinator eli-desktop/t1c)
depends-on: 0008
model: opus
branch: task/0009-system-v2
---

# 0009 — Demo system v2

## Goal

Make flybys readable and the system richer (Eli, 2026-12-14). In Phase 1 only
Atlas bends a path visibly: the small planets' Hill radii are about their own
radius (Ember's is smaller), so a ship crashes before it gets a real bend.

## Scope

- **Scale**: shrink every planet's and moon's *collision* radius 3–5×, keeping
  a minimum on-screen draw size (so they stay visible and tappable when zoomed
  out; hit-testing uses the larger of drawn and collision size). Give the
  smallest planets (Ember at least) extra mass so each Hill radius is several
  times its radius. Put the chosen numbers and the resulting Hill radii in a
  comment table in `DemoSystem.swift`
  (convention r_H ≈ r(m/3M)^(1/3) at the orbit radius; 0012 uses the same).
- **More planets on elliptical orbits**: add 2–3 planets with visibly
  eccentric orbits (e ≈ 0.1–0.3), including a **Neptune–Pluto pair**: an outer
  giant and a small body in a 3:2 mean-motion resonance whose eccentric orbit
  crosses the giant's yet never meets it, because the resonance keeps them
  apart (as Pluto and Neptune do). The small body is sometimes closer to the
  star than the giant.
- **Asteroid belt far out from the star** (Kuiper-like, around or beyond the
  resonant pair): about 150–300 small bodies. Owner-may-flip default: they
  are massless (they feel gravity, exert none), have no trails, and ships pass
  through them (no collisions yet; later they become resource or docking
  targets). If the engine needs a new body kind for this, add it in SlingCore
  with tests. Keep it deterministic.
- Rebalance the existing ships' starting orbits and the "whole system" camera
  framing for the bigger system. Prediction horizon may grow if needed to
  reach the outer bodies (note it).
- Performance: 120 fps on iPhone at 16× with the belt (FrameStats); rewind
  snapshots and trail storage stay bounded (state the memory cost).

## Acceptance criteria

- Long-run stability test: 20 000 game seconds headless, measured explicitly
  (the engine's encounter events only cover ships): no two massive bodies
  ever come within 3 Hill radii (r_H ≈ a(m/3M)^(1/3), periapsis-based for
  eccentric orbits) of the larger one; every planet's osculating semi-major
  axis drifts < 2 % (not the radial distance: orbits are eccentric now).
- Resonance is real, not luck: the resonant angle
  φ = 3λ_small − 2λ_giant − ϖ_small librates about 180° with bounded
  amplitude (< 90°) over the whole run; the small body is at some times
  closer to the star than the giant (radial order reverses); and the pair's
  minimum separation stays ≥ 5 giant Hill radii.
- A test shows a ship flyby past a small planet (e.g. Tide) at a few radii
  bends the ship's path by a clearly visible angle (state the angle; aim
  ≥ 15°) without crashing.
- Asteroids move along their orbits and survive rewind/undo exactly
  (determinism test).
- Existing tests pass (update ones that hard-code old radii/orbits).
- scripts/ci.sh passes; simulator screenshot of the whole system and of a
  flyby preview.

## Dependencies

0008 (merged).
