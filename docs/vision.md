# slingbase (working title "Gravity")

> Eli's product brief, saved 2026-12-14 and copied verbatim below (the
> product is now named slingbase). Phase 1 (section 9) is the current work;
> its tickets are in `tasks/`.

Working title — iOS gravitational strategy game

## 1. Vision

Build a beautiful, minimalist, deterministic strategy game for iOS based on orbital mechanics.

The game should combine:

* The strategic depth of StarCraft or Go.
* The visual pleasure of a continuously operating physical simulation.
* The visceral sensation of falling, accelerating and moving through gravity.
* The accessibility and natural stopping points of a daily puzzle game.
* The intellectual satisfaction of developing genuine physical intuition.

The player should feel that they are sharpening their mind, not merely consuming entertainment.

The foundational hypothesis is that real physical laws can provide enormous emergent complexity without requiring an elaborate artificial rulebook.

Learn in minutes. Master over years.

## 2. Design principles

### Required

* Entirely deterministic simulation.
* Simple, consistent rules with deep emergent consequences.
* No dependence on reflexes or actions per minute.
* A continuously moving, aesthetically pleasing world.
* Minimal text and reading requirements.
* Intuitive touchscreen interaction.
* Meaningful spatial reasoning and long-term planning.
* Comfortable play sessions of approximately 5–15 minutes.
* Enjoyable to interact with even in the absence of explicit objectives.

### Explicitly avoid

* Random outcomes.
* Cards or decks.
* Clicker mechanics.
* Artificial currencies.
* Elaborate technology trees.
* Extensive tutorials.
* Daily challenges requiring new rules.
* Streaks, engagement manipulation or obligatory daily activity.
* Excessive menus, statistics and resource management.
* Artificial waiting periods.

The game should be intellectually demanding but mechanically relaxing.

## 3. Core simulation

Use two-dimensional Newtonian gravitational physics with a visually rich, potentially 2.5D presentation.

Keep all gameplay and physical movement on a single plane. This makes trajectories, spatial relationships and touchscreen manipulation substantially easier to understand.

The simulation should eventually support:

* Elliptical and circular orbits.
* Escape trajectories.
* Multiple gravitational bodies.
* Gravity assists.
* Orbital resonances.
* Gravitational capture.
* Chaotic three-body interactions.
* Momentum and impulse.
* Collisions or close encounters.

Physical realism is desirable wherever it contributes to interesting, intuitive gameplay. Absolute astronomical realism is not required. Distances, object sizes, masses and timescales may be adjusted for playability.

Separate simulation state entirely from rendering and wall-clock time.

Identical initial states and identical inputs should produce identical outcomes.

## 4. Interaction model

The primary interaction should be directly manipulating objects and their movement.

### Impulse gesture

Select a spacecraft or other controllable object.

Drag to specify a thrust vector. While dragging, display a continuously updated prediction of its future trajectory.

Release to commit the impulse.

The experience should resemble manipulating a physical object rather than issuing a command through a menu.

The thrust gesture is a slingshot: pull back from the ship and it thrusts the opposite way (chosen over direct dragging by the owner, 2026-12-15).

### Time manipulation

The player should be able to:

* Pause.
* Resume.
* Accelerate time.
* Slow time.
* Rewind.
* Preview hypothetical futures.
* Undo interventions.

There should never be a strategic disadvantage to spending time thinking.

In competitive gameplay, rewind and previews may be restricted to uncommitted decisions.

### Navigation

* Pinch to zoom.
* Drag empty space to pan.
* Tap objects to select them.
* Lock the camera onto moving objects.

Avoid precise or awkward gestures that require significant dexterity.

### Reference frames

A particularly important experimental feature.

Allow the player to select an object as the frame of reference:

* Sun-centered.
* Planet-centered.
* Spacecraft-centered.
* Free camera.

When observing a planet-centered frame, the planet remains stationary while the rest of the universe moves around it.

When observing a spacecraft-centered frame, the player experiences the spacecraft falling, accelerating and swinging around other bodies.

Changing reference frames should feel seamless and visually compelling.

## 5. Visual and sensory direction

The game should feel like an interactive scientific instrument crossed with a beautiful kinetic sculpture.

Visual characteristics:

* Dark, restrained backgrounds.
* Luminous but understated orbital trails.
* Beautifully illuminated spherical planets.
* Atmospheric halos.
* Subtle starfield parallax.
* Smooth, continuous motion.
* Clear distinctions between past and predicted trajectories.
* Minimal interface chrome.
* Elegant typography.
* Smooth transitions between reference frames and zoom levels.

Use subtle haptics when committing impulses or achieving significant physical events.

Consider restrained, generative ambient sound responsive to gravitational movement, velocity or proximity.

