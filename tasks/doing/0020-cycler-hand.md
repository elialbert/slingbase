---
id: 0020
title: Cycler in hand: picking a probe, nudging it, its pill
owner: claude-opus (coordinator t18f)
depends-on: 0019
model: opus
branch: task/0020-cycler-hand
---

# 0020: Cycler in hand: picking a probe, nudging it, its pill

Part of the cycler port. Read [docs/cycler-ios-port.md](../../docs/cycler-ios-port.md) first; it
says where everything is on the web and what differs on iOS. Web reference: `web/` at `0661a58`.
Don't edit anything under `web/` or `fixtures/`.

## Goal

Probes can be picked and bent in flight, and the picked one is unmistakable. Pictures:
`docs/cycler-shots/04` to `07`. The play log's "Selection you can't miss" table is the reasoning.

## Scope

- **Picking** (`cyclertoy.ts`: `under`, `miss`, `pick`, `unpick`, `tap`): a finger on or near a
  probe picks it as the finger lands; hit-testing allows for a late thumb (where the probe was
  over the last 0.25 s). Picked: a turning reticle in the probe's colour with a tick ahead and a
  shorter one behind, its skim reach, its fuel ring; everything else dims to about 40%; its road
  stays up and is worked out again every 8 s. A pick lapses 4 s after a nudge and 12 s untouched;
  a tap on empty space ends it. A hand on Tide lets go of it. A finger resting on a probe only
  ever picks it.
- **Nudging**: a pull on the picked probe, or anywhere on empty space while one is picked, bends
  its orbit (clock at 0.15×). The band is under the thumb, the arrow at the probe is the push;
  heavy probes turn more slowly. The road with the nudge in it is shown while aiming. A nudge up
  to `gentleNudge` keeps an attunement: the arrow is gold-white up to a notch across it.
- **The probe's pill**, above the home indicator: ✕ lets go; the red button held 0.55 s retires
  (a ring closes round it). Between: hold bar (brighter the richer the ore, an electric edge in
  overdrive), fuel bar in the probe's colour, a pip per untouched load toward attuning, the worth
  it has brought home.
- Attuned probes: gold-white wake and halo. Overdrive: an electric, turning skim halo.
- With nothing picked, a drag on empty space moves the camera and nothing else.

## Acceptance criteria

- Tests (the web's `scripts/toys-check.mjs` lists the behaviours; the same on iOS): a slow shaky
  tap picks and nudges nothing; a pull on empty space steers the picked probe; a committed nudge
  follows its preview exactly; a road asked for right after a nudge has the nudge in it; the pick
  lapses on time; a tap on retire is not enough and a hold is; launching lets go of the picked
  probe; of 40 taps aimed up to 30% of the way toward a neighbour, at least 95% pick the probe
  meant and none nudges.
- VoiceOver: probes are elements; pill buttons have labels and hints; retire works by activation.
- `scripts/ci.sh` passes; simulator screenshots matching shots 04, 06 and 07.
