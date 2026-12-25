---
id: 0030
title: The ending: rings power up, fall into the sun, a black hole, and a new game
owner: slingbase-0030 worker (sonnet) (coordinator t18f)
depends-on: 0029
model: sonnet
branch: task/0030-endgame-ending
---

# 0030: The ending

0028 made a game finish (home's ring closes: `CyclerState.finished`); 0029 drew the rings. This
ticket is what happens then, and the endgame's sound and haptics.

Eli (2026-12-24): "a quick animation where the rings power up, glowing brighter, then finally
contract into the sun, it winks into a black hole, which then grows to fill the screen, which is
the natural fade to black before the next game."

## The sequence

Quick: about 8 to 10 s in all, and it can't be skipped or broken by touches (touches do nothing
from the moment the game is finished; a pull in hand is called off).

1. **Power up** (about 3 s). The camera eases to the whole system. The rings brighten from the
   inside out, one after another and then together, past anything seen in play. Probes, stations
   and rocks dim against them.
2. **Contract** (about 2.5 s). The rings fall inward into the star, the outer ones faster so they
   arrive together, thinning and brightening as they shrink; planets' hubs, probes and rocks are
   drawn in with them. The star swells with the light.
3. **Wink** (well under a second). The star goes out to a point: a black disc with a thin bright
   rim where it was. One beat of stillness.
4. **Grow** (about 2 s). The black disc grows, easing in, until it covers the screen in either
   orientation. The starfield bends or streaks toward its edge as it passes if that is cheap; if
   not, leave it out.
5. **Next game.** From black, the new system comes up exactly as after a start-over (0027): a
   generated system from a fresh random seed, the opening view, saved at once. The finished game
   is kept as the one last game, as start-over keeps it.

All of it is picture only: the rules are finished and nothing here changes a game's state. Run it
on the scene's clock, with actions or a small driver as the scene's other animations do; nothing
allocated per frame; 120 fps held.

**If the app is left or killed part-way:** the finished game is on disk as finished. Opening a
finished game plays the sequence from the start and goes on to the new game. (Owner-may-flip:
Eli's first design held on the end until a touch; this one goes on by itself.)

**Reduce Motion:** the rings brighten, then a plain fade to black, then the new game.
**VoiceOver:** one announcement when the game is finished, and one when the new system is up.

## Sound and haptics for the endgame

In the existing synthesised voice (0022: `CyclerSound`, `CyclerSynth`, `CyclerVoice`); reuse cues
where they fit.

- Stage 6 and the builder chip arriving; the builder leaving (lower and heavier than a probe);
  its arrival and the planet unfolding; a ring closing; home's ring beginning.
- The ending: a chord that builds through the power-up, bends down through the contraction, cuts
  to silence at the wink, then one very low tone as the black grows, and silence before the new
  system's opening sound. Haptics to match: a rising run, one sharp tap at the wink, a long soft
  roll as it grows.
- Deliveries at panels sound as at a relay. With every ring working there are many more a second
  than before: make sure voices are capped and it doesn't turn to noise.

## Acceptance

- From a debug start one hand-over short of finished (a DEBUG switch or 0028's finished fixture):
  the whole sequence plays and a new, different system comes up. Screenshots `.task-shot-*.png`
  (not committed) of each of the five beats, portrait and landscape.
- Kill the app during the sequence: reopening plays it and goes on. Kill it just after: the new
  game comes back. The finished game's file is on disk as the last game.
- Touches during the sequence do nothing. Reduce Motion gives the short form.
- The black covers the whole screen in both orientations, on the largest and smallest phones in
  the test set, before the new system starts to show.
- 120 fps through the sequence; `scripts/ci.sh` passes.
- Report: timings chosen, how it is driven, Owner-may-flip, what to try on the phone.
