---
id: 0010
title: Show any body's future path without planning a burn
owner: sonnet/slingbase-0010 (coordinator t1c)
depends-on: 0009
model: sonnet
branch: task/0010-body-futures
---

# 0010 — Future paths for any body

## Goal

Eli (2026-12-14): "should be able to see the current future orbit of any body
without having to plan a burn." Planning a transfer means knowing where the
target will be.

## Scope

- Selecting any body (planet, moon, ship, asteroid) shows its coasting future
  path as a faint dotted line in the burn-preview style but visibly quieter, in
  the current reference frame. Planets/moons use `Ephemeris`; a ship uses the
  existing preview machinery with no impulse; asteroids are massless, so they
  can use the ship path.
- A small toggle (minimal chrome, ≥ 44 pt touch target) shows every planet's
  and ship's future path at once (not asteroids).
- **Target** (owner-may-flip default): while a ship is selected, tapping a
  non-ship body (planet, moon or asteroid) makes it that ship's target instead
  of changing the selection; the ship stays selected and any burn in progress
  is kept. Tapping another ship selects that ship as today; tapping empty
  space clears selection and target. The target's coasting path (and a small
  target mark) stays visible while the ship is aimed, so an intercept can be
  read by eye.
- Respect the existing preview/ephemeris frame budget; never hitch the frame.

## Acceptance criteria

- Tests: selecting a planet shows a path matching its true future positions
  (re-expressed in a planet frame); selecting a ship shows its no-burn path;
  toggling show-all draws one path per planet/ship; deselecting hides it.
- Interaction test: select a ship, tap a moon (and separately an asteroid),
  then aim a burn: the ship stays selected, the burn preview and the target's
  coasting path are both drawn; tapping empty space clears both.
- No frame-time regression at 16× (FrameStats).
- scripts/ci.sh passes; simulator screenshot.

## Dependencies

0009 (the body set changes there).
