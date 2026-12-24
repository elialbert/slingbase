---
id: 0028
title: The endgame's rules: the builder, panels that grow into rings, the collapse
owner: slingbase-0028 worker (opus) (coordinator t18f)
depends-on: 0027
model: opus
branch: task/0028-endgame-rules
---

# 0028: The endgame, in the rules

Eli (2026-12-24): "you get to the current end and then you get a new type of ship the size of a
planet; and it converts the first planet you send it to into a section of solar panel - and
eventually you end up converting the system to a dyson sphere... then... new game." He confirmed
the design below the same day. This ticket is `CyclerCore` only (rules, predictor, save, tests);
0029 draws it and 0030 ends the game. Leave the app compiling and playing as before: where a
switch must be exhaustive, do the least that is right.

Today the game runs out at stage 5: after it, ore only makes Tide brighter. The endgame gives
ore somewhere to go. Numbers below are seeds; tune them with the sweep and report what you chose.

## Stage 6: the builder

- A sixth entry in `Cycler.stages`: about 5000 banked, or a peak flow of about 1400.
- From stage 6 Tide has one **builder**: a new `Load` (not a `SeedKind`; it unfolds into nothing).
  It has no slot, like a seed. Flung by an ordinary `launch` action.
- In flight it is a ship like any other (massless). It skims nothing, carries nothing, takes no
  slingshot charge or overdrive, is not pushed by gates (owner-may-flip: gates push it; say which
  you chose and why), and does not hand over or attune. Tank like a seed's (30); thrust slow
  (about 12 u/s²): it is the size of a planet.
- `Cycler.builderRadius`: how big it is, about Tide's drawn radius (10).
- **Arrival.** After each step, a builder within `builderRadius + planet.drawnRadius` of a planet
  that is not home and not yet converted converts it, at any speed, and is gone. This is checked
  before the loss check, so it never "crashes" into the planet it converts. Lowest planet id
  first if two at once.
- **Loss.** Crashing (the star, a converted planet's core, Tide's) or going past `lost`, or being
  retired: it is back at Tide after about 10 s (`builderCooldown`). After a conversion it is back
  after the same wait, while any planet but home is still unconverted. Never more than one.
- **The preview is the flight.** The predictor runs the same arrival rule after each step, as it
  does `gateStep`, and the road ends there. `readPath` says which planet the road converts, so
  the app can mark it. A test pins flight against preview through a conversion.

## Panels and rings

- A converted planet stays in the engine exactly as it was: same body, same rail, same mass and
  core. Every loop, slingshot, Trojan and Lagrange station keeps working. Its slingshot still
  counts. (It is now the hub of its panel.) The `World` never changes because of the endgame.
- State, per converted planet, in the order they were converted: the planet, the step, and
  `built`, the length of panel along its track. It starts as a short arc (about 40 units) centred
  on the hub and grows the same both ways until it is the whole circumference: then the ring is
  closed.
- **Ore grows it.** Every unit of worth handed over (at Tide, a relay or a panel) after a
  conversion also grows the oldest open ring, by `1 / ringCost` units of length (ringCost about 3
  worth a unit: classic Dune's ring about 5000, Atlas's about 7400). What is left over when one
  closes goes on to the next. `total`, `banked`, slots and flow count as before: this is not a
  currency, and nothing is spent.
- **Panels work.** A probe within `panelReach` (about 12) of a ring's track, at an angle the built
  arc covers (the arc turns with its hub), hands over and recharges as at a relay, at the same
  rates, and it counts toward attuning as a relay does. `Haven` gains a case. The arc is a closed
  form of the step: no dictionaries, no sampling, the planets' order.
  `readPath` paints these hand-overs like the others.
- **Home last.** When every other planet's ring is closed, Tide's own ring begins by itself, from
  a short arc at Tide, and grows by the same rule. When it closes the game is **finished**.
- **Finished.** `CyclerState.finished` holds the step. From then on nothing can be launched and
  the rules do no more than keep what flies flying (0030 decides what is shown; a finished game
  must still step, save and load). Actions that can't be done do nothing, as always.
- Events for light and sound: stage 6 (the existing `.stage`), builder launched (`.launch`),
  builder back at Tide, a planet converted (where, which), a ring closed, home's ring begun,
  finished. Deliveries at a panel carry their `Haven`.

## Saves and old games

- A new save version per 0026's rule; older saves load as games with no builder and no panels and
  go on bit for bit. Commit a fixture save of a game mid-endgame (one ring closed, one open, a
  builder in flight) and one finished; the old fixtures and their tests stay.
- `fixtures/cycler/golden.json` and `web/` untouched. Show that the scripted golden game never
  reaches stage 6 (if it does, stop and say so in the report: don't change the fixture).
- Replay: checkpoint + log reproduces an endgame exactly, through conversions and a finish.

## Proved, not hoped

- Extend 0027's sweep (classic plus at least 500 generated seeds, fast): for every planet but
  home, a builder launch within the hand's power (launch Δv, tank, slow thrust) reaches it within
  a few minutes of game time, found with the predictor as a bot would. A draft that fails is
  refused in the generator like the others; report the new refusal rate. **This changes which
  system a seed gives only if a draft is refused for it**: say whether any seed's system changed,
  and keep 0027's generated fixture save loading (a save holds its system and never makes it again).
- A bot plays a whole endgame on classic and on a handful of seeds, from a state at stage 6 with
  a working set of loops (build it in the test however is cheapest), to finished. Report game
  minutes from stage 6 to finished for each, and tune `ringCost` so classic takes about 10 to 15.
  If generated systems with four planets take far longer, scale by one clear rule and say so.

## Acceptance

- Golden untouched and passing; v1 and v2 saves load and go on bit for bit.
- Tests: stage 6 gives one builder; arrival converts and removes it; the arrival is before the
  loss check; a builder lost comes back; a converted planet pulls and slings as before (a
  probe's path past it is bit-identical with and without the conversion, until it meets a panel);
  ore grows the oldest ring and carries over; a probe crossing built panel hands over and
  recharges, and crossing where the arc has not reached does not; home's ring begins and closes;
  finished stops launches; preview equals flight through a conversion and through a panel;
  replay; save round trip mid-endgame and finished.
- The sweep and the bot's numbers in the report.
- `scripts/ci.sh` passes. Nothing new per step that allocates (a copy of the game is made for
  every preview: keep ring state small and in place).
- Report: the numbers chosen, what the sweep showed, Owner-may-flip, what 0029 and 0030 need to
  know (the API they draw from).
