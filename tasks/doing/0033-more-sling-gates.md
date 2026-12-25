---
id: 0033
title: Two more sling gates, earned between the other building powerups
owner: slingbase-0033 worker (opus) (coordinator t18f) (coordinator t18f)
depends-on: 0030
model: opus
branch: task/0033-more-sling-gates
---

# 0033: Two more sling gates on the ladder

Eli (2026-12-25): "i think we should add two more speed up gates interleaved with the rest of
the building powerups."

Today Tide earns one gate seed (stage 4) among six stages: 1 a wider aura, 2 a relay seed,
3 heavy probes, 4 a gate seed, 5 a second relay seed, 6 the builder (`Cycler.stages`,
`Cycler.seedStages`, `heavyStage`, `builderStage` in `SlingCore/Sources/CyclerCore/Cycler.swift`).
The gate is the one powerup that speeds probes up, and there is only ever one of it.

## What to do

Two new stages, each giving one more gate seed, set between the others so relays and gates
alternate. The ladder becomes eight stages (coordinator's default; owner may flip the places
and the numbers):

| Stage | Gives | Total | Flow |
|---|---|---|---|
| 1 | wider aura | 120 | – |
| 2 | relay seed | 400 | – |
| 3 | **gate seed (new)** | 650 | – |
| 4 | heavy probes | 900 | – |
| 5 | gate seed | 1800 | 700 |
| 6 | second relay seed | 3200 | 1100 |
| 7 | **gate seed (new)** | 4000 | 1250 |
| 8 | the builder | 5000 | 1400 |

- What already existed keeps its threshold: a game is as long as before, with two more gifts on
  the way. Nothing about a gate itself changes (`gateRadius`, `gateDv`, once a pass, aiming).
- Three gates and two relays are five stations; `stationSlots` (6) stays. Check that everything
  sized or indexed by the number of seeds or gates holds three of a kind: the pill's seed chips
  and their counts, the mark pools, `insideGates`, aiming each gate on its own, folding one up,
  the planned road and previews through more than one gate, the builder and the ending with all
  five stations out.
- Every place that names a stage by number or by what it gives follows the new ladder (the
  stage's announcement and fresh pulse on the pill, Tide's look per stage, the progress arc,
  `Demo`, comments, VoiceOver words). Search for `heavyStage`, `builderStage`, `seedStages`,
  `stages[` and bare stage numbers in rules, app and tests.
- **Saves.** A saved game holds its stage as a number, and the numbers move (old 3 → 4, 4 → 5,
  5 → 6, 6 → 8). By the save rule in AGENTS.md: a new save version, a way to it from every older
  one that renumbers the stage, a fixture of the new version; older save types and fixtures are
  not touched. An older game opens with what it had earned and nothing taken away: the same
  aura, heavy probes, seeds, stations, builder and rings. The gates it was not given yet come as
  its totals earn them in the ordinary way after loading (a game whose total or peak flow is
  already past a new gate's threshold gets that gate at once on the first step, told like any
  stage; a game already at the builder gets both). Say in the report how this is done and what
  a loaded old game sees.
- **The web golden.** `fixtures/cycler/golden.json` and everything under `web/` stay as they
  are. The golden test already allows for the app having a stage the web lacks; extend that the
  same way (compare what the web has under its own numbering, or run the golden games with the
  web's ladder), and say which in the report. Replays of the golden games must still match.
- Determinism, replay and previews as AGENTS.md says: a preview runs the same rule as the game.

## Acceptance

- Rules tests: each stage gives what the table says at its total, and (5–8) at its flow; three
  gate seeds are owned at stage 7; three gates out at once each push a probe once a pass, each
  aimed on its own; five stations out with the builder flying; the ending still closes.
- Save tests: every older fixture opens to the renumbered stage with the same things owned; an
  old stage-6 game with a ring under way opens at 8 with the ring as it was; a new-version save
  round-trips; the open-every-fixture test is extended, never loosened.
- App tests beside the pill's and the building tests: the pill shows two then three gate seeds,
  the right chip pulses at stages 3, 5 and 7, the stage announcements read right.
- Screenshots `.task-shot-*.png` (not committed): Tide's pill at stage 3 (one relay, one gate),
  at stage 7 (two relays, three gates), and a system with three gates placed.
- `scripts/ci.sh` passes.
- Report: the ladder as built, how old saves come across, Owner-may-flip (places, thresholds),
  what to try on the phone.
