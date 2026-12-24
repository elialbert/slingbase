---
id: 0022
title: Cycler sound and haptics
owner: slingbase-0022 worker (sonnet), coordinator t18f
depends-on: 0019
model: sonnet
branch: task/0022-cycler-sound
---

# 0022: Cycler sound and haptics

Part of the cycler port. Read [docs/cycler-ios-port.md](../../docs/cycler-ios-port.md) first; it
says where everything is on the web and what differs on iOS. Web reference: `web/` at `0661a58`.
Don't edit anything under `web/` or `fixtures/`.

## Goal

The game's sound and touch, synthesised, with no audio assets
(`web/src/app/toysound.ts` on `audio.ts`). Can run beside 0020 and 0021; wire what exists and
leave clear hooks for events that arrive later.

## Scope

- AVAudioEngine synth with the web's voices: plucked sines for skimming (a wandering pentatonic
  tune, at most six a second, higher for richer rock); a harp run for a comet's dust; chords for
  a delivery (fuller when attuned, a fifth up at a relay, added notes as flow rises); slingshot
  whoosh; launch; slot; stage; attune and detune; comet arriving; unfold; gate; chip; turn; deny;
  retire; crash. A low ambient bed, and from about half flow a quiet pad that only ever fades
  (`sing`). Frequencies, envelopes and levels are in the web file; match by ear, not by sample.
- Core Haptics for each `buzz(...)` pattern there (durations in ms).
- Respects the silent switch and other audio (ambient session category, mixes with others);
  nothing plays before the first touch; a mute toggle is out of scope unless trivial.
- Sound never drives or reads the simulation.

## Acceptance criteria

- Tests: every rules event maps to a sound call exactly once; the skim limiter holds six a
  second under a flood of events; the pad's level follows flow and is zero below the threshold;
  no audio node is created per event beyond a bounded pool (state the bound).
- No frame-rate cost: FrameStats with ten probes skimming, sound on and off (state both).
- `scripts/ci.sh` passes. Note for the phone check: balance against the web at the same moment
  of play.
