# Web gameplay experiments: build results and play log

Results of building [the plan](web-gameplay-build-plan.md), 2026-12-22, branch `web/prototype`.
Every stage is **built; phone check pending**: nobody has played these yet, so nothing here says they are
fun. Numbers come from `web/scripts/route-probe.ts` and the tests; the routes are explicit plans that
work, not proven best ones.

## How to open them

Tuning panel (G, or a three-finger tap) → **Experiments**. Or add `?x=` to the page's address: `draft`,
`sortie`, `node`, `risk`, `lanes`. The arcade itself (`?x=arcade` now) is as before. **Try** in the panel holds the
switches worth comparing; ↺ means it restarts.

From preset 2 on, **only a body you tap catches you**. While planning, tap the rock (or home); the brackets
show what can be chosen.

## Results by stage

| Stage | Preset | What it is | Measured |
| --- | --- | --- | --- |
| 0 | all | small lab: Tide (home), Dune (gravity only), a near rock and a rich rock | layout kept as seeded |
| 1 | `draft` | plan with the clock stopped, drag anywhere, launch with a button | full thrust in 8 directions near every edge, by drags of 90 px |
| 2 | `sortie` | one 40 tank home to home, every landing paid | see the routes below |
| 3 | `node` | one later burn, placed and slid on the path | 13.1 → 6.0 fuel and 51.0 → 47.2 s from the same departure |
| 4 | `risk` | as 3, with retry from the last departure | near + rich in one trip: 29.9 fuel; as two trips: 53.1 |
| 5 | `lanes` | taught loops flown by up to 3 robots, fuel and ore sharing one bay | 15 min: near loop 145 worth, rich loop 394 |

### Routes in the lab (40 tank, seconds of flight, fuel with landings)

| Trip | Out | On | Home | Total fuel | Worth |
| --- | --- | --- | --- | --- | --- |
| near and home | 4.5 / 18 s | | 21.7 / 46 s | 26.2 | 10 |
| rich and home | 6.9 / 23 s | | 20.1 / 41 s | 27.0 | 20 |
| near, rich, home | 4.5 / 18 s | 1.6 / 31 s (later burn) | 23.8 / 38 s | 29.9 | 30 |
| **the trap**: near, fast | 19.3 / 10 s | | cheapest found 21.7, 20.7 left | not home | 0 |

Round Dune: 5 Δv out, then 5 Δv at 22.0 s as it passes, reaches the near rock. The same burn a second
earlier or later misses it. Splitting a burn into two in a row (the control) helps nothing.

## Changed from the plan's seeds, and why

- **Lanes: tank 50, bay 35** (plan: 40, 30). Robots spend more than a taught trip. Measured rich loops need
  40-44, so on 40 no robot could ever fly one.
- **Lanes: a robot per 10 worth, launch nudge 3 Δv** (plan: none given; arcade: 6). With 6 the loop study only
  finds rich loops it can't afford.
- **Lanes: a loop is studied before robots take it**: 7 s for the near loop, 42 s for the rich one. The work is
  a fixed few slices a step, so no step is ever held up, whatever the phone.

## Found on the way

Two faults in the robots' autopilot, corrected only for the experiments so that the arcade plays as before:

- The launch check counts *crashing into* the destination as arriving. The arcade's code
  has the same flaw; how often it shows there was not measured.
- In flight, robots look 2 s past the taught time and "correct" a slower arrival that was on its way in.

If the arcade's robots are kept, both are worth correcting there too.

## After the first play (2026-12-22)

| Reported | Cause | Now |
| --- | --- | --- |
| stuck: can't cancel, can't launch | the browser sends no click for a tap right after a quick drag; a later burn of nothing, one touching the first, or a burn already running kept the launch off without a word | buttons act on the finger's lift; those plans launch; otherwise a line says why |
| planet path flickers while editing | with the shift view on and no burn yet, the marks along the path were cleared and remade every few frames | steady |
| later departure from home shows too little fuel | the preview knew only the next step's refuelling | all of it, exact |
| opening and cancelling on a fleet robot takes it over | the take-over was logged on opening, and on a tap | only a launch takes over |
| a 268 ms freeze when a study was due | whatever was left was done in one step | a fixed few slices a step |
| a near-zero burn leaves home free | on purpose: home's launcher pays the climb, the burn picks the direction | kept, and drawn as a dashed arrow with its size |
| the return problem shows too late | nothing said what coming home costs | the least any trip took home from there, by the landing |

