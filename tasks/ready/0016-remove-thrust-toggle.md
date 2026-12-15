---
id: 0016
title: Remove the thrust-style toggle; slingshot is the only gesture
owner: eli-desktop/t1c (coordinator t1c)
depends-on: 0012
model: sonnet
branch: task/0016-remove-thrust-toggle
---

# 0016 — Remove the thrust-style toggle

## Goal
Eli 2026-12-15: "i definitely think slingshot is better … remove the toggle".
Slingshot (pull back from the ship; it thrusts the opposite way) becomes the
only thrust gesture.

## Scope
- Delete `ThrustStyleToggle` and its placement in the scene/overlay; the
  futures toggle keeps a sensible bottom-leading position (≥ 44 pt hit frame,
  no overlap with time controls).
- Remove the `.direct` style and the `ThrustStyle` switch from the gesture
  path if nothing else needs it; keep the slingshot mapping bit-identical
  (same Δv for the same drag). Remove the hint/VoiceOver text for the toggle;
  the ship's own accessibility hint describes the slingshot gesture.
- Remove or update tests that cover the direct style or the toggle's hit frame;
  keep slingshot mapping tests.
- Update docs that describe the toggle (docs/vision.md, docs/web-prototype-handoff.md
  interaction section) in one line each.

## Acceptance
- No thrust-style toggle on screen; slingshot drags produce the same burns as before.
- scripts/ci.sh passes.

## Out of scope
Any other gesture or UI change.
