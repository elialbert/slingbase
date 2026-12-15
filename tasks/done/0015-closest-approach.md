---
id: 0015
title: Closest-approach readout and marker on the burn preview
owner: eli-desktop/t1c (coordinator t1c)
depends-on: 0010
model: sonnet
branch: task/0015-closest-approach
---

# 0015 — Closest approach

## Goal

Make close flybys aimable (Eli, 2026-12-14): show how close the previewed path
passes a body, instead of eyeballing it.

## Scope

- For each massive body the preview passes inside its pull zone (Hill radius,
  0012 convention) or within 10 body radii, find the closest-approach point
  (periapsis for that encounter) and mark it on the path with a small tick.
- A short label at the first (or targeted, from 0010) encounter: "Tide · 2.3
  radii" (minimal type, fades with zoom). Updates live while dragging without
  hitching the frame.
- Also on a selected ship's coasting path (0010).

## Acceptance criteria

- Tests: the reported closest distance matches a brute-force scan of the
  predicted samples (refined between samples), the label picks the right body,
  and no marker appears for bodies the path doesn't approach.
- No frame-time regression while dragging (FrameStats).
- scripts/ci.sh passes; simulator screenshot.

## Dependencies

0010 (target and coasting paths); 0012 for pull zones if merged first,
otherwise compute r_H locally with the same convention.
