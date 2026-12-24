---
id: 0021
title: Cycler building: seeds, relay stations, the sling gate, and Tide's flow
owner: claude-opus (coordinator t18f)
depends-on: 0020
model: opus
branch: task/0021-cycler-building
---

# 0021: Cycler building: seeds, relay stations, the sling gate, and Tide's flow

Part of the cycler port. Read [docs/cycler-ios-port.md](../../docs/cycler-ios-port.md) first; it
says where everything is on the web and what differs on iOS. Web reference: `web/` at `0661a58`.
Don't edit anything under `web/` or `fixtures/`.

## Goal

The player builds, and Tide shows how well the system runs. Pictures: `docs/cycler-shots/10` to
`18`. The play log's "Building, and a system that sings" has a table of each control problem on a
phone and what was built for it; the README has the controls. This is the ticket where the
controls matter most.

## Scope

- **Tide's pill.** A tap on Tide picks it (whether or not it has anything to fling). Its pill: ✕,
  Tide's flow as a number with a bar under it, and a chip for each thing Tide can fling once there
  is a choice: the dart (tapped again, heavy or light when a heavy one is due), a relay seed, a
  gate seed. The chosen chip is lit and stays chosen until flung or changed. A chip with nothing at
  home is dim and refuses with a shake. When a stage brings a seed (or heavy probes) Tide comes to
  hand for 7 s with the new chip pulsing; **nothing is ever chosen for the player.**
- **At Tide**: seeds orbit it on their own ring (gold diamond, cyan ring), bright at home, an
  outline while away, the chosen one bigger and ringed.
- **A seed in flight** is a probe to the thumb (picked as it leaves, steered the same way) and
  stays picked until let go of. While it is in hand or being aimed: a ring at every L4 and L5, the
  one in reach lit; otherwise a dashed line of the track it would settle on now. Its pill: ✕, fuel,
  **unfold** (the biggest button, in the middle, held 0.4 s; dim and shaking where the seed can't
  settle), and retire in its usual place (calls the seed home).
- **Stations**: a relay is a gold beacon with its reach and a long arc home when it sends; a gate
  is an electric ring with chevrons marching the way it pushes, flashing when it fires. A tap
  picks one; its pill has the amount a relay has sent (or a dial of a gate's direction) and an
  amber **fold up** button, held 0.55 s. With a gate picked, a pull anywhere turns it: the arrow at
  the gate is the push, leaning to ahead, out, back and in.
- **Roads** show a relay as a place to come home to and each gate threaded, as it will be then.
- **Flow as light** (`drawTide`): from `flowFull` × 0.1 a gold rim, × 0.24 a second ring, × 0.55
  glints, to a white heart at full; up in about 1.5 s, down in 4. The number only on Tide's pill.

## Acceptance criteria

- Tests, after the building section of `web/scripts/toys-check.mjs`: a new seed brings Tide to
  hand and chooses nothing; a tap on a chip chooses; the seed flung is in hand and the next launch
  is a probe again; a seed stays in hand; a tap on unfold is not enough and a hold is; the station
  is then in hand; a pull turns the picked gate and commits exactly one action; holding fold-up
  removes it and its seed comes home; unfold is refused where there is no track.
- A probe's road through a gate equals its flight (through the app's own preview path).
- VoiceOver: chips, unfold, fold up and stations have labels and hints.
- Frame rate noted for the phone check with two relays and a gate unfolded, Tide fully lit, a
  seed in hand.
- `scripts/ci.sh` passes; simulator screenshots matching shots 10, 13, 14, 15 and 18.