Avoid cartoonish spaceship aesthetics, busy dashboards and conventional mobile-game visual clutter.

The simulation itself is the artwork.

### Theme: robots (Eli, 2026-12-14)

The player is a central planning AI that teaches robot ships to fly orbital transfers and logistics missions. Robots fit the physics: real transfers take months or years and sharp burns pull high g, which suits patient machines, not human crews. Crashes are setbacks, not tragedies, so experimenting stays guilt-free.

Keep the theme minimal. It shows in ship shapes, names, sounds and haptics, never in story text, cutscenes or extra rules.

## 6. Potential game A: Orbital Logistics

A peaceful strategy game about constructing a functioning interplanetary economy.

### Core loop

1. Identify resources distributed throughout a gravitational system.
2. Establish trajectories for spacecraft to collect and transport those resources.
3. Deliver resources to planets or stations.
4. Use delivered resources to construct additional infrastructure.
5. Gradually develop a more efficient and sophisticated autonomous network.

### Minimal proposed rules

* Asteroids and other bodies contain material.
* Ships carry material.
* Moving ships requires energy.
* Delivered material can construct ships or stations.
* Gravity governs movement.

Start with one resource type and one spacecraft type. Introduce additional types only if they produce substantially more interesting decisions.

### Strategic depth

Orbital logistics should be fundamentally different from ordinary resource transportation.

The nearest resource is not necessarily the cheapest to reach. Orbital alignment, velocity, timing and available energy determine the true cost of transportation.

Interesting decisions might include:

* Whether to take a fast, expensive route or a slow, efficient one.
* Where to establish a permanent collection station.
* How to exploit recurring orbital alignments.
* Whether to concentrate or distribute infrastructure.
* How to create reusable transportation routes.
* Whether to spend resources expanding production or improving transportation efficiency.

### Automation is essential

The player should not have to manually pilot every ship.

A successful transportation route should be convertible into a standing order. Ships should be able to perform routine transportation autonomously, subject to the same physical and resource constraints.

The player designs the system rather than performing its labor.

### Persistent world

A mature logistics system should be enjoyable simply to observe.

Dozens or hundreds of small spacecraft travel through the solar system, collecting and delivering resources.

Opening the app should feel somewhat like looking into an aquarium or watching an elaborate mechanical clock.

Persistent simulation does not imply compulsory offline progression. The player should never feel obligated to check in periodically.

### Possible objectives

* Deliver a specified quantity of material using minimal energy.
* Establish a sustainable transportation network.
* Maximize production within a fixed simulated period.
* Supply multiple planets from limited resources.
* Build a functioning economy with the fewest ships.

This direction emphasizes optimization, engineering, physical intuition and the aesthetic pleasure of autonomous systems.

## 7. Potential game B: Orbital Go

A minimalist adversarial strategy game played within a gravitational system.

The ambition is to create something closer to an abstract strategy game than a conventional space warfare game.

### Core premise

Two players compete within the same deterministic gravitational universe.

Both obey identical rules and have access to identical types of objects.

Players alter the system through small, limited interventions, after which simulated time advances.

The consequences of those interventions may take several turns to fully unfold.

### Proposed initial rules

* Each player controls a small number of spacecraft.
* Neutral resource bodies orbit within the system.
* On each turn, a player may apply a limited impulse to a spacecraft or deploy a new spacecraft.
* Spacecraft capture resources by passing sufficiently close to them.
* Captured resources provide additional energy or production capacity.
* Time advances by a fixed amount between turns.

These are provisional mechanics, not final commitments.

### Potential strategic depth

* Anticipating future positions rather than current positions.
* Timing interception and resource capture.
* Blocking an opponent's access to resources.
* Committing to long-term trajectories.
* Exploiting gravitational wells.
* Creating threats that take several turns to materialize.
* Trading immediate resource acquisition against future positioning.
* Investing in additional spacecraft versus improving existing trajectories.

The goal is to reproduce some of the strategic tension of Go or StarCraft without memorizing large numbers of rules.

### Turn structure experiments

Consider two approaches:

**Alternating turns:** One player commits an intervention, time advances, and the other player responds.

**Simultaneous turns:** Both players commit interventions independently, then time advances and both interventions are resolved.

Simultaneous turns may better represent competing physical systems, but alternating turns offer perfect information and simpler reasoning.

Both approaches can be entirely deterministic.

### Important unresolved questions

* What constitutes victory?
* How should resource capture work?
* Should spacecraft physically interact with opposing spacecraft?
* Does the gravitational system create interesting territorial strategy without explicit territorial rules?
* Does trajectory prediction make the optimal move too obvious, or is the game sufficiently complex?
* How many objects can exist before the game becomes visually or cognitively overwhelming?

