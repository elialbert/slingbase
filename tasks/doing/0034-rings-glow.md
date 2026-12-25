---
id: 0034
title: Closed rings glow: the system gets wilder as the endgame nears its end
owner: slingbase-0034 worker (opus) (coordinator t18f) (coordinator t18f)
depends-on: 0030
model: opus
branch: task/0034-rings-glow
---

# 0034: Glow when a ring closes, and more with every ring

Eli (2026-12-25): "please add some glowing visual effects when the dyson spheres complete. i'm
fine with the game getting increasingly unhinged / hard to follow as it nears end state."

Today a ring that closes gets one pulse round its seam (0029, `CyclerRings.swift`,
`.ringClosed` in `CyclerScene.swift`) and then sits as a quiet tiled band until the ending
(0030, `CyclerEnding.swift`) brightens them all. Closing a ring is the biggest thing a player
does and it should look like it; and each closed ring should push the whole picture further, so
the last minutes before the ending are a blaze. Readability is allowed to suffer on purpose:
that is Eli's call above, and it overrides 0029's "the backdrop stays readable under a ring".

## What to do

**The moment a ring closes** (about 1.5 to 2.5 s, picture only):
- The ring flares: a bright wave runs round it from the seam both ways and meets on the far
  side, the whole band blooms well past its lit width (additive glow), and a shockwave of light
  rolls out from the ring across the system. The star answers with a kick of brightness.
- Probes, stations and Tide caught by the wave flash as it passes.
- Bigger for each ring: the first is strong, the last planet's (before home's) is enormous.

**After it has closed**, the ring stays alive:
- It keeps a glow (a soft additive halo wider than the band) that breathes slowly, and light
  runs round it: streaks or beads of energy circling, faster on inner rings.
- Each closed ring adds to a system-wide level, 0 to 1 (closed rings over all rings, home's
  included). With the level: every closed ring's halo and running light grow brighter and
  faster, the star swells and brightens, arcs of light begin to jump between neighbouring
  closed rings and from the rings to the star, the backdrop takes on a glow of the rings'
  colour, and at the top of the range the whole picture shimmers. By the time only home's ring
  is open the system should be loud and hard to read. Go further than feels safe; Eli asked
  for unhinged.
- Home's ring growing, when everything else is closed, feeds the frenzy as it grows (its
  fraction drives the last stretch of the level), so the game runs up into the ending and the
  ending's power-up (0030 step 1) starts from where the frenzy has got to, with no drop in
  brightness between them. Adjust the ending's first step as needed so it still reads as a
  step up.

**Limits that still hold:**
- Picture only: no rule, state, save or replay changes. A game opened from a save with closed
  rings comes up already glowing at its level (no flare replayed).
- What the hand needs stays usable, even if it has to fight for attention: the picked probe,
  the road and its marks, the reticle, and the pills are drawn above the effects and are not
  dimmed by them. Everything else may drown.
- 120 fps held with all rings closed, ten probes flying and three stations out. As 0029's cost
  rule: few nodes per ring (halo and running light as a texture or shader on the ring's one
  node or one more beside it, turned or phase-shifted, never rebuilt per frame), arcs from a
  small fixed pool, nothing allocated per frame. Measure and report frame times at level 0,
  about 0.5 and 1.
- **Reduce Motion:** closed rings glow steadily and brighter with the level; no shockwave, no
  running light, no arcs, no shimmer. Nothing flashes more than three times a second in any
  mode (no strobing): fast things are small or smooth, big things are slow.
- Sound and haptics are not in this ticket (the ring-closed cue stays as it is). If a louder
  cue would suit the flare, say so in the report.
- Tunables in one place with comments (as `CyclerFraming.Tuning`), and the level reachable from
  `CyclerDemo` or the existing endgame test session so each level can be shot.

## Acceptance

- Tests beside the endgame scene tests: `.ringClosed` starts the flare on that ring and it ends
  in the lit state; the level is closed rings over all rings and rises with home's ring's
  growth at the last; a game loaded with closed rings is lit at its level with no flare; with
  Reduce Motion the moving effects are absent; the hand's layers sit above the effects; the
  ending still runs from any level and from a game opened already finished.
- Node and draw counts with all rings closed stay within a budget the tests state.
- Screenshots `.task-shot-*.png` (not committed): a flare mid-wave; one ring closed; half
  closed; all but home's closed with home's half grown; the same with a probe picked and its
  road; Reduce Motion at the top level. Portrait, and one in landscape.
- `scripts/ci.sh` passes.
- Report: what each level looks like, frame times, Owner-may-flip (how far the frenzy goes,
  what stays readable), what to try on the phone.
