---
id: 0027
title: Start over: a way to restart, and every new game has its own solar system
owner: slingbase-0027 worker (opus) (coordinator t18f)
depends-on: 0026
model: opus
branch: task/0027-start-over-new-system
---

# 0027: Start over, in a new system

Eli (2026-12-24): "maybe some sort of menu/way to restart. and every restart should have a
randomized solar system."

0026 made the one game last for ever, so now there must be a way to end it. And a new game should
be a new place: today the star, Tide, Dune, Atlas, the belt and the comet are constants in
`Cycler` (about 37 uses of `Cycler.planets` / `.tide` / `.dune` / `.atlas` across core and app).

## Part 1: the system is data

- A `CyclerSystem` value (in `CyclerCore`) holds what is now constant: the star (mass, radius),
  the planets (how many, track radius, mass, radii, phase, colour, name; one of them is home),
  the belt (edges, rocks), and whatever of the comet, the extent and the lost limit follows from
  them. `Cycler.classic` is today's system exactly. Rules, predictor, session and the app read
  the game's system, not the constants.
- **The classic system plays exactly as before:** `fixtures/cycler/golden.json` passes untouched,
  and 0026's v1 fixture saves load into the classic system and go on bit for bit.
- The system is part of the save. Add a format version per 0026's rule (older saves have no
  system: they are classic); commit a new fixture save of a generated system; the old fixtures
  and their test stay.

## Part 2: a generator

- `CyclerSystem.generated(seed:)`: pure, deterministic for a seed across builds of this version
  (own small PRNG, e.g. SplitMix64; never `SystemRandomNumberGenerator`; the rules stay free of
  random numbers). The seed is saved with the game.
- **Different enough to notice, safe enough to always play.** Vary: the number of planets beyond
  home (say 2 to 4), their track radii and order of mass, phases, the belt's place and richness,
  home's track radius within a band, the star's mass a little, colours and names (from a list;
  home may keep "Tide" if the pill and VoiceOver words depend on it; say what you did).
  Keep what the play log and `Cycler`'s comments say makes the game work: home is a net and not
  a well, the other planets are light enough (today 2 to 5% of... read the comments and the
  evolution doc for the reasons) that loops last, tracks are spaced so slingshot zones and the
  belt don't overlap, everything fits the opening view on a phone in portrait and landscape
  (scale the view to the system if it must), periods long enough to aim at.
- **Proved playable, not hoped.** A test sweeps many seeds (at least 500, fast) and for each
  checks invariants you write down from the rules: spacing; a launch within Tide's power exists
  that skims the belt and comes home (search the launch space with the predictor, as a bot);
  at least one other planet can be reached and used for a sling; the first stage's total can be
  banked in reasonable time by a simple bot; stages, seeds, relay tracks and the gate still make
  sense where they refer to places (station tracks, Lagrange points, the comet's path). A seed
  that fails is rejected inside the generator (try the next sub-seed), so every seed gives a
  good system. Report the rejection rate and the sweep's numbers.
- Stage totals and flow thresholds: keep them as they are unless the sweep shows a generated
  system makes them unreachable; if they must scale with the system's richness, do it by one
  clear rule and say so.
- The picture follows the system: backdrop rings, belt, planet textures and colours, zones,
  sound choices keyed to planets. Textures still made once per game, not per frame.

## Part 3: starting over

- **The first game ever, and a game saved before this build, stay classic.** Every start-over
  makes a generated system from a fresh random seed (owner-may-flip: first game random too).
- **The way to do it.** The house style is no menus and no words in the scene; keep to its
  spirit: one small quiet control that is hard to hit by accident and can't be done in one
  touch. Suggested: on Tide's pill (Tide picked), a start-over button at the far end that must be
  **held** (longer than retire, about 1.5 s, the ring filling), with the scene visibly winding
  down as it fills, lift to cancel. Then the old system fades and the new one comes up at the
  opening view (the camera's home is reset). If the pill is the wrong place, choose a better one
  and say why. VoiceOver: an element with a label and a hint ("Start over", "Hold to end this
  game and begin in a new system"), and a confirmation that works by activation.
- **Not lost for good.** The game being left is kept on disk as the one last game (0026's file
  moved aside, one deep), so an accident can be undone by hand later. No UI for it in this ticket.
- The new game is saved at once (a kill right after starting over reopens the new game).
- Sound and haptics for the hold and the change, in the existing voice (reuse cues if they fit).
- Debug: `-SBSeed <n>` starts in that generated system (tests, screenshots); `-SBFresh YES` stays.

## Not here

- No system picker, no seed entry or sharing, no list of past games, no difficulty settings.
- No change to how the classic system plays. `web/` and `golden.json` untouched.

## Acceptance

- Classic: golden passes untouched; v1 saves load and go on bit for bit.
- 500+ seeds: every system passes the invariants and the bot check; same seed, same system.
- A generated game saved, loaded and run equals the same game never saved (0026's test, on a
  generated system); its fixture save is committed and loads.
- Start over by hand in the simulator three times: three visibly different systems, each framed
  whole in the opening view in portrait and landscape; screenshots `.task-shot-*.png` (not
  committed) of each, plus the hold half-filled.
- A short touch on the control does nothing; a hold let go early does nothing; a pinch or a
  second finger calls it off (0023/0024's rules hold); it can't fire from a pull.
- Kill the app right after starting over: the new system comes back. The left game's file is on
  disk.
- The active camera (0024/0025) frames roads rightly in a system of a different size.
- 120 fps kept; nothing new per frame; `scripts/ci.sh` passes.
- Report: what varies and within what ranges, the invariants, sweep numbers, the control and why
  there, Owner-may-flip, and what to try on the phone.
