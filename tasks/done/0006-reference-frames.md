---
id: 0006
title: Reference frames and follow camera
owner: mini/slingbase-0006 (worker, coordinator eli-desktop/t1c)
depends-on: 0004
model: opus
branch: task/0006-reference-frames
---

# 0006 — Reference frames and follow camera

## Goal

Vision §4 "Reference frames" and "Navigation": pick any object as the frame
of reference, lock the camera to moving objects, and make switching feel
seamless (§5 "Smooth transitions between reference frames and zoom levels").

## Scope

- **Frames**: star-centred (default), planet-centred, ship-centred, and free
  camera. In a body-centred frame that body stays fixed on screen and
  everything else moves relative to it, **including trails and predicted
  paths**, which are re-expressed in the chosen frame (store trail samples in
  world coordinates with their step, transform at draw time; or keep
  per-frame trails, whichever is cheaper and correct, documented).
- **Choosing a frame**: a natural gesture on the selected object (e.g.
  double-tap to make it the frame, double-tap empty space to return to the
  star, pan to break into free camera). Note the choice as owner-may-flip.
- **Follow camera**: locking onto a moving object keeps it centred with no
  jitter (use the interpolated render state, not raw steps).
- **Transitions**: animate frame and zoom changes (ease, ~0.5–0.8 s),
  blending between the old and new frame origins so nothing jumps; zooming to
  a sensible level for the new frame (a moon's frame zooms closer than the
  star's).
- Prediction (0004) keeps working in every frame.
- Camera/frame logic stays in the app; SlingCore is unchanged unless a
  pure-math helper belongs there.

## Acceptance criteria

- In a planet frame the planet is fixed and its moon circles it; trails in
  that frame show the familiar epicycle-free loops.
- In a ship frame, following the ship through a flyby is smooth and
  compelling (the coordinator checks on the phone).
- Switching frames mid-motion never jumps or flashes.
- Free camera still pans and zooms as in 0003.

## Test plan

- Unit tests: frame transforms (a body is at the origin in its own frame;
  round trips), transition blending endpoints, trail re-expression.
- Simulator screenshots in planet and ship frames.

## Dependencies

0004 (and so 0003, 0005).
