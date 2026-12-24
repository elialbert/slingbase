---
id: 0019
title: Cycler on screen: the system, launching from Tide, probes at work
owner: claude-opus (coordinator t18f)
depends-on: 0018
model: opus
branch: task/0019-cycler-scene
---

# 0019: Cycler on screen: the system, launching from Tide, probes at work

Part of the cycler port. Read [docs/cycler-ios-port.md](../../docs/cycler-ios-port.md) first; it
says where everything is on the web and what differs on iOS. Web reference: `web/` at `0661a58`.
Don't edit anything under `web/` or `fixtures/`.

## Goal

The app opens into cycler and it can be played with one gesture: pull back from Tide, fling a
probe, watch it work. Pictures: `docs/cycler-shots/01` to `03`, `08`, `09`.

## Scope

- **Opens into cycler** (owner-may-flip: the Phase 1–2 scene stays behind a `#if DEBUG` switch,
  its tests untouched). A cycler scene owning a session from 0018, stepped by the existing fixed
  clock at 1×; rendering interpolates between the last two steps. No time controls.
- **The picture** (`web/src/app/cyclerrender.ts`, `toydraw.ts`, `particles.ts`): sky, star, the
  three belts' dust and the planets' faint tracks; rocks as faceted stones that glint as bright as
  the ore they have left; Dune's and Atlas's lens; Tide with its aura, slot pips, the gold halo
  toward the next slot and the rim toward the next stage; comets with tail and the line ahead;
  probes as darts with wakes that warm as the hold fills, threads to what they skim and to Tide
  while handing over; sparks and rings for skim, deliver, launch, slingshot, slot, stage, loss.
  Baked textures, additive blending, nothing allocated per frame.
- **Launching** (`cyclertoy.ts`: `grab`, `drag`, `release`, `ahead`; `toyaim.ts`): a finger on
  Tide pulls back like a slingshot; the clock slows to 0.2×; the road ahead (90 s) is drawn as it
  will be flown, gold where it skims, a bead and a ghost of Tide at each pass home, a red burst if
  it ends in a crash; dead ahead and dead astern are detents. Planned 12 steps ahead, so the launch
  is the preview. Back to where the pull began, or a second finger, calls it off. With no slot
  ready Tide's pips shake.
- **Camera**: fits belt and Dune across the width; drag pans, pinch zooms, double tap follows a
  planet or probe (existing reference-frame code where it fits).
- Background, lock and relaunch per the port brief.

## Acceptance criteria

- Tests: a committed launch follows the previewed path exactly; a zero-length or dead-zone pull
  launches nothing; a launch with no slot ready does nothing; events from the session reach the
  scene once each; the scene comes back sane after a 10-minute gap (no catch-up burst).
- VoiceOver: the scene has a label; Tide is an element.
- Frame rate noted for the phone check: ten probes and a comet, watching and with a finger pulling.
- `scripts/ci.sh` passes; simulator screenshots matching shots 01, 02, 03 and 09 in content.