Do not prematurely add weapons, combat systems, unit classes or technology trees to solve these problems.

The ideal outcome is a game whose strategic depth comes almost entirely from physics, timing and resource competition.

## 8. Daily puzzles

Both game directions could eventually support daily challenges.

Every player receives the same deterministic initial conditions and objective.

Examples:

* Reach a particular planet using the least energy.
* Collect all five resource bodies.
* Deliver material within a fixed number of turns.
* Establish three sustainable transportation routes.
* Outmaneuver an opposing spacecraft.
* Escape a gravitational system with limited thrust.

All daily puzzles must use existing, familiar mechanics.

The player should be able to open a puzzle and immediately understand what to do without reading explanatory material.

Optional educational content can explain the actual physical principles demonstrated by a completed puzzle. This should be a reward or supplement, never a prerequisite.

The app may eventually incorporate real astronomical events or current scientific developments into its scenarios, provided doing so does not introduce new gameplay rules.

## 9. Development strategy

### Phase 1: The gravity toy

Do not build a complete game.

Build an exceptionally satisfying interactive gravitational simulation.

Required functionality:

* Native iOS application.
* Two-dimensional gravitational simulation.
* A central star, several orbiting bodies and controllable spacecraft.
* Touch-based impulses.
* Real-time trajectory prediction.
* Pause, resume and variable simulation speed.
* Rewind or state restoration.
* Pan and zoom.
* Object-centered reference frames.
* Beautiful, smooth rendering.

No economy, opponents, progression, accounts, achievements or tutorials.

The initial application should open directly into a moving gravitational system.

The user should be able to begin experimenting immediately.

### Phase 2: Physics and interaction refinement

Experiment with:

* Different physical scales and time compression.
* Trajectory prediction lengths.
* Thrust gesture mechanics.
* Different levels of gravitational complexity.
* Camera behavior.
* Haptics.
* Orbital trails.
* Visualizing velocity and available energy.
* Multiple spacecraft operating simultaneously.

Determine which interactions are intrinsically enjoyable and which feel like work.

Open question from Phase 1 play (Eli, 2026-12-14): close-in mechanics such as landing on a body or docking with a station or another ship are missing, and the toy is weakest there. How they work (a capture radius, matching velocity within a tolerance, a dedicated close-range view) is not decided yet.

#### Brainstorm (2026-12-15): Lagrange points, rendezvous and docking

> **Brainstorming only. Nothing in this subsection is decided.** It records
> a coordinator/Eli conversation so the ideas aren't lost. None of it is a
> task until Eli picks it up. It may feed the Phase 3 logistics experiment.

**Lagrange points.** In the ideal circular restricted three-body problem, every
planet–star pair has five points where the two gravitational pulls combine
to balance the centrifugal acceleration in the co-rotating frame, so an
object keeps pace with the planet.

* L4/L5 sit 60° ahead of and behind the planet on its orbit. They are stable
  when the planet is under about 1/25 of the star's mass (Routh's criterion,
  μ < 0.0385). Atlas is 1/400 of the star, so the mass ratio allows Trojans. This
  engine would not yet show them: the demo pins the star, so there is no
  recoil or frame treatment, and classical triangular equilibria assume
  mutually orbiting primaries. Trojans would need a recoiling star or an
  equivalent treatment, plus validation.
* L1/L2 sit either side of the planet at about its Hill radius (≈ 32 units
  for Atlas). They are unstable, so holding station there costs small
  correction burns.
* L3 is on the far side of the star and is weakly unstable.

Possible uses:

* L4/L5 as free parking: depots and storage that cost no fuel to hold.
* A few seeded Trojan asteroids to show it off.
* L1/L2 as gateways that cost fuel to hold.
* Live markers for the selected planet's five points.
* Optionally, a frame that co-rotates with the planet, so tadpole orbits
  read clearly.

**Rendezvous and docking.** Asteroids have almost no gravity, so docking is
rendezvous: the same place, at the same velocity, at the same time. The final
approach is far too small to see in the system view. One idea that fits the
robot theme is that the player plans and the robots handle the last metres.

* A docking envelope per ship: within D units, at relative speed under V.
* The closest-approach readout (0015) gains relative speed and shows when a
  planned path ends inside the envelope.
* Auto-dock on entry, costing Δv equal to the remaining relative speed. This
  rewards precise planning.
* A docked ship and its target move as one. This needs small asteroid masses,
  so that pushing one costs more fuel than flying the ship alone. It would
  enable tug and delivery missions.
* Maybe later: a target-centred proximity view where the player plans the
  terminal approach (Clohessy–Wiltshire relative motion), as its own puzzle
  mode.

