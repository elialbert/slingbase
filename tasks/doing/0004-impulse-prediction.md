---
id: 0004
title: Impulse gesture with live trajectory prediction
owner: slingbase-0004 (worker, coordinator eli-desktop/t1c)
depends-on: 0003, 0005
model: opus
branch: task/0004-impulse-prediction
---

# 0004 — Impulse gesture and live prediction

## Goal

The core interaction (vision §4 "Impulse gesture", §10 "Prediction"): select
a ship, drag a thrust vector, watch the predicted trajectory update under the
finger, release to commit with a haptic. The committed path matches the
preview exactly.

## Scope

- With a ship selected, a drag starting on or near it defines a Δv vector
  (length mapped to Δv with a documented, tunable curve; cap at a max).
- **Two gesture variants behind a toggle** (a small unobtrusive switch, or a
  DEBUG setting): **direct** (drag in the thrust direction) and
  **slingshot** (pull back, thrust is opposite). Default to whichever feels
  better on the phone; note your pick in the report as owner-may-flip.
- **Live prediction** while dragging: SlingCore `predict` from a cloned
  current state with the candidate impulse, drawn as a predicted path that is
  clearly distinct from the past trail (e.g. dashed or thinner, different
  tint, fading with time-ahead). Recompute at most once per frame, cancel or
  drop stale work, keep the main thread responsive; cap the horizon and
  sampling density (constants, documented). Show close encounters /
  collisions on the predicted path with a quiet marker.
- The world keeps running while dragging unless paused (0005); the
  prediction must stay anchored to the impulse's real application step.
  Simplest correct approach: the impulse applies at the step when the finger
  lifts, and the preview is recomputed from the current step each frame.
- **Commit** on release: push an `Impulse` into the engine's input log
  (so 0005's undo/rewind covers it) and play a light haptic. Zero-length or
  cancelled drags commit nothing.
- When paused, dragging still previews and commits.

## Acceptance criteria

- Preview follows the finger with no visible lag on device.
- **Committed equals preview**: a test drives a preview and a commit at the
  same step and checks the subsequent real positions equal the predicted
  samples exactly.
- Both gesture variants work; the toggle switches them.
- Undo (0005) removes a committed impulse.

## Test plan

- Unit tests: drag-to-Δv mapping for both variants (including cap and zero),
  the preview/commit equality test above, stale-prediction cancellation.
- Simulator screenshots mid-drag for both variants.

## Dependencies

0003 (scene, selection) and 0005 (input log / time controls). Blocks 0006.
