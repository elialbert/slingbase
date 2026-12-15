---
id: 0012
title: Faint pull-zone circles around massive bodies
owner: eli-desktop/slingbase-0012 (worker)
depends-on: 0009
model: sonnet
branch: task/0012-pull-zones
---

# 0012 — Pull zones

## Goal

Show where a flyby is worth aiming: a faint circle at each planet's and moon's
Hill radius (its "pull zone": inside it the body's own gravity dominates over
the primary's tidal pull, so paths bend strongly).

## Scope

- Compute an instantaneous Hill radius from the live state,
  r_H ≈ r(m/3M)^(1/3) with r the body's current distance to its primary
  (the moon's primary is its planet), the same convention as the 0009 table.
  It breathes slightly on eccentric orbits; that's fine (it is a display aid,
  not the periapsis-based stability scale 0009 tests with).
- Draw a very faint circle (understated, matches the visual direction) that
  follows the body in every reference frame. Shown on the selected body and
  while aiming a burn near a body; owner-may-flip toggle to show all.
- Fade with zoom so the whole-system view isn't cluttered.

## Acceptance criteria

- Tests for the Hill radius values against the 0009 table and that circles
  track their body in a planet frame.
- scripts/ci.sh passes; simulator screenshot.

## Dependencies

0009.