**Landing.** Landing could reuse the same envelope at a body's surface. The
speed to cancel is roughly the surface orbital speed, so big planets are
expensive and moons and Lagrange stations become staging points.

**A possible order, if any of it is picked up.** Each step is small enough to
judge for fun before the next:

1. Lagrange markers plus Atlas Trojans.
2. Relative speed and the docking envelope in the approach readout.
3. Auto-dock with its Δv cost, and a docked state.
4. Asteroid masses and tug pushing.
5. One mission ("park an asteroid at Atlas L5") as the first logistics test.

### Phase 3: Two small gameplay experiments

Using the same engine, implement two deliberately minimal game modes.

**Logistics experiment**

One spacecraft, several resource bodies, one destination and a finite energy budget.

The objective is to deliver as much material as possible.

**Orbital Go experiment**

Two players, several spacecraft, neutral resources and a limited number of turns.

The objective is to capture more resources than the opponent.

Do not expand either mode substantially before comparing their fundamental gameplay.

### Phase 4: Choose a direction

Evaluate which mode offers:

* More interesting decisions.
* Lower cognitive overhead.
* Greater replayability.
* Better short-session gameplay.
* More satisfying physical movement.
* Greater opportunities for emergent mastery.
* Stronger motivation to voluntarily reopen the application.

The two modes may ultimately coexist, but do not assume that both belong in the final product.

## 10. Suggested technical architecture

Prefer a native Swift application.

Initial technologies to evaluate:

* SwiftUI for lightweight interface elements.
* SpriteKit for initial high-performance 2D rendering.
* Metal if more sophisticated rendering becomes desirable.
* A custom Swift gravitational simulation engine.

Do not rely on a generic game physics engine for authoritative orbital mechanics.

### Simulation engine

The simulation should be a standalone, independently testable module.

Responsibilities:

* Body state: position, velocity, mass and radius.
* Gravitational acceleration.
* Numerical integration.
* Application of impulses.
* Simulation advancement.
* Collision or encounter detection.
* State snapshots.
* Deterministic replay.
* Future trajectory prediction.

Start with a fixed simulation timestep and a suitable symplectic integrator, such as leapfrog or velocity Verlet.

Use double-precision coordinates internally.

Initially consider massive celestial bodies and effectively massless spacecraft. This preserves most interesting orbital behavior while simplifying computation.

More expensive mutual gravitational interactions can be introduced later where useful.

### Rendering

Rendering must consume simulation state rather than own it.

Support:

* Smooth interpolation between simulation states.
* Independent rendering and simulation speeds.
* Camera transformations.
* Reference-frame transformations.
* Orbital trails.
* Predicted trajectories.
* Large differences in visual scale.

Aim for a consistently smooth experience on a modern iPhone.

### Prediction

Trajectory previews should run the same simulation logic as committed actions, starting from a cloned state.

A preview should not mutate the authoritative world.

Where necessary, cap preview horizons, reduce visual sampling density or cancel obsolete predictions to preserve responsiveness.

The player's finger movements should produce nearly instantaneous visual feedback.

### Rewind

Use snapshots and deterministic input replay.

The simulation should support restoring prior states and creating alternative futures without requiring the renderer or game rules to understand the implementation details.

### Future game rules

Keep resource collection, production, scoring, turn management and opponent behavior separate from physical simulation.

Both potential game modes should be able to use the same engine without modifying its core responsibilities.

## 11. Initial demo acceptance criteria

The first prototype is successful if:

* The application opens directly into a beautiful, moving solar system.
* A new user can manipulate a spacecraft without reading instructions.
* The predicted trajectory responds smoothly to touch.
* Committed trajectories match their previews.
* Gravity assists and orbital transfers are possible.
* Time can be paused, accelerated and rewound.
* Following a spacecraft through a gravitational encounter feels compelling.
* Changing reference frames is intuitive and visually interesting.
* The application is enjoyable to interact with even without objectives.
* The developer voluntarily reopens the application simply to play with it.

That last criterion is particularly important.

## 12. Non-goals for the initial prototype

* Multiplayer networking.
* AI opponents.
* LLM integration.
* Current-events integration.
* Monetization.
* User accounts.
* Cloud synchronization.
* App Store distribution.
* Procedural level generation.
* Real astronomical datasets.
* Three-dimensional gameplay.
* Comprehensive scientific accuracy.
* A complete resource economy.

## 13. Product philosophy

Do not build an educational application disguised as a game.

Do not build a conventional strategy game decorated with orbital mechanics.

Build a genuinely pleasurable physical toy whose underlying laws are sufficiently rich to support deep strategic gameplay.

The physics should provide the complexity. The interface should provide the pleasure. The game rules should provide only the motivation.

Make the toy before making the game.