The fair fleet comparison asked for (same moment, same rock, one robot, 45 min; a taught loop against the same
plus a better way home, flown by hand) first showed robots stopping for good after about 15 minutes. Fixed:

- A robot leaves home only if the trial of that very launch lands with enough to come back.
- A better lane replaces an older one only once robots have flown it in trials and earned as much. Some trips
  only a hand can fly, and they used to push out lanes the robots flew well.
- On a rock, a robot tries harder after each missed window, and turns to another lane home it can afford.

Result: hold 11 → 15 ore, delivered 143 → 195 in 45 min.

## Pick the trip, not the burn (`?x=trips`)

Asked for after play: dragging a burn pixel by pixel is hunting for a green marker, not a decision. Here the player
picks a rock and slides the moment to be there; the game finds the departure and the burn. The bars show what each
arrival carries: sooner costs fuel, and fuel takes room from ore. It is only launched if a way home is left.

- **Robots** do the same: not the player's inputs again, but a trip of about the same length, found afresh each run and
  flown in the engine, out and back, before they leave.
- **Growth**: one robot for the first 30 worth sold, each next one dearer, up to 24. Rocks run dry, so new ones must be
  opened. A rock's card has a − / ＋ for its share of the fleet.
- **Lighter planets and a launcher** that gives the first 16 u/s for nothing: with home's old escape speed most
  arrivals had no trip.

Fleet run without a screen, 14 min (`scripts/fleet-run.ts`): two near rocks give 19 robots and are empty by minute 9;
three richer ones give 23 robots by minute 5 and are empty by minute 11. No crash, no refused landing.

`fps.mjs` with `?x=trips`: a fleet of 20 runs at 60 fps unslowed; slowed 4×, 49 fps (one 400 ms frame). Finding
the first trip takes 0.7 s, and 3 s slowed 4×, with stutter (23 fps) while it looks.

Not in it yet: stations at Lagrange points, and a reward for changing a trip at the last minute.

## Cycler, the game

Cycler is the web prototype's game now: the bare page opens it, and the arcade is at `?x=arcade`. The second toy
(breathe: fly one ship, thrust to reshape its orbit) was built beside it and taken out; cycler's verb was the
one that was fun on its own.

Built from [toy-cycler-skimming.md](toy-cycler-skimming.md). Changed from the spec, each for a measured reason
(`scripts/cycler-probe.ts`; five game minutes a flight):

| Spec | Found | Built |
| --- | --- | --- |
| planets of 4,500 to 18,000 | 98 in 100 launches lost in 5 min, almost nothing brought home | Tide 1 (a net, not a well), Dune 2,000, Atlas 6,000. 6 in 10 random launches still fly after 5 min, 10 of 12 aimed ones |
| planets solid at their drawn size | on a flat plane every loop home runs into Tide | only the core is solid; you pass over the rest |
| belt outside Tide only | throws inward met no ore | a second, small belt at 112 to 130 |
| launch up to 22 | the system is left at 16.8; 5 already reaches Dune | up to 14 |
| preview 75 s, aura 42, first slot at 150 | a 3:2 loop comes home at 77 s | 90 s, 50, 70 |
| inputs through `Session`, scenarios in `scenarios.ts` | both are built round docking, lanes and drafts | a small session of their own, same contract |
| rocks of mass 0.05 | a probe would crash into what it should brush past | rocks ride closed-form tracks and pull on nothing |
| double tap a probe: follow it, and also retire it | one gesture, two meanings | double tap follows; retiring is a button of its own (below) |
| a pull starts on the probe; a tap shows its road for 6 s | played on a phone: hard to pick, hard to control. Small moving targets, a thumb over what it steers, and a picture stretched past the visible screen (100vh) | picking lasts; a pull anywhere steers what is picked; the probe nearest the finger always wins, from further off and allowing for a late thumb (a row of probes along the bottom was tried and taken out: touching the probe itself has to work); the canvas is the visible size |

Not built: shepherding asteroids, the fly-then-lock hybrid.

A comfort for tuning by hand: aiming pays about double (112 worth in 5 min against about 65 for a random throw).

### Selection and control, second pass

