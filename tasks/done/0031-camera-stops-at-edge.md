---
id: 0031
title: The active camera stops at the system's edge: a road that leaves isn't followed out
owner: slingbase-0031 worker (sonnet) (coordinator t18f)
depends-on: 0025
model: sonnet
branch: task/0031-camera-stops-at-edge
---

# 0031: Don't zoom out past the system

Eli (2026-12-24, on the phone): "i think the auto zoom out goes too far. if a path takes a ship
out of system you can infer that without zooming out all the way."

Today the active camera (0024/0025, `CyclerFraming`, fed by `CyclerScene.subject` and its
`add(_ road:to:)`) fits the whole road of what is aimed, picked or just launched. A road that
escapes runs out to `system.lost` (1.4 × `extent`) and beyond in the preview, so the view pulls
back until the system is small in the middle of the screen. A road that runs off the edge of the
view already says "this one leaves".

## What to do

- The box the camera is asked to hold never reaches beyond a circle round the star of radius
  `system.extent` × a small factor (start at 1.06; one number in `CyclerFraming.Tuning`). Road
  points outside it are left out of the box (clamp the box to the circle's box; don't add the
  far points). So the widest the active camera ever goes is about the opening view of the whole
  system, and a leaving road is seen running off the edge.
- The same for the thing itself: a picked probe or seed that is already outside the circle is
  held at the circle's edge (the view stays on the system, the probe is off screen or at the
  edge until it is lost). Say in the report if that feels wrong in the simulator and what you
  did instead.
- Roads inside the system frame exactly as before: no change to fitting, margins, eases, dwell,
  coming home. A road that goes out and comes back in (a long ellipse past the edge) is framed
  by its parts inside the circle.
- Generated systems (0027) have their own `extent`: use the game's system, not a constant.
- The road itself is drawn as before, all of it: only the camera's box changes.
- If 0029 has merged (the builder's road ends framed on its planet), keep that working: planets
  are inside the circle, so it should need nothing.

## Acceptance

- Tests (beside 0024/0025's in the app tests): an escaping launch's subject box stays inside the
  circle and the fitted camera's scale is no smaller than the one that fits the circle; a road
  wholly inside gives the same box as before (existing tests pass untouched); an ellipse that
  leaves and returns; a picked probe beyond the edge; a generated system with a different extent;
  portrait and landscape.
- In the simulator: fling a probe out of the system at full pull, in classic and in one generated
  system (`-SBSeed`), portrait and landscape. The view widens to about the whole system and no
  further, and comes home as before. Screenshots `.task-shot-*.png` (not committed) at the widest
  moment of each.
- 0023/0024/0025's tests pass; `scripts/ci.sh` passes.
- Report: the factor chosen, Owner-may-flip, what to try on the phone.
