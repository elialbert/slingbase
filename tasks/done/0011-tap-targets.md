---
id: 0011
title: Larger tap targets on the time controls
owner: eli-desktop/t1c (coordinator t1c)
depends-on: 0008
model: sonnet
branch: task/0011-tap-targets
---

# 0011 — Tap targets

## Goal

Eli (2026-12-14): "the tap targets on the menu are too small, esp the minus
sign."

## Scope

- Every control in `TimeControlsView` and the thrust-style toggle gets at
  least a 44×44 pt hit area (Apple HIG), with enough spacing that adjacent
  buttons (speed −/+ especially) can't be mis-hit. The visible glyphs can
  stay small and minimal; grow the hit area (contentShape/padding).
- Keep VoiceOver labels and existing behaviour.

## Acceptance criteria

- A test (or ViewInspector-free geometry check) asserts each control's hit
  frame is ≥ 44×44 pt and hit frames don't overlap.
- scripts/ci.sh passes; simulator screenshot.

## Dependencies

None beyond main.