Played on a phone, picking and steering were still unclear. What was wrong, and what it is now:

| Found | Now |
| --- | --- |
| the ring that showed a pick closed and vanished in half a second; after that all probes were the same dot | the picked probe keeps a turning reticle (with a tick ahead and a shorter one behind, its skim reach, and its nudge fuel), and everything else dims to 40% |
| all probes looked alike | five colours in turn, on the dart's edge, its halo, its wake, its reticle and the pill; heavy probes gold |
| launching from Tide left an old probe picked, so the next drag nudged it | a hand on Tide lets go of the picked probe |
| with something picked, every drag on empty space steered it, even long after | a pick lapses by itself: 4 s after a nudge, 12 s untouched. Steering from anywhere stays, for as long as the reticle shows |
| the pull's band was drawn at the probe, away from the thumb, with nothing showing which way the push went | the band is under the thumb (a ring where the pull began), and an arrow at the probe shows the push, longer the harder |
| a thumb resting on a probe for 1.3 s retired it | a finger on a probe only ever picks it. A pill at the bottom while one is picked: ✕ lets go, the red button held half a second retires |

### The look, second pass

Still baked sprites and plain strokes, no shadowBlur: threads of light from a probe to each rock it is skimming
and to Tide while it hands over; probes as darts with wakes that warm from their own colour to gold as the hold
fills; light running down the previewed road at the probe's own pace, and a ghost of Tide at each pass home; a
nebula wash behind the stars; dust rings (one picture each) under faceted, turning rocks that glint; a tilted
ring round Atlas; a lens round Dune and Atlas that shimmers when a probe whips through.

### What unfolds

