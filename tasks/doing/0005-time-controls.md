---
id: 0005
title: Time controls, rewind and undo
owner: claude-sonnet (coordinator t1c)
depends-on: 0002
model: sonnet
branch: task/0005-time-controls
---

# 0005 — Time controls

## Goal

Pause, resume, faster, slower, rewind and undo (vision §4 "Time
manipulation", §10 "Rewind"), built on SlingCore snapshots and input replay.

## Scope

- **Timeline model** (in the app, or a small non-engine module; not inside
  SlingCore's step): holds the input log and periodic snapshots (e.g. every N
  steps, bounded memory with thinning of old ones). Rewind to step k =
  restore the nearest snapshot ≤ k and replay inputs to k. Rewind past the
  oldest kept snapshot is refused gracefully.
- **Speed**: a small set of rates (e.g. ¼×, ½×, 1×, 2×, 4×, 8×, 16×) mapped
  to steps per second; high rates keep the per-frame step cap so the UI stays
  smooth. Pause stops stepping; the renderer still draws.
- **Undo**: removes the last committed input and re-simulates from the
  snapshot before it to the current step (the alternative future replaces the
  old one). Redo is not required.
- **Rewind gesture/control**: a press-and-hold rewind button that scrubs back
  smoothly, or a minimal scrubber. Keep it simple; note the choice.
- **UI**: minimal, translucent controls at one edge, SF Symbols, labelled for
  VoiceOver. Hides when idle; reappears on touch. No numbers beyond the
  current speed.
- If 0003 has not merged yet, build the timeline and its tests first and wire
  the UI into whatever scene exists on main; coordinate via the report.

## Acceptance criteria

- Pause/resume/speed changes are immediate and smooth.
- Rewinding then playing forward with the same inputs reproduces the original
  states exactly.
- Undo of an impulse yields the same states as a run that never had it.
- Memory stays bounded over a long session (snapshot thinning).

## Test plan

- Unit tests for the timeline: rewind-replay exactness, undo equivalence,
  snapshot thinning bounds, rewind-beyond-history refusal, speed mapping.
- Simulator screenshot of the controls.

## Dependencies

0002. Blocks 0004. Can run beside 0003.
