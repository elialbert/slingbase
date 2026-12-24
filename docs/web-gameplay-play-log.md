# Web gameplay experiments: build results and play log

Results of building [the plan](web-gameplay-build-plan.md), 2026-12-22, branch `web/prototype`.
Every stage is **built; phone check pending**: nobody has played these yet, so nothing here says they are
fun. Numbers come from `web/scripts/route-probe.ts` and the tests; the routes are explicit plans that
work, not proven best ones.

## How to open them

Tuning panel (G, or a three-finger tap) → **Experiments**. Or add `?x=` to the page's address: `draft`,
`sortie`, `node`, `risk`, `lanes`. The bare page is the arcade as before. **Try** in the panel holds the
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

## Two toys: cyclers, and flying it (`?x=cycler`, `?x=breathe`)

Built from [toy-cycler-skimming.md](toy-cycler-skimming.md) and [toy-orbit-breathing.md](toy-orbit-breathing.md).
Changed from the specs, each for a measured reason (`scripts/cycler-probe.ts`, `scripts/breathe-probe.ts`; five game minutes a flight):

| Spec | Found | Built |
| --- | --- | --- |
| planets of 4,500 to 18,000 | cycler: 98 in 100 launches lost in 5 min, almost nothing brought home. breathe: a ship left alone lasts about 30 s | Tide 1 (a net, not a well), Dune 2,000, Atlas 6,000, Ember 500. Cycler: 6 in 10 random launches still fly after 5 min, 10 of 12 aimed ones. Breathe: most last all 5 min |
| planets solid at their drawn size | on a flat plane every loop home runs into Tide | only the core is solid; you pass over the rest |
| belt outside Tide only | throws inward met no ore | a second, small belt at 112 to 130 |
| launch up to 22 | the system is left at 16.8; 5 already reaches Dune | up to 14 |
| preview 75 s, aura 42, first slot at 150 | a 3:2 loop comes home at 77 s | 90 s, 50, 70 |
| motes 24 to 36 a stream, in long arcs, 1.6 s flow | riding along met one every 6 s, so only crashing through backwards made a flow | arcs of 120 units, 2.2 s |
| thrust 22 u/s² | two thirds of a second of it leaves the system | 14 |
| inputs through `Session`, scenarios in `scenarios.ts` | both are built round docking, lanes and drafts | a small session of their own, same contract |
| rocks of mass 0.05 | a probe would crash into what it should brush past | rocks ride closed-form tracks and pull on nothing |
| double tap a probe: follow it, and also retire it | one gesture, two meanings | double tap follows, holding still 1.3 s retires |
| a pull starts on the probe; a tap shows its road for 6 s | played on a phone: hard to pick, hard to control. Small moving targets, a thumb over what it steers, and a picture stretched past the visible screen (100vh) | picking lasts; a pull anywhere steers what is picked; the probe nearest the finger always wins, from further off and allowing for a late thumb (a row of probes along the bottom was tried and taken out: touching the probe itself has to work); the canvas is the visible size |

Not built: comet clusters (rocks regrow instead), shepherding asteroids, the fly-then-lock hybrid.

A comfort for tuning by hand: aiming pays about double (112 worth in 5 min against about 65 for a random throw).

Frame rate (`RATE=4 node scripts/fps.mjs "http://localhost:5173/?x=…"`, 390×844 at 2×, CPU slowed 4×): 60 fps, p95 at
most 16.8 ms, with 10 probes and the finger moving, and thrusting beside Dune. A real phone is not measured.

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
8. **breathe**: the five in its spec, §6. Also: joystick or osmos? Is 14 too strong for a short push? Does the camera
   moving by itself help or get in the way?
