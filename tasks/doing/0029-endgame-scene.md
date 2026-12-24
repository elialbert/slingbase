---
id: 0029
title: The endgame in the scene: the builder, its chip and road, panels growing into rings
owner: slingbase-0029 worker (opus) (coordinator t18f)
depends-on: 0028
model: opus
branch: task/0029-endgame-scene
---

# 0029: The endgame, drawn and played

0028 put the endgame in the rules (read its ticket and report first). This ticket makes it
something to see and do. The finale (what happens when the game is finished) is 0030: here a
finished game just goes on showing its closed rings.

House style holds: no menus, no words in the scene, nothing new per frame, 120 fps.

## The builder

- **The chip.** From stage 6, Tide's pill has a builder chip beside the seed chips, chosen the
  same way; it shows when the builder is away or on its way back, as seeds do. Its arrival at
  stage 6 is a moment: the stage's light and sound, and the chip appearing.
- **The ship.** Drawn as big as Tide (`Cycler.builderRadius`), in the robots' voice (vision §5:
  no cartoon spaceship): a dark, faceted body with folded panel edges catching the star's light.
  Texture made once. It can be picked, nudged and retired like a seed; its pill says what it is
  by shape, not words. It turns slowly: the nudge should feel heavy.
- **The road.** A builder's planned road ends on the planet it will convert, with a mark that
  can't be mistaken for a crash (the planet ringed in the panel's colour, say). A road that
  reaches no planet shows as any road does. The active camera (0024/0025) frames it rightly.
- **Arrival.** The planet folds open into its first arc of panel: a short, strong animation
  (about 1.5 s) at the planet, with the camera's attention if it is not held elsewhere. The
  planet's own picture becomes the hub: still there, still where slingshots are aimed, smaller
  and set into the panel.

## Panels and rings

- Each ring is a thin band of panel on the planet's track, tiled, sun side bright, turning with
  its hub, growing both ways as ore comes in. Growth is visible while watching (a leading edge
  that glints as it lays tile), not a jump every few seconds.
- A closed ring reads as whole: the seam closes with a pulse round the ring.
- Probes handing over at a panel show it as they do at a relay (the beam, sparks), from where
  they cross.
- Home's ring, when it begins, is in Tide's blue-white.
- **Cost.** Rings are long (up to about 3000 units round) and there are up to five. Draw each as
  few nodes as will do (one arc texture or shape per ring, redrawn only when it has grown by a
  tile, turned by setting one rotation). No per-tile sprites, nothing rebuilt per frame. Measure
  with all rings closed and ten probes flying, and report the frame time.
- The backdrop's faint track rings, belts, zones and Lagrange marks stay readable under a ring.
- Tide's light still follows flow; with panels handing over it will run past `flowFull`: let it
  keep brightening gently and not clip.

## VoiceOver and saves

- The builder chip, the builder in flight and each ring are elements with labels and values
  ("Builder", "Dune's ring, 40 percent"), in the existing manner.
- A game saved mid-endgame comes back looking as it did: rings at their length, the builder where
  it was (0028's fixtures help; `-SBSave` or the existing debug switches to open them).

## Acceptance

- In the simulator, from a debug start at stage 6 (add a debug switch if there is none, e.g.
  `-SBStage 6`, DEBUG only): choose the builder, fling it at a planet, watch it convert, watch the
  ring grow and close, send the next. Screenshots `.task-shot-*.png` (not committed): the chip,
  the road ending on a planet, the arrival mid-animation, a ring half grown, all rings closed.
- The road's end matches where the builder converts (0028's preview test holds through the app's
  path).
- 0023/0024's touch rules hold with the builder in hand (pinch calls off, second finger, etc.).
- Portrait and landscape; a generated system with four planets (`-SBSeed`).
- 120 fps kept with every ring closed; `scripts/ci.sh` passes.
- Report: what was drawn and how (node counts, when textures are made), frame times,
  Owner-may-flip, what to try on the phone.
