---
id: 0025
title: Active camera comes back: the view closes in again when the reason to be wide is gone
owner: slingbase-0025 worker (opus) (coordinator t18f)
depends-on: 0024
model: opus
branch: task/0025-camera-comes-back
---

# 0025: The active camera comes back

Eli on the phone (2026-12-24, TestFlight 202612241241, the day 0024 landed): "it has to zoom back
in again too. otherwise it's a one way trip."

0024's camera widens to hold a road and then stays wide. Reading `CyclerFraming.swift`, every way
out is one-way:

- a pick ends (lapse, ✕, retired, lost, delivered): "stay put";
- a launch with nothing left in hand: the thrown road is fitted once ("last look"), then it stays;
- a pull that is called off or too short: the view it widened to stays;
- Tide or a station in hand: `mayCloseIn` is false, so it never comes nearer than it is;
- a probe in hand: it closes in only when the view is wider than the fit by more than 1/0.45, so a
  road that has shrunk to half the screen is left small.

So after one long launch the player is far out and has to pinch back, every time.

## Goal

The camera goes out for a reason and comes back when the reason is gone, without the player
touching it. It should feel like breathing, not like pumping: no out-in-out when the next thing
happens straight away.

## Design (defaults; tune by eye and list what you flipped)

- **Home.** The view the player last chose: the opening view, or wherever a pinch, pan or
  double-tap follow last left it. Kept in the frame's own coordinates (middle and scale; if a body
  is followed, home is in its frame). The active camera taking over doesn't change home; the
  player's hand does (by-hand still wins, exactly as 0024: after a pinch or pan the view is home
  and stays).
- **Coming back.** When the active camera has nothing left to hold, it eases home:
  - a pick ends with nothing else in hand;
  - the last look after a launch has been held for a moment (about 2 s on the fitted road, so the
    launch can be watched leaving), then home;
  - a pull is called off or let go inside the dead zone: back to what it was before the pull
    (the fit of what is in hand, or home with nothing in hand).
  The return is slower and softer than the way out (about 1.0 to 1.2 s), is interrupted cleanly by
  a new pull, pick or the player's hand (no jump, velocity carried), and waits out a short dwell
  (~0.4 s) so that pick-ends-then-new-pick doesn't go in and out.
- **Tide or a station in hand, no pull.** Hold it in view from home's scale: if home shows it,
  the view is home. Don't stay at a width some earlier road needed.
- **A probe in hand.** Close in sooner as its road shortens: fit again when the view is wider than
  the fit by ~1.5 (0024: 2.2), with hysteresis so it doesn't hunt, and still never nearer than
  `closest`. Still no frame-to-frame twitch (0024's dead-band test stays green).
- **Nothing in hand and at home:** the camera never moves by itself (0024's rule, unchanged).
- **0024's call "a followed probe that is lost: the view stays put"** becomes: it eases home in the
  star's frame, since home in a lost probe's frame means nothing. Say what you did.
- Reduce Motion: the same, with 0024's shorter eases.

If "home" turns out wrong in play (say, the opening view is a better place to return to than a
view pinched long ago), don't guess: build home as above and put the question in the report.

## Not here

- The gesture grammar, rules, preview, sound. No new chrome.
- 0024's tuned numbers stay unless this ticket needs one changed (list it).

## Acceptance

- From the opening view: pull from Tide to full power (view widens), launch, do nothing. Within
  about 4 s the view is back at the opening view, in one smooth ease.
- Launch three probes in a row a second apart: the view doesn't pump in and out between them.
- Pick a probe with a huge road, then ✕: the view eases home.
- Start a long pull, drag back into the dead zone, lift: the view returns to what it was.
- Pick a probe whose road shrinks as it comes home (or nudge it from a huge road to a small one):
  the view closes in on it without hunting.
- Pinch while the camera is wide, then let the pick end: the view stays where the pinch left it
  (that is home now).
- Nothing in hand, at home: no movement over 30 s of play.
- Unit tests on `CyclerFraming` for each of the above (home kept and replaced, dwell, return ease
  interrupted by pull / pick / hand, last-look hold, hysteresis), and scene tests for the first
  four. Changed 0024 tests are listed with why.
- Simulator screenshots (`.task-shot-*.png`, not committed): wide at full pull, and the same game
  4 s after the launch (home again).
- No allocation per frame; `scripts/ci.sh` passes; VoiceOver unchanged.
- Report: every number (dwell, hold, return ease, close-in ratio) under Owner-may-flip, and what to
  try on the phone.
