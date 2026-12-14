---
id: 0003
title: Solar system renderer and camera
owner: claude-opus (worker slingbase-0003)
depends-on: 0002
model: opus
branch: task/0003-renderer-camera
---

# 0003 — Renderer and camera

## Goal

The app opens straight into a beautiful, moving solar system driven by
SlingCore (vision §5, §9 Phase 1, §10 Rendering). Pan, zoom, select.

## Scope

- **Demo system** (constants in one file): a central star, 3–5 planets on
  roughly circular orbits at varied radii, one planet with a moon, and one or
  two spacecraft in orbit. Tuned so motion is visible within seconds and a
  full inner orbit takes tens of seconds at 1x.
- **Sim driver**: a fixed-step clock that advances SlingCore by whole steps
  from the display link's elapsed time (accumulator), with a cap on catch-up
  steps per frame (backgrounding / relaunch must not explode). Renders by
  **interpolating** between the previous and current step states.
  Rendering rate and sim rate are independent.
- **Look**: dark, restrained background; the star with a soft glow; planets
  as lit spheres (lit from the star's direction, shading rotates as they
  orbit) with a thin atmospheric halo; spacecraft as small, precise markers
  (not cartoon ships); a luminous, fading **past trail** per object
  (bounded length, ring buffer, no per-frame allocation churn); a subtle
  starfield with parallax relative to camera pan/zoom. Keep shaders or
  textures generated in code or as small checked-in assets.
- **Camera**: world-to-screen transform owned by the app (not SpriteKit
  physics). Drag on empty space pans; pinch zooms around the pinch centre,
  over a wide range (whole system to a single moon); sizes of markers and
  trail widths stay legible across zoom (screen-space minimums).
- **Selection**: tap an object to select it (generous hit radius in screen
  space); selected object gets a quiet highlight; tap empty space clears it.
  Expose the selection for 0004/0006.
- **Chrome**: none beyond what's needed. No HUD numbers.

## Acceptance criteria

- Cold launch shows the system already moving.
- Smooth on device: no dropped frames at 60 fps in a normal view (the
  coordinator checks on the phone; add a DEBUG-only frame-time overlay or
  log to make that easy).
- Backgrounding for minutes and returning doesn't freeze or jump wildly.
- Pan, pinch and tap-select work; trails fade; past trail is visually
  distinct from anything predicted later.

## Test plan

- Unit tests (SlingbaseTests) for the camera transform (screen↔world round
  trip, zoom around a point keeps that point fixed), interpolation
  (alpha 0/1 returns the step states), hit-testing, and the catch-up cap.
- Simulator screenshots at whole-system zoom and close-up on the moon;
  paths in the report.

## Dependencies

0002. Blocks 0004. Can run beside 0005.
