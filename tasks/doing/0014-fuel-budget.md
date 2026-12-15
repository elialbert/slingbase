---
id: 0014
title: Per-ship delta-v budget and fuel gauge
owner: eli-desktop/t1c (coordinator t1c)
depends-on: 0013
model: sonnet
branch: task/0014-fuel-budget
---

# 0014 — Fuel (delta-v budget)

## Goal

Give burns a cost, so slingshots matter (Eli, 2026-12-14: yes). Vision §9
Phase 2: "visualizing velocity and available energy".

## Scope

- Each ship has a Δv budget (owner-may-flip default: enough for about three
  inner-to-Atlas transfers; state the number). Burns spend it. Owner-may-flip: the budget is
  reserved in full at commit time (so queued burns see the reduced remainder
  and the gauge never over-promises); a burn ended early by a crash refunds
  nothing. Ownership: the resource rule lives above SlingCore (per AGENTS.md),
  in the app/timeline layer, as a pure function of the committed input log
  (remaining = budget minus the sum of committed burns' Δv), so it needs no
  extra snapshot state: rewind, undo and abandoning a future recompute it
  exactly. A burn can't
  ask for more than what's left (the drag clamps, and the preview shows the
  clamp). Deterministic, derived from the input log as above.
- A minimal gauge: on the selected ship (thin arc or bar near it, or in the
  existing minimal chrome) showing remaining Δv, and while aiming, how much
  this burn will spend. No dashboard.
- No refuelling yet.

## Acceptance criteria

- Tests: pending reservations, mid-burn rewind/undo, abandoning a future, spending, clamping, rewind/undo restore, and a ship with zero Δv
  can't burn (the gesture shows that clearly).
- scripts/ci.sh passes; simulator screenshot.

## Dependencies

0013.
