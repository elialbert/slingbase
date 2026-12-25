---
id: 0035
title: Rank chevrons on a probe's pill; a builder's arrival at Tide that can't be missed
owner: slingbase-0035 worker (sonnet) (coordinator t18f) (coordinator t18f)
depends-on: 0033
model: sonnet
branch: task/0035-chevrons-builder-flash
---

# 0035: Rank chevrons, and a louder builder-ready flash

Two small things from Eli on the phone (2026-12-25).

## 1. Chevrons for the number on a probe's pill

Eli: "i think that lifetime ... number isn't helpful. anything less numeric and more symbolic
worth putting there?" then "ok i think switch it to rank chevrons."

A probe's pill ends in a gold number: all the worth the probe has ever brought home
(`worth.show(probe.brought, …)` in `ProbeFace`, `Slingbase/Cycler/CyclerPillView.swift`).
Replace it with a rank: none, one, two or three chevrons, stacked, in the same gold, in the
same place.

- Rank comes from `probe.brought` alone (picture only: no rule, state or save change).
  Coordinator's default thresholds, owner may flip: one chevron at 150, two at 600, three at
  2000. Check them against a played game (the endgame bot or a saved fixture) so that a
  probe on a good loop has one within its first few deliveries, and three is rare before the
  builder; change them if not and say what you chose. Constants in one place with a comment.
- A new probe shows nothing there. When a rank is gained the new chevron eases in with a small
  glint (about 0.3 s; at once with Reduce Motion). No sound.
- Drawn once as textures, as the pips are; nothing made per frame. `PillNumber` stays for
  Tide's flow and a relay's count.
- VoiceOver: the pill's value says the rank in words where it said the number.

## 2. The builder ready at Tide

Eli: "the flash when a planet eater is built should be more intense - i actually missed the
final one."

When a builder is ready at Tide (the first at the builder stage, and again each time one is back
after converting a planet), `.builderReady` in `CyclerScene.swift` draws two small spark rings
at Tide and the pill's chip pulses. With rings growing and probes everywhere it is easy to miss,
most of all the last one, which is the one that goes to close the game.

- Make it an event: a bright bloom at Tide that swells well past its aura and fades over about
  1.5 s, several rings of light going out across the system (as `.convert` does at a planet,
  and bigger), and the builder's chip on Tide's pill pulsing strongly for a few seconds, or
  until it is touched, so it is still calling when the eye gets there.
- If Tide is off screen or the camera is close in on something else, the flash still shows: a
  glow from Tide's edge of the screen, or whatever the scene already has for things off screen.
  Don't move the camera out of a player's hand.
- The last builder (only home is left to convert, or whatever the rules make the final one:
  read `hasPlanetToConvert` and 0028's ticket) is stronger again and in Tide's blue-white.
- If 0034 (rings glow, frenzy level) has merged, use its tunables and layers so this sits with
  it and still stands out at the top of the frenzy; if it hasn't, keep to the sparks the scene has.
- Reduce Motion: the bloom as a plain fade, no travelling rings; the chip's pulse as a steady
  highlight. Nothing flashes more than three times a second.
- The sound and haptic cue stay as they are.

## Acceptance

- Tests beside the pill's: `brought` under and over each threshold gives the right count of
  chevrons; a fresh probe has none; the number is gone from a probe's pill and still there on
  Tide's and a relay's; VoiceOver's value.
- Tests beside the endgame scene's: `.builderReady` starts the bloom and the chip's long pulse;
  the pulse ends on a touch of the chip or after its time; the last builder takes the stronger
  form; Reduce Motion's form.
- Screenshots `.task-shot-*.png` (not committed): a probe's pill at each rank; the builder-ready
  bloom mid-way, in portrait and with Tide off screen; the last builder's.
- `scripts/ci.sh` passes.
- Report: thresholds chosen and why, Owner-may-flip, what to try on the phone.
