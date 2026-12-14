---
id: 0008
title: Rewind and trail polish (parked review findings)
owner: eli-desktop/t1c (coordinator t1c)
depends-on: 0006
model: sonnet
branch: task/0008-rewind-trail-polish
---

# 0008 — Rewind and trail polish

## Goal

Fix the visible rough edges Codex parked during Phase 1 reviews, so rewind
and trails look as smooth as forward play.

## Scope

- **Rewind scrubbing collapses interpolation** (`SimClock.swift`, ~line 128):
  while rewind is held, bodies step without between-step interpolation.
  Make rewind draw interpolated like forward play (previous/current positions
  and alpha stay meaningful while scrubbing backwards).
- **Undo while rewind is held keeps stale trails** (`TrailRecorder.swift`,
  ~line 45): undo during a rewind hold must clear/trim trails the same way a
  plain undo does.
- **Trail samples are chords between display frames** (`TrailRecorder.swift`,
  ~line 62): sample trails at fixed sim steps (the step-tagged world states),
  not at the display-frame chord, so trails are identical at any frame rate
  and speed. Keep the 96-sample ring and no per-frame allocation.
- Put the test-only hooks in `PredictionRenderer.swift` (~line 54) under
  `#if DEBUG`.
- Add a test for a frame transition (0006) while bodies move and while
  rewinding/undoing mid-transition: no jump at either end.

## Acceptance criteria

- Holding rewind (fixed 4× rewind rate, `SimClock.swift`) draws interpolated
  positions: a test drives fractional-step rewind frames and asserts drawn
  positions lie strictly between consecutive step states (alpha respected),
  at selected forward speeds 1× and 16×.
- Trails are bit-identical for the same steps whether played at 60 Hz, 120 Hz
  or 16× (test).
- Undo during a rewind hold leaves no stale trail segment (test).
- scripts/ci.sh passes.

## Test plan

- Unit tests for each item above. Simulator screenshot mid-rewind.

## Dependencies

0006.