Minute ten was minute one with more probes. Added, all as rules that replay (tests in `test/cycler.test.ts`):
comets (a closed-form parabola each, so a preview sees one coming), attunement after three untouched loads
home, a slingshot's 15 s of doubled skimming, and four stages by what Tide has banked (a wider aura, a relay
at Dune's L4, heavy probes, a relay among Atlas's trojans). The numbers (`CYCLER.stages`, comet ore and
grade, the relay radius, the heavy probe's hold and reach) are first guesses and not yet tuned by play.

Played, and changed: the violet trojans seemed to do nothing, because a probe reaches them with a hold already
full from the outer ring; a full hold now trades up (richer ore pushes out what it held). Previews showed a
comet's dust before the comet was in the system, with nothing on screen to explain it; now only a comet that is
here is read, and a ghost of it is drawn where the path meets it. The pill was two buttons and little else; it
now reads out the probe (hold and how rich, nudge fuel, loads toward attuning, worth brought home).

Frame rate (`RATE=4 node scripts/fps.mjs`, 390×844 at 2×, CPU slowed 4×): 60 fps, p95 at most 16.8 ms, with 10
probes, watching and with the finger moving. A real phone is not measured.


### Building, and a system that sings ([spec](cycler-evolution.md), parts 0 to 2)

The fixed relays at Dune's and Atlas's L4 are gone. In their place, things the player flies out and unfolds:
relay stations and a sling gate, from seeds earned by stage. Tide's intake over the last minute is a rule now
(`flow`), drawn as Tide's light and heard in its chords, and the last two stages can come from it. Tests for all
of it are in `test/cycler.test.ts` (replay, the closed-form orbit against the engine's, a previewed road through
a gate and past a relay against the flight, sample for sample).

**The controls**, which were the hard part on a phone:

| Question | What was built |
| --- | --- |
| how do you say "fling a seed, not a probe" with no menu? | tap Tide: its pill holds a chip for each thing it can fling. Tap one and it stays chosen (drawn at Tide, bigger, ringed) until flung or changed |
| a seed spent by a reflex launch | nothing is ever chosen for you. When a seed arrives Tide comes to hand with its pill up and the new chip pulsing for 7 s; the next launch is still a probe |
| heavy probes were forced on every fourth slot | still the default when one is due (the gold pip), and the dart chip, tapped, swaps heavy for light |
| a seed has to be caught again to be unfolded, and it is moving | it is picked as it leaves Tide and stays picked until let go of; its pill is the handle |
| unfolding by accident, or retiring instead | unfold is the biggest button, gold, in the middle, held 0.4 s; retire keeps its place at the right end, red, 0.55 s. Where the seed can't settle the button is dim and shakes |
| where will it end up? | a dashed line: the track it would settle on if unfolded this instant. Rings at every L4 and L5; the one in reach lights and the line gives way to it |
| aiming a gate | pick it, pull anywhere: the arrow at the gate is the push. It leans to ahead, out, back, in. It can be turned again whenever |
| a bad placement | a station's pill folds it up (held); the seed is at Tide 8 s later. A seed that crashes or escapes is back in 3 s |

**Departures from the spec's seeds**, and why:

- *The gate's push is an engine `impulse`, with its Δv put in the tank by a `fuel` input the same step.* The
  spec says a `burn`. A burn takes ten steps and its fuel can be taken from under it by a recharge or a nudge in
  between, which would let the flight leave the preview. Both are engine inputs at a step, nothing touches
  velocity directly, and it leaves an attunement alone without a special case.
- *A gate pushes once a pass by remembering the probe is inside it,* not by a cooldown: a probe keeping pace with
  a gate would otherwise be pushed again and again.
- *Previews run the gates' rule through a hook on `Forecast` (`after`, with plain data `tag` for the worker).* The
  rule is one function (`gateStep`) called by the real rules and by every preview after the same engine step.
- *Flow thresholds.* The spec guessed 80 / 150 / 350 / 650 a minute. A bot that only flings the best-looking
  launch for each free slot (`FLOW=1 npx tsx scripts/cycler-probe.ts`) brings 300 to 1100 a minute with ten
  probes, a best minute near 1500. So Tide is fully lit at 1300 (gold rim from 130, second ring from 310, glints
  from 715), the gate seed comes at a best minute of 700 (a little before 1800 is banked), the second relay seed
  at 1100 (minutes before 3200).
- *Seeds have no slot.* A seed in flight doesn't take a probe's place, so building never costs a probe.
- *A light nudge keeps an attunement* (`gentleNudge`, 2.5). Skimming a comet grants nothing extra.
- *Stage 5 is new* (the second relay seed); there is no third.
- *Part 3, the outer system, is not built.* The spec holds it until parts 1 and 2 feel right on the phone.

Not yet tuned by play: the gate's size (22 is a hard shot from Tide; `gateRadius`), its push, the snap reach, the
seed's tank, and how fast the stages come.

Frame rate with both relays and the gate unfolded, Tide fully lit, a probe or a seed in hand: 60 fps, p95 at
most 16.8 ms (`RATE=4 node scripts/fps.mjs`).

## Performance

`RATE=4 node scripts/fps.mjs` (CPU slowed 4×, headless Chrome, 390×844): 60 fps, median 16.7 ms, p95 at most
16.8 ms in every state: editing, sliding and changing the later burn, flying, fast coast, a loop being studied,
robots flying. The arcade measures the same as the build before this work, run side by side (one 33 ms frame
while aiming in both). A real phone is not measured.

## Questions for the phone

Fill in under each as played.

1. **draft**: can you make and revise the burn you meant without fighting your thumb? Too modal?
2. **sortie**: does "how much will I have left when I land?" change the route you pick?
3. **node**: is choosing where to burn more interesting than choosing the launch? Is the handle easy to slide?
4. **risk**: is home-now or one-more a real choice? Does failing make you want to change the plan, or is it a
   chore to repeat?
5. **lanes**: do you notice the fleet doing better after teaching a better loop?
6. **trips**: is choosing when to arrive a real choice, or is the suggested trip always good enough? Is directing
   the fleet fun once there are ten robots? Too fast, too slow?
7. **cycler**: the five questions in its spec, §6. Also: is a weightless Tide missed? Is the pull the right way round
   (`slingshotDrag`)?
8. **cycler, second pass**: can you always tell which probe is in hand? Is 4 s after a nudge the right time for a
   pick to lapse, or does it drop while you are still deciding? Is the retire button found without being told?
   Do comets come too often, and can you actually catch one? Do the stages come at a good pace?
9. **cycler, building**: the three in the spec (does flying a seed out and unfolding it feel good; do you feel
   Tide come alive as the loops are tuned; does threading a gate make you grin). And the controls: is the chip
   on Tide's pill found without being told? Is unfold ever hit by accident, or missed for retire? Can a gate
   be turned the way you mean with a thumb? Is a gate 22 across too small to thread? Does the light nudge's
   notch on the arrow read?
