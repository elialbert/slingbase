---
id: 0013
title: Finite constant-thrust burns with an acceleration cap
owner: mini/slingbase-0013 (opus worker)
depends-on: 0009
model: opus
branch: task/0013-finite-burns
---

# 0013 — Finite burns

## Goal

Eli (2026-12-14): "i would also love to see a default burn that lasted evenly
for some time and a fairly high like 20g limit." Today a burn is an
instantaneous impulse. Make the default burn a constant-acceleration thrust
that lasts long enough to watch.

## Scale note (owner-may-flip)

At the game's time compression a physically true 20 g burn finishes in a tiny
fraction of a frame, so the cap is set in game units for feel: a typical
transfer-sized burn lasts ≈ 0.5–2 game seconds at 1×. Name the constant
`ThrustTuning.maxAcceleration` (comment: "the ship's 20 g"); state the chosen
value and typical durations in the report.

## Scope

- **SlingCore**: a burn input = (ship, start step, direction, Δv). The engine
  applies `a = maxAcceleration` along `direction` each step until the Δv is
  delivered (last step partial, so total Δv is exact). Owner-may-flip default:
  the direction is fixed in inertial space for the burn. Deterministic, part of
  the input timeline: rewind, undo and replay reproduce it bit-exactly,
  including undo/rewind mid-burn. A crash ends the burn. Keep the instant
  impulse available as an engine option (tests and future use); the app uses
  finite burns by default.
- **Gesture**: the drag still sets direction and Δv exactly as today (both
  thrust styles). Committing schedules the burn.
- **Preview**: integrates the burn, so the predicted path shows the curved
  thrusting arc (visibly distinct, e.g. brighter) then the coast. Markers,
  validity and commit behave as before.
- **Rendering**: a subtle exhaust/glow on a ship while it is burning (minimal,
  robot-theme friendly). Overlap policy (owner-may-flip): a ship may
  have at most one burn pending or active. A commit for a ship whose pending
  or active burn hasn't ended is rejected at commit time (the gesture shows it
  as invalid, as with other invalid commits), judged against the timeline
  (committed inputs), not only the live World, so repeated releases while
  paused or during the preview lead can't overlap. The preview therefore
  starts from the ship's state at the end of its last committed burn.
- Burns that span a reference-frame switch, a speed change or a pause behave
  correctly.

## Acceptance criteria

- Engine tests: delivered Δv equals requested (to 1e-9 relative), acceleration
  never exceeds the cap, burn duration = Δv / cap (rounded to steps), exact
  replay after rewind/undo mid-burn, crash mid-burn ends it.
- Preview test: the drawn preview matches the committed trajectory, burn arc
  included.
- Tests: pending/pending and pending/active overlap are rejected; preview start
  step equals the committed start step (preview/commit equality).
- A test shows a long burn near a massive body curves differently from the
  instant impulse of the same Δv (finite burns are real, not cosmetic).
- scripts/ci.sh passes; simulator screenshot mid-burn.

## Dependencies

0009 (system scale changes there).
