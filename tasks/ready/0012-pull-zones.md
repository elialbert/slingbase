---
id: 0012
title: Faint pull-zone circles around massive bodies
owner: slingbase-0012
depends-on: 0009
model: sonnet
branch: task/0012-pull-zones
---

# 0012 — Pull zones

## Goal

Show where a flyby is worth aiming: a faint circle at each planet's and moon's
Hill radius (its "pull zone", where its gravity beats the star's).

## Scope

- Compute the Hill radius from the live state (a·(m/3M)^(1/3), using the
  body's current distance to its primary; the moon's primary is its planet).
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
