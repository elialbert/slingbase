---
id: 0024
title: Active camera: the view follows the paths, so the hand is free
owner: slingbase-0024 worker (opus) (coordinator t18f)
depends-on: 0022
model: opus
branch: task/0024-active-camera
---

# 0024: Active camera

Eli on the phone (2026-12-24): "figure out a way to make iphone viewing more intuitive. i think the
zoom has to follow the paths itself, like a more active camera. bc otherwise im constantly zooming
and panning while a ship is selected which ends up launching when i don't want to."

Why it happens: with a probe (or Tide) picked, one finger anywhere is a pull (a nudge, a gate turn,
a launch), by design, so that the thumb needn't cover the thing. So the camera can only be moved
with two fingers, and a one-finger pan to see where a path goes fires the engine or launches. On a
phone the path of a picked probe is nearly always bigger than the screen or off it.

## Goal

While something is picked or being aimed, the camera frames what matters by itself, well enough
that Eli rarely needs to touch it. And a hand that does reach for the camera never launches or
nudges by accident.

## The camera (defaults; the worker tunes by eye, and lists what was flipped)

A small pure type decides what the camera wants each frame (testable without SpriteKit); the scene
eases toward it through the existing `FrameCamera`. Nothing made per frame.

- **What to frame.** The "subject" is a set of world points, each with its time:
  - a probe picked: the probe, its drawn road (the same samples `CyclerRoad` draws, as far as they
    are drawn), and where the road ends or meets something (Tide, the body it will pass, a relay or
    gate on it);
  - a pull in progress from Tide: Tide and the previewed road of the launch;
  - a nudge or gate turn in progress: the road as it would be;
  - a seed in flight (it stays picked): as a probe;
  - Tide or a station picked with no pull: itself and what it serves (a gate: the road through it),
    but don't zoom in closer than the view already is;
  - nothing picked: nothing. The camera stays where it is (as now).
- **Fit.** The view that holds the subject with a margin, inside the safe area and **clear of the
  pill** (the pill covers the bottom; the subject's box sits above it), in portrait and landscape.
  Within the scene's zoom limits. Don't zoom in past a floor that keeps the picked thing's
  neighbourhood readable (a short road mustn't fill the screen).
- **Calm.** It must feel like a held camera, not a nervous one:
  - a dead band: no move while the subject sits inside an inner box of the view and isn't much
    smaller than it (say under ~45% of it); when it leaves, ease to a fresh fit (critically damped
    or eased, ~0.6 to 0.9 s, interruptible; never a jump);
  - the road shortens as the probe flies it and wobbles with each step: the fit follows the slow
    trend, not the frame-to-frame change;
  - **while a finger is pulling:** the camera only ever widens, slowly, and keeps the thing being
    pulled from sliding under the finger (zoom about it). The pull must mean the same thing
    whatever the camera does under it: same finger travel, same launch or nudge. Test this. When
    the finger lifts, ease to the fit of the result.
  - when the pick ends (lapse, let go, retired, lost): stay put. Don't snap back to the star.
- **By hand still wins.** A pinch or a pan by the player takes the camera: the active camera lets
  go until the pick changes or the next pull begins (then it takes over again, easing from where
  the player left it). Double tap to follow a body keeps working; decide how following and framing
  combine (suggested: a followed body is the frame of reference, and the fit is done in it) and say.
- **Reduce Motion:** shorter, gentler eases (or cuts with a cross-fade if that is the house way).

## The hand

The gesture grammar stays (one finger pulls while something is picked; two fingers are the
camera). Make the two-finger path safe, and check these with tests on `CyclerFingers` + scene:

- a pull that a second finger turns into a pinch never launches, nudges, turns a gate, or leaves
  the engine flame, sound or haptic of one; and nothing fires when the fingers lift in any order;
- after a pinch, a finger left on the glass does nothing until all are up (as now), and the next
  touch within a short moment (~0.25 s) of a pinch ending is not a pull (the hand is still
  settling);
- a pull shorter than the existing minimum does nothing (check it is so for launch, nudge and turn).

If, having built it, you think one finger on empty space should pan when the pick is far off
screen, or some other change to the grammar is needed, don't make it: put it in the report as a
question for Eli with your reasoning.

## Not here

- No new buttons or chrome (no "recenter" button) unless nothing else works; if so, say why.
- No change to rules, preview maths, sound. 0023 (a bug pass over the port) runs in parallel and
  may make small fixes in `CyclerScene.swift` / `CyclerFingers.swift`; merge main before pushing.

## Acceptance

- Pick a probe whose road leaves the screen: within a second the whole road (to where it is drawn)
  is in view above the pill, and stays in view as it flies, without the view twitching.
- Pull from Tide to the longest launch: the previewed road stays in view as the pull grows; the
  point under the finger doesn't run away; releasing launches exactly what was previewed.
- Nudge a probe so its road grows well past the screen: same.
- Pinch or pan by hand while picked: the camera obeys and stays where it was put until the pick
  changes or a new pull begins. No launch, nudge or turn came of it.
- Nothing picked: the camera never moves by itself.
- Unit tests for the framing type (fit, pill and safe-area insets, portrait and landscape, dead
  band, widen-only while pulling, by-hand override, zoom limits) and for the hand cases above.
- Simulator screenshots (`.task-shot-*.png`, not committed): a long road framed in portrait and in
  landscape; mid-pull at full power; after a by-hand pinch.
- 120 fps is kept: the fit costs a pass over points the road already has; no allocation per frame.
- `scripts/ci.sh` passes; VoiceOver behaviour unchanged.
- The report lists every tuned number (margins, dead band, ease times, zoom floor, settle time)
  under Owner-may-flip, and what Eli should try on the phone.
