# Toy 2: Real-Time "Orbit Breathing"

> **Design & build specification** for a direct-control, tactile orbital toy
> (`?x=breathe` in `web/`, later portable to native iOS in `SlingCore/` +
> `Slingbase/`).
>
> **Companion spec:** [Toy 1: Cycler Orbits & Skimming](toy-cycler-skimming.md).
> **Product north star:** [docs/vision.md](vision.md) — especially §1 ("the
> visceral sensation of falling, accelerating and moving through gravity",
> "developing genuine physical intuition"), §4 ("resemble manipulating a
> physical object rather than issuing a command through a menu"), and §13
> ("Make the toy before making the game").
>
> **Built** as `?x=breathe`. Where it differs from this page, and why: [play log](web-gameplay-play-log.md#two-toys-cyclers-and-flying-it-xcycler-xbreathe).

---

## 1. The Core Fantasy

*Osmos* meets *Alto's Odyssey* in a real Newtonian solar system.

Previous prototypes tried to compress an entire 60-second mission into one
frozen drag gesture. That turns flying into a static math puzzle. Instead,
**you fly in real time and watch your orbit breathe directly under your thumb.**

Your ship is always surrounded by its **living orbital ring**—its exact
instantaneous Keplerian ellipse around the star, drawn as a silky, glowing loop
with luminous periapsis and apoapsis beads. The moment you press and nudge with
your thumb:
- Pushing forward at the bottom of your orbit makes the far side of the ring
  **swell smoothly outward** like blowing a luminous glass bubble.
- Pushing backward at the top cinches the ring inward toward the warm star.
- Whipping close past a heavy planet makes the ring shimmer, pivot, and **snap
  wide open** with a gravity-assist surge and resonant bass whoosh.

You don't hunt a future pixel, you don't pause into an editor, and you don't
dock. You **surf gravity**—diving inward to skim solar wind and recharge your
plasma, swelling outward into shimmering comet streams and asteroid rings to
sweep cascading musical chains of glowing dust, and whipping around giant
planets to reach the rich outer reaches.

- **Semi-idle play (zero stress):** Lift your thumb and your ship glides
  gracefully along its current orbit for minutes, chiming softly as it sweeps
  through rings of drifting motes. You only touch the screen for 1–2 seconds
  at an apsis to breathe your orbit into a new shape.
- **Deep strategy (real orbital intuition):**
  1. **The Oberth Effect (felt, never explained):** Diving close to the star
     not only recharges your plasma ring fast—burning prograde right at
     periapsis swells your outer orbit *dramatically* more per drop of plasma
     than burning out in deep space.
  2. **Phase catching (true rendezvous intuition):** Want to catch a rich
     glittering comet cluster ahead of you on the same ring? Dip slightly
     *inside* its orbit so you fall faster and overtake it, then swell back up
     into its stream!
  3. **Gravity assists:** Threading behind Dune or Atlas flings you to the
     outermost ring for almost zero plasma—and threading ahead of them brakes
     you smoothly back inward.
  4. **Flow chains:** Staying inside a shimmering comet stream builds a
     continuous harmonic streak as particles cascade into your wake.

### Explicit Anti-Goals (Do Not Build These in the Toy)

- **No 60-second sniper prediction** and no moving-target catch verdicts.
- **No freeze-frame editing** or Launch/Cancel buttons.
- **No docking / coming to a full stop.**
- **No fuel dead-ends / stranded states.** Running low on plasma just means
  coasting along your orbit (or dipping toward the star / a planet) until your
  solar collector refills it.
- **No text HUD, scores, or dashboards.** Everything reads through glow, ring
  shape, plasma aura, and sound.

---

## 2. The Physical System & Rules

### 2.1 System Geometry (`scenario: 'breathe'`)

A lush, open orbital playground with clear concentric zones and big, playful
gravity wells (`G = 1`, `dt = 1/120`, leapfrog integrator—identical to
`SlingCore` and `web/src/sim/world.ts`).

| Body / Feature | Orbit `r` | Mass `m` | Radius | Role |
| --- | --- | --- | --- | --- |
| **Star** | 0 (pinned) | `270_000` | 18 | Central gravity well. Surrounded by a warm **Solar Recharge Corona** (`r < 115`, strongest near `r = 55–85`) where skimming refills plasma rapidly. |
| **Ember** (Inner Sling) | `110` | `3_500` | 7 | Fast inner planet (`T ≈ 14 s`). Fun quick kick-off sling near the solar corona. |
| **Tide** (Home Ring) | `180` | `5_000` | 10 | Home world. Your ship starts in a clean circular orbit near Tide's radius (not docked—already gliding!). Swinging through Tide's blue aura banks collected stardust in a golden fountain. |
| **Dune** (Mid Sling) | `275` | `8_000` | 10 | Heavy golden planet (`Hill radius ≈ 59`)—a huge, forgiving gravity slingshot right between the inner and outer streams. |
| **Atlas** (Outer Giant) | `410` | `18_000` | 14 | Massive ringed/banded indigo giant (`Hill radius ≈ 115`) with a dramatic gravity lens feel. |
| **Dust & Comet Streams** | `145`, `230`, `335`, `470` | massless (game layer) | visual `2–4` | Four distinct orbital streams of glowing collectible **motes** moving along real circular/elliptical Keplerian rails (not solid obstacles—zero accidental collisions!). |

#### Why Collectible Streams Instead of Tiny Solid Rocks?

- Each stream holds **24–36 luminous motes** arranged in **3–4 drifting
  clusters (arcs)** along that orbital ring—like shattered comet tails orbiting
  at real Keplerian speeds.
- Because motes are in *clusters* moving along real orbits, you never have to
  hit one microscopic point, **yet** matching the ring's orbit and phasing your
  ship into a dense cluster creates an incredible 4-second cascade of
  harvesting chimes!
- Outer streams are rarer and richer:
  - Inner Ember Stream (`r = 145`): warm amber motes (value 1)
  - Mid Belt Stream (`r = 230`): bright gold motes (value 2)
  - Outer Drift Stream (`r = 335`): electric cyan motes (value 4)
  - Deep Comet Arc (`r = 470`, slightly eccentric `e = 0.15`!): luminous
    violet-white motes (value 8)

### 2.2 Continuous Real-Time Thrust & Determinism

The ship must remain 100% deterministic and bit-identical on replay:
- **Never** mutate `ship.vx / ship.vy` directly from touch handlers.
- Instead, while the player's thumb is down and outside the dead zone, the app
  computes the desired unit thrust direction `(ux, uy)` and throttle `0..1`,
  and emits quantized micro-`burn` engine inputs every **`THRUST_CADENCE = 6`
  sim steps** (`0.05` game seconds = 20 Hz) via `Session.commitInput`:
  - `dv = maxThrustAccel * throttle * (THRUST_CADENCE * dt)` (seed:
    `maxThrustAccel = 22` u/s², so full throttle delivers `1.1` Δv per 0.05s
    slice—silky smooth, visibly swelling the orbital ring within half a second
    without feeling twitchy!).
  - Duration of each micro-burn equals `THRUST_CADENCE * dt`, so thrust is
    seamless and continuous across step boundaries, with zero burn overlap
    conflicts.
- **Gentle focus slow-mo:** While the thumb is actively thrusting, smoothly
  ease simulation playback speed from `1.0×` down to `thrustTimeScale = 0.55×`
  (configurable `0.35–1.0×`), and smoothly ease back to `1.0×` on release. The
  world never freezes; it just leans in with you like bullet-time breathing.
  (This is playback rate only—fixed `dt = 1/120` never changes.)

### 2.3 The Plasma Ring (Fuel That Flows, Never Traps)

Your ship has a glowing cyan **Plasma Ring** around it (`maxPlasma = 30` Δv):
- **Thrusting** smoothly drains plasma equal to Δv spent.
- **Three natural ways to recharge (all pure spatial physics):**
  1. **Ambient trickle:** Very slow solar trickle everywhere (`0.35` Δv/sec) so
     you are *never* permanently stranded anywhere in the system.
  2. **Solar Corona Skimming:** Inside `r < 120`, recharge rises sharply as
     `solarMaxRate * ((120 - r) / (120 - 45))^2` (up to `12` Δv/sec near the
     warm golden corona!). Your ship's hull glows warm gold and hums with
     energy as you swoop past periapsis.
  3. **Slingshot Surge:** Passing through Dune's, Atlas's, or Ember's gravity
     well (`d < planet.radius * 6`) surges plasma rapidly (`+6` to `+12` Δv
     over the flyby) accompanied by an electric cyan bow-shock!
  4. **Tide Pass:** Swinging past Tide's aura banks your glowing collected
     stardust tail and tops up plasma smoothly (`+8` Δv/sec).

### 2.4 Harvesting, Flow Streaks & Optional Asteroid Shepherding

#### Core Loop (v1 Toy — Build First)
- **Magnet sweep:** Whenever your ship passes within `sweepRadius = 20` units
  of an active mote in a stream, the mote detaches from its rail and arcs
  magnetically into your ship's glowing wake, triggering a harmonic chime and
  adding to your **trailing stardust ribbon** (visualized as luminous beads
  dancing in your ship's tail—zero numbers needed).
- **Flow harmonic:** Collecting motes within `1.6` game seconds of each other
  steps up a gentle pentatonic scale and widens your magnet halo subtly (up to
  `+35%` at a 8-mote flow chain), rewarding smooth orbital matching over
  jagged crossing.
- **Banking at Tide:** Swinging within `deliveryRadius = 42` of Tide streams
  your glowing tail beads into Tide in a dazzling golden shower, lighting up
  Tide's atmospheric rings (and subtly expanding Tide's orbital halo).
- **Stream regeneration:** Harvested motes gently re-condense in their cluster
  45 seconds later (with a soft twinkle fade-in) so the system stays an
  endless, hypnotic playground.

#### Stretch Toy Mode (v2 — Only After v1 Feels Incredible): "Gravity Shepherding"
- Add 2–3 small **capture-able glowing asteroids** drifting in eccentric outer
  orbits. Holding a second finger (or flying closely alongside within `18`
  units at low relative speed `< 12` u/s) engages a **luminous tractor tether**
  so your ship's thrust gently pulls the asteroid's orbit too—letting you
  shepherd whole asteroids into a permanent shimmering ring around Tide!

---

## 3. The Living Orbit Visual (The Secret Sauce)

This is the single most important thing to nail in Toy 2. The player must *see*
and *feel* orbital mechanics instantaneously without a 60-second forecast lag.

### 3.1 Dual-Layer Real-Time Orbit Display

Compute **every single frame in < 0.05 ms** (pure closed-form math—zero worker
latency, zero stutter!):

1. **Instantaneous Osculating Kepler Ellipse (`web/src/sim/osculating.ts`):**
   From the ship's current heliocentric state `(r, v)` and `μ = G * M_star`:
   - Specific angular momentum `h = x·vy - y·vx`
   - Specific orbital energy `ε = (v²)/2 - μ/|r|`
   - Eccentricity vector `eVec = ((v² - μ/|r|)·r - (r·v)·v) / μ`, `e = |eVec|`
   - Semi-major axis `a = -μ / (2ε)` (when `e < 1`, elliptical)
   - Periapsis angle `ω = atan2(eVec.y, eVec.x)`, periapsis distance
     `r_p = a(1 - e)`, apoapsis distance `r_a = a(1 + e)`.
   - Sample 96 points analytically around the ellipse (or hyperbola branch when
     `e ≥ 1`) in microseconds!
   - **Draw it as a silky, glowing breathing loop:**
     - Brightest ahead of the ship, fading softly behind it around the 360°
       loop.
     - Crisp luminous **periapsis bead** (`r_p`, warm gold) and **apoapsis
       bead** (`r_a`, cool ice-blue) sliding smoothly around the loop as you
       thrust!
     - If `r_p < star.radius * 1.15` (you're about to plunge into the star!),
       tint the diving arc warm crimson-orange so you feel the danger
       immediately.
2. **Short Local Gravity-Bend Ribbon (8–12s Real Physics):**
   Because planets (Ember, Tide, Dune, Atlas) bend your path locally, run a
   tiny, ultra-fast **10-second** numerical forecast (`1200` steps—under 0.3 ms!)
   and overlay it over the first stretch of the Kepler ring whenever a heavy
   planet's pull exceeds `8%` of the star's pull (or smoothly blend it in!).
   - *Result:* In open space, your Kepler ring is buttery-smooth, instant, and
     closed. As you approach Dune or Atlas, you literally see the front of your
     path **bend smoothly into the planet's gravity well** and then snap onto a
     brand-new giant Kepler ellipse as you exit!

### 3.2 Thumb Control Schemes (Build Both Behind One Live Toggle)

Because thumb feel is deeply personal on a phone, implement both control feels
behind one toggle (`controlStyle: 'joystick' | 'osmos'`) so Eli can compare
them in 30 seconds:

#### Mode A (Default): **Floating Thumb-Stick Anywhere + Prograde Detent**
- Touch **anywhere** on screen and drag gently (`> 10` CSS px dead zone, max
  throttle at `75` CSS px) to thrust continuously in the drag direction.
- Your thumb never has to sit on top of the ship, so your finger **never blocks
  the artwork**!
- Draw a minimal, whisper-faint luminous **compass halo** around your ship
  while thrusting, with two tiny glowing notches at the ship's instantaneous
  **prograde** (forward along velocity) and **retrograde** (backward) angles.
- **Soft Prograde/Retrograde Detent:** When your drag angle is within `±12°` of
  prograde or retrograde, smoothly magnetize the thrust angle toward the exact
  tangent (`progradeSnap = true`, subtle haptic tick on lock).
  - *Why this is huge:* In real orbital mechanics, 85% of graceful flying is
    pure prograde/retrograde burns at apsides. The detent makes clean orbit
    breathing effortless with one sloppy thumb on a moving train, while pulling
    past `12°` still gives smooth 360° radial thrust whenever you want it!

#### Mode B (Compare Toggle): **Pure *Osmos* Touch-Behind**
- Touch and hold anywhere in the world; thrust pushes **away** from your finger
  relative to the ship (as if ejecting plasma toward your finger). Distance from
  ship scales throttle smoothly.
- Zero abstract joystick—pure spatial push—great to A/B test against Mode A!

#### Camera & Multi-Touch
- **Auto-Framing Camera (Default):** Camera smoothly follows the star-centered
  system at a comfortable zoom that keeps both your ship and your current
  orbital ellipse framed gracefully (gentle spring-damped zoom—never jarring!).
- **Two-finger pinch/pan:** Temporarily overrides auto-framing so you can zoom
  right in on a Dune slingshot or zoom out to the whole system; double-tap
  empty space to re-engage smooth auto-framing.
- **Ship-Centered / Planet-Centered Frame Toggle:** Double-tap any planet (or
  the ship) to smoothly transition reference frames ([vision.md §4](vision.md#L127-L143)),
  letting you experience falling around Atlas or watching the solar system spin
  around you!

---

## 4. Visual & Sensory Direction (The "Flashy, Satisfying" Bar)

Every touch must feel like stroking a musical instrument made of light and
gravity.

### 4.1 Visual Polish (60/120fps, Zero `shadowBlur`)

Use the same pre-baked additive glow sprites (`globalCompositeOperation =
'lighter'` in web canvas, `SKBlendMode.add` in SpriteKit) and zero-GC particle
pool as Toy 1:

- **The Breathing Orbit Ring:** Draw in 2 passes—a wide, faint additive aura
  (`w: 6px, a: 0.14`) under a razor-sharp luminous core (`w: 1.5px, a: 0.85`).
  As your thrust changes orbital energy `ε`, briefly brighten the expanding
  side of the ellipse so you *visually feel* the energy pouring into the far
  apoapsis!
- **Solar Corona:** Warm volumetric layered glow around the star with slow
  drifting corona rays; as your ship dives inside `r < 120`, golden solar-wind
  sparks visibly wash *past* your ship and into your plasma ring.
- **Ship & Plasma Thruster:**
  - Crisp luminous dart oriented cleanly along velocity (or thrust direction
    while burning).
  - Surrounding **Plasma Ring** (smooth glowing arc around the ship showing
    current fuel; turns warm gold while solar-recharging, electric cyan during
    slingshot surge).
  - Lush **continuous plasma plume**: bright white-cyan core jet + trailing
    ember sparks inheriting ship velocity (`particles.ts`).
- **Stardust Tail:** Collected unbanked motes orbit tightly behind your ship's
  wake like a comet tail of tiny glowing fireflies—Visually showing how big a
  haul you're carrying without a single digit!
- **Gravitational Gravity-Well Shimmer:** When your ship enters Dune's or
  Atlas's Hill sphere, softly illuminate faint concentric gravity-ripple arcs
  around that planet facing your ship, peaking with an expanding cyan ring at
  periapsis.

### 4.2 Generative Audio & Haptics

Extend `web/src/app/audio.ts`:
- **Dynamic thruster hum:** Continuous silky filtered plasma roar whose pitch
  and brightness smoothly track throttle (`0..1`) and subtly rise in richness
  near periapsis (Oberth feedback!).
- **Solar recharge shimmer:** Warm, airy harmonic chord pad that fades in
  smoothly as `r` drops inside the solar corona (`r < 120`).
- **Mote harvest flow scale:** Ascending **Lydian / Pentatonic** crystalline
  chimes (`C5, D5, E5, G5, A5, B5, C6, D6, E6`) climbing cleanly as your flow
  chain grows—sweeping through a comet arc sounds like running your fingers
  across a cosmic harp!
- **Slingshot surge:** Deep resonant whoosh + warm octave chime right at
  closest approach to Dune/Atlas/Ember.
- **Haptics:** Ultra-light crisp tick when your thumb snaps onto the prograde/
  retrograde detent; gentle pulse on each harvested mote; satisfying thump on
  slingshot peak and Tide delivery shower.

---

## 5. Architecture & Implementation Plan

### 5.1 Engine Contract (Zero Compromises)

- **Physics stays pure:** `World.step`, `dt = 1/120`, leapfrog, ascending ID
  force order, and exact deterministic replay remain untouched.
- **Continuous thrust = quantized logged burns:** Every 6 sim steps while the
  thumb is down, emit one standard `burn` input through `Session.commitInput`.
  Replaying the session log reproduces the exact flight bit-for-bit.
- **Analytic Kepler ring is pure read-only math:** `web/src/sim/osculating.ts`
  takes `(x, y, vx, vy, mu)` and returns orbital elements (`a, e, omega, rp,
  ra, h, energy, period`)—useful in both `web/` and `SlingCore/` (Swift)!
- **Game rules stay in `web/src/game/breathe.ts`:** Collectible mote streams,
  flow chains, solar recharge, slingshot surges, and Tide banking live strictly
  above `World.step`.

### 5.2 Files to Add / Touch (Web Prototype)

| File | Responsibility |
| --- | --- |
| `web/src/sim/osculating.ts` | Pure double-precision osculating orbital element solver (`elementsOf`, `sampleOrbit`) for ellipses and hyperbolas, handling near-circular (`e ≈ 0`) and parabolic (`e ≈ 1`) edge cases cleanly without NaNs. |
| `web/src/game/breathe.ts` | Pure deterministic rules: Keplerian mote streams, flow-chain magnet sweep, solar corona recharge, slingshot surge detection, Tide banking, mote re-condensation. Exports `BreatheState`, `cloneBreathe`, `stepBreathe`. |
| `web/src/game/scenarios.ts` | Add `BREATHE` constants and `breathe(cfg, rules)` scenario builder (Star, Ember, Tide, Dune, Atlas, 4 mote streams, ship starting in smooth circular orbit at Tide's radius). |
| `web/src/app/experiments.ts` | Add `'breathe'` preset (`?x=breathe`), disabling draft editor, tripbar, docking, and old lanes. |
| `web/src/app/particles.ts` | Shared zero-GC particle pool (continuous plasma plume, solar wind sparks, magnetic mote capture, delivery shower, slingshot ripples) + additive glow sprites. |
| `web/src/app/breatherender.ts` | Additive-glow renderer for the living Kepler ring (with periapsis/apoapsis beads + local gravity-bend overlay), solar corona, mote streams, stardust tail, prograde detent compass. |
| `web/src/app/input.ts` / `app.ts` | Real-time floating thumb-stick (with prograde/retrograde detent) + Osmos touch-behind compare toggle, quantized `burn` emission every `THRUST_CADENCE` steps, smooth `thrustTimeScale` easing, spring-damped auto-framing camera. |
| `web/src/app/audio.ts` | Dynamic throttle-mapped thruster hum, solar corona harmonic pad, ascending flow-chain harp chimes, slingshot bass whoosh. |
| `web/test/osculating.test.ts` | Exact analytical verification of `osculating.ts` against simulated two-body orbits (circular, elliptical, high-eccentricity, hyperbolic, radial). |
| `web/test/breathe.test.ts` | Behaviour & determinism tests (see §5.4). |

### 5.3 Tuning Knobs (All in One Typed Config Object)

Place under `BreatheConfig` (and expose in the hidden `G` / 3-finger-tap panel):

| Knob | Seed | Controls |
| --- | --- | --- |
| `controlStyle` | `'joystick'` | `'joystick'` (floating thumb-stick anywhere) or `'osmos'` (touch-behind push). |
| `progradeSnapDeg` | `12` | Half-angle (°) of soft magnetic detent along prograde/retrograde (`0` = off). |
| `maxThrustAccel` | `22` | Full-throttle continuous acceleration (u/s²). |
| `thrustCadence` | `6` | Sim steps between quantized logged burns (`6` = 20 Hz at `dt = 1/120`). |
| `thrustTimeScale` | `0.55` | Gentle slow-motion playback rate while thrusting (`1.0` = real-time). |
| `maxPlasma` | `30` | Ship plasma ring capacity (Δv). |
| `ambientRecharge` | `0.35` | Minimum trickle recharge anywhere in space (Δv/sec). |
| `solarRadius` | `120` | Distance from star where solar-wind recharge begins. |
| `solarMaxRate` | `12` | Peak solar recharge rate near corona (Δv/sec). |
| `sweepRadius` | `20` | Base magnetic capture radius for stream motes. |
| `localBendSec` | `10` | Short numerical gravity-bend overlay horizon (game seconds). |
| `autoFrame` | `true` | Gentle spring-damped zoom keeping the breathing orbit comfortably framed. |

### 5.4 Tests & Performance Gates

1. **Osculating Orbit Math (`osculating.test.ts`):** For circular (`e = 0`),
   elliptical (`e = 0.5`), near-parabolic (`e = 0.999`), hyperbolic (`e = 1.4`),
   and pure-radial (`h = 0`) states, verify no `NaN`/`Infinity`, periapsis/
   apoapsis match a full two-body leapfrog orbit within `1e-4` (justified:
   symplectic integrator energy oscillation at `dt = 1/120`).
2. **Continuous-Thrust Determinism (`breathe.test.ts`):** Feed a scripted
   sequence of quantized thumb burns + releases across 5,000 steps, including
   solar recharge, mote sweeps, and a Dune slingshot; replay from snapshot +
   input log and assert bit-identical `World` and `BreatheState`.
3. **Never Stranded:** Drain plasma to `0` in outer space, advance 100s with no
   input, verify plasma recovers via ambient trickle (and recovers much faster
   when diving inside `solarRadius`).
4. **Oberth & Slingshot Physics Sanity:** Verify a fixed `3` Δv prograde burn at
   periapsis raises apoapsis strictly more than the same `3` Δv burn at
   apoapsis (pure Newtonian physics confirmation).
5. **Performance (`RATE=4 node scripts/fps.mjs http://localhost:5173/?x=breathe&perf`):**
   While continuously thrusting with active plasma plume, glowing Kepler ring,
   10s local bend overlay, and 120 stream motes, hold **60 fps** unslowed and
   **≥55 fps** at 4× CPU throttle, zero GC spikes.

### 5.5 Native iOS Port Notes (When Kept)

Toy 2 is *born* for native iPhone hardware (`SlingCore/` + `Slingbase/`):
- `osculating.ts` ports directly into a tiny pure-Swift `OsculatingOrbit` type
  in `SlingCore/` (zero dependencies, double precision).
- Continuous thrust + ProMotion 120Hz + `CHHapticEngine` continuous tactile
  rumble (modulated by throttle and proximity to planets!) will feel
  unrecognizably better on an iPhone than in Mobile Safari.
- Switching reference frames ([vision.md §4](vision.md#L127-L143)) while
  breathing an orbit around a planet is a genuine signature moment for the app.

---

## 6. Five-Minute Phone Playtest Rubric ("Kill or Keep")

Play `?x=breathe` on an actual iPhone for 5 minutes with sound on. Test both
`joystick` and `osmos` control styles. Judge strictly on these five questions:

1. **The first 10 seconds:** When you press your thumb and watch your orbital
   ring swell and shrink around the star, does it feel *viscerally good*—like
   a real physical toy?
2. **Zero friction:** Does the floating thumb-stick + prograde detent feel
   effortless one-handed while half-distracted? Does `osmos` feel better or
   worse?
3. **The sweep rush:** Does matching a comet stream and hearing the ascending
   harp cascade give you an immediate dopamine hit?
4. **Emergent intuition:** Did you naturally catch yourself waiting for
   periapsis to burn, diving in for solar recharge, or aiming behind Dune for a
   slingshot—without any tutorial telling you to?
5. **Toy 1 vs Toy 2 (or Hybrid!):**
   - If **Toy 1** wins → the heart of the game is **sculpting a clockwork
     aquarium of autonomous cyclers**.
   - If **Toy 2** wins → the heart of the game is **visceral thumb-flying and
     surfing gravity in real time**.
   - **Wildcard hybrid to keep in mind:** What if you fly a probe in real time
     using **Toy 2's orbit-breathing**, and once you've sculpted an awesome
     resonant cycler orbit, you tap **"Lock / Clone"** to leave a glowing
     autonomous probe running that loop while you hop into a fresh probe?
     Don't build the hybrid first—test Toy 1 and Toy 2 pure so you feel each
     verb clearly!
