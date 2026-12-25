---
id: 0032
title: Tide's pill: a chip with nothing to launch is grey, the chosen one too
owner: slingbase-0032 worker (sonnet) (coordinator t18f)
depends-on: 0029
model: sonnet
branch: task/0032-pill-grey-when-empty
---

# 0032: Grey the chosen chip when there is nothing to fling

Eli (2026-12-24, on the phone): "the little pill ui at the bottom for the home planet should show
the ship icon gray as well when there are none to launch, right now it seems to be always
selected and active state looking by default."

On Tide's pill each thing Tide can fling has a chip (`Chip` in
`Slingbase/Cycler/CyclerPillView.swift`). A chip with nothing at home is dimmed, **unless it is
the chosen one**: `node.alpha = home || chosen ? 1 : 0.4`, and the chosen chip keeps its lit
disc and thick ring. The probe's dart is the chosen chip by default, so with every slot flying
or cooling it still looks ready.

## What to do

- A chip with nothing at home looks unavailable whether or not it is chosen: the glyph grey and
  dim as the other empty chips are. This holds for every chip: the dart (light and heavy faces),
  the relay and gate seeds, and the builder (0029).
- The choice still shows, quietly: the chosen-but-empty chip keeps a thin, dim ring (not the
  thick bright one, not the lit disc), so it can be told from an empty chip that isn't chosen,
  and the player knows what will fly when one is ready.
- When one comes ready (a slot lights again, a seed is back), the chip comes up to full over a
  short ease (about 0.2 s; at once with Reduce Motion): the pill becomes a quiet "ready" signal.
  No new sound.
- Nothing else about choosing changes: taps, refusals, the fresh pulse, what a pull does with
  nothing ready (0020's empty flash).
- VoiceOver: the chip's value or trait says it (not enabled / "none ready"), in the existing
  manner, if it doesn't already.

## Acceptance

- Tests beside the pill's existing ones: all slots flying → the dart chip is dim though chosen;
  a slot lights → it is full again; the same for a chosen seed in flight and the chosen builder
  away; a chosen-empty chip differs in look from an unchosen-empty one.
- Screenshots `.task-shot-*.png` (not committed): Tide's pill with the dart ready, with none
  ready, and with a chosen seed away.
- `scripts/ci.sh` passes.
- Report: what the chosen-empty chip looks like, Owner-may-flip, what to try on the phone.
