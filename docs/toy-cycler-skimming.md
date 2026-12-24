# Toy 1: Cycler Orbits & Skimming

> **Design & build specification** for a physics-first orbital toy (`?x=cycler` in
> `web/`, later portable to native iOS in `SlingCore/` + `Slingbase/`).
>
> **Companion spec:** [Toy 2: Real-Time Orbit Breathing](toy-orbit-breathing.md).
> **Product north star:** [docs/vision.md](vision.md) — especially §1 ("visual
> pleasure of a continuously operating physical simulation"), §5 ("the simulation
> itself is the artwork"), §6 ("looking into an aquarium or watching an elaborate
> mechanical clock"), and §13 ("Make the toy before making the game").
>
> **Built** as `?x=cycler`. Where it differs from this page, and why: [play log](web-gameplay-play-log.md#two-toys-cyclers-and-flying-it-xcycler-xbreathe).

---

## 1. The Core Fantasy

Stop making ships snipe tiny moving rocks and come to a dead stop. Stop-and-go
docking kills momentum, creates pixel-hunting, and pushes the game toward
scheduling spreadsheets.

Instead, **probes never stop.** You fling glowing probes into **cycler orbits**
that loop continuously around the solar system—skimming through glittering
asteroid belts to siphon ore dust on the fly, whipping around planets for free
gravity assists, and arcing back through your home planet's luminous aura to
beam their harvest home and recharge, lap after lap, like a kinetic clockwork
sculpture.

- **Semi-idle play (zero stress):** Fling 3 or 4 probes into wide ellipses
  through the belt with lazy thumb swipes. Almost *any* graceful orbit catches
  glowing ore and drops sparks when it swings past Tide. Put your thumb down
  and watch your glowing orbital clockwork run.
- **Deep strategy (when you apply yourself):**
  1. **Resonance & phasing:** An orbit whose period forms a clean ratio with
     Tide's year (e.g., 3:2, 2:1, 4:3) swings past Tide *every* few laps
     instead of drifting out of phase.
  2. **Prograde skim efficiency:** Skimming *with* the belt's orbital flow keeps
     relative speed low, giving your probe far more dwell time inside each
     rock's skim halo than a fast crossing or retrograde pass.
  3. **Gravity-assist cyclers:** Bending an orbit around Dune or Atlas reaches
     the rich outer rings—and slingshots back toward Tide—on far less launch
     energy than a direct ellipse.
  4. **In-flight sculpting:** Gently nudging an existing probe at apoapsis or
     periapsis shifts its phase, migrates it from a depleted vein to a fresh
     belt slice, or rescues a probe drifting off resonance.

### Explicit Anti-Goals (Do Not Build These in the Toy)

- **No docking / stop-and-go landings** on rocks or bases.
- **No pixel-hunting verdicts** (no green catch brackets, no snap-to-rock
  solvers, no arrival-time bar charts or Lambert planners).
- **No modal draft editor** (no Edit button, no Launch button, no frozen clock
  while waiting for confirmation).
- **No logistics spreadsheets** (no `bayUnits`, `fuelSpace`, `reserve`, fleet
  `share` counters, or text HUD overlays).
- **No text on screen** during play. Every signal is light, motion, sound, and
  haptics.

---

## 2. The Physical System & Rules

### 2.1 System Geometry (`scenario: 'cycler'`)

Keep the system compact, rich, and readable on a portrait phone screen
(`390×844` CSS px) without mandatory panning, with room to zoom out for the
outer ring. All massive bodies remain on deterministic circular rails around
the pinned star (`G = 1`, `dt = 1/120`, leapfrog integrator—identical to
`SlingCore` and `web/src/sim/world.ts`).

| Body | Orbit `r` | Mass `m` | Radius | Role |
| --- | --- | --- | --- | --- |
| **Star** | 0 (pinned) | `270_000` | 16 | Central gravity well; warm amber core + soft corona. |
| **Tide** (Home) | `165` | `4_500` | 10 | Home planet. Has a generous **Delivery & Recharge Aura** (`deliveryRadius = 42`). Launches probes from its orbital rim. |
| **Dune** (Slingshot) | `265` | `6_000` | 9 | Heavy enough to visibly bend passing orbits (`Hill radius ≈ 52`). No harvest, pure gravity toy. |
| **Atlas** (Outer Giant) | `390` | `14_000` | 13 | Big indigo giant (`Hill radius ≈ 100`) that makes outer-ring slingshots dramatic. |
| **Inner Belt** (28 rocks) | `215–245` | `0.05` | `2–3` | Warm gold ore (`grade = 1`, `ore = 80` each), distributed around the full ring with gentle clusters so *any* orbit crossing the belt skims several rocks. |
| **Outer Ring** (24 rocks) | `315–360` | `0.05` | `2.5–4` | Rich cyan-gold ore (`grade = 3`, `ore = 140` each). Best reached via Dune assist or high-energy launch. |
| **Atlas Trojans** (2 × 6 rocks) | `390` (±60° of Atlas) | `0.05` | `3–4` | Ultra-rich violet-gold clusters (`grade = 5`, `ore = 200` each) locked at Atlas's L4/L5 phases—the ultimate strategic prize for resonant cyclers. |

*Tuning check:* Verify with a headless probe script (`scripts/cycler-probe.ts`)
that:
- A gentle prograde fling from Tide (`dv ≈ 6–12`) forms an ellipse crossing the
  Inner Belt and returning near Tide's orbit.
- A slightly harder fling (`dv ≈ 13–18`) reaches Dune's Hill sphere for a clear
  gravity assist into the Outer Ring.
- Total orbital period for an Inner Belt cycler is **~20–32 game seconds** so
  the player sees multiple full laps in a single 2-minute phone session.

### 2.2 Skim Harvesting (No Stopping)

Skimming lives in the **game rules layer** (`web/src/game/cycler.ts`), never
inside `World.step`, preserving the architecture rule that physics stays pure.

On every `postStep`, for each active probe `p` and each ore-bearing rock `r`
with `r.ore > 0`:
1. Compute distance `d = hypot(p.x - r.x, p.y - r.y)` and relative speed
   `vRel = hypot(p.vx - r.vx, p.vy - r.vy)`.
2. If `d < skimRadius` (seed: **`24`** game units) and `p.cargo < p.cargoCap`
   (seed: `cargoCap = 40`):
   - **Proximity factor:** `prox = 1 - (d / skimRadius)` (linear or quadratic
     falloff—stronger right beside the rock, gentle at the edge).
   - **Speed sweet-spot factor:** `pace = clamp(1.2 - vRel / 45, 0.25, 1.0)`.
     Low relative speed (prograde matching!) siphons at full rate; high-speed
     retrograde flybys still spark and skim a little, so they never feel broken,
     but prograde orbits yield 3–4× more ore per pass.
   - **Harvest step:** `take = min(r.ore, p.cargoCap - p.cargo, skimRate * prox * pace * dt)`
     (seed: `skimRate = 18` ore/sec).
   - Deduct `take` from `r.ore`, add `take` to `p.cargo`, and accumulate
     `p.cargoWorth += take * r.grade`.
   - Emit a deterministic `skim` visual/audio event (throttled per probe+rock to
     e.g. every 12 steps) carrying `(probeId, rockId, amount, grade)` so the
     renderer spawns magnetic siphon particles and soft chime notes.

### 2.3 Flyby Delivery & Capacitor Recharge (No Docking)

When a probe swings through **Tide's Delivery Aura** (`d < deliveryRadius`,
seed **`42`** units, while *not* in the first 3 seconds after launch):
1. **Continuous beaming:** While inside the aura, cargo streams from the probe
   to Tide at `beamRate = 45` units/sec (so even a brisk flyby dumps a huge
   chunk or full hold, while a slower pass drains 100%).
   - Bank `worth` into Tide's total progress ring.
   - Emit `deliver` events so golden particle streams arc from the probe into
     Tide and trigger warm harmonic arpeggios + soft haptic ticks.
2. **Nudge capacitor recharge:** While inside Tide's aura, the probe's
   `fuel` (its onboard **nudge capacitor**, seed `tank = 20` Δv) rapidly
   recharges at `rechargeRate = 18` Δv/sec.
   - *Why this is magic:* A probe that never comes back near Tide eventually
     runs out of correction nudges (or just orbits as a pretty relic until you
     retire it). A probe in a true **cycler orbit** that swings past Tide
     recharges its nudge capacitor on every pass—rewarding closed loops
     physically without punishing rules!

### 2.4 Planet Slingshot Surge (Optional Feedback, Pure Physics)

When a probe passes inside a heavy planet's **Slingshot Zone** (Dune or Atlas,
`d < planet.radius * 5.5`, outside surface collision):
- Track minimum approach per pass. At closest approach (when radial velocity
  crosses from negative to positive):
  - Emit a `slingshot` event carrying `(probeId, planetId, deltaSpeed, closeness)`.
  - Even with **zero artificial fuel refund** (pure Newtonian gravity assist!),
    trigger a lush cyan bow-shock ripple, camera micro-shudder (if zoomed in),
    harmonic whoosh sound, and subtle haptic thump.
  - Optionally add a tiny capacitor top-up (`+3` Δv, behind a tuning knob
    `slingshotCharge`, default `2`) so deep-space Dune/Atlas cyclers can afford
    small mid-course phase nudges out in the outer ring.

### 2.5 Organic Growth & Gentle Depletion

Keep progression purely visual and tactile—no menus, no currency counters:
- **Starting state:** Tide begins with **3 probe slots** (shown as 3 softly
  glowing pips orbiting Tide's inner ring). Ready-to-launch slots glow bright;
  active probes dim their pip on Tide.
- **Unlocking more probes:** Every time Tide's outer golden **progress halo**
  fills completely (e.g., `150` worth for slot 4, scaling gently by `×1.35` up
  to `maxProbes = 10`), Tide emits a celebratory golden pulse wave and a new
  launch pip lights up.
- **Depletion & Renewal:** Rocks visibly dim and lose their golden twinkle as
  their ore runs low. To keep the semi-idle aquarium alive forever *while*
  rewarding active play:
  - Option A (default): Depleted rocks slowly **accrete / shimmer back** at a
    very low rate (`0.15` ore/sec) after 60s of being untouched, *or* a fresh
    **comet cluster** drifts into a new orbital phase every ~90s—giving an
    active player a huge reason to nudge a cycler onto the hot fresh vein while
    never deadlocking an idle aquarium.
  - Keep `renewalMode: 'slow-regen' | 'finite'` as a tuning knob so both feel
    testable.

### 2.6 Crashes & Escapes (Guilt-Free)

- If a probe hits a planet/star surface: burst into a brief shower of sparks,
  soft bass thud, and its slot immediately re-lights on Tide after a 2-second
  cooldown. Zero failure screen, zero penalty.
- If a probe escapes past `extent * 1.4`: gently fades out into deep space and
  returns its slot to Tide.
- **Manual retire:** Double-tap a probe (or drag it straight onto the star /
  pull it into a tiny "recall" cancel ring at its own center and hold 0.6s) to
  dissolve it and free its slot on Tide.

---

## 3. Thumb Interaction Model ("Fling & Sculpt")

Zero buttons required during normal play. Every gesture is continuous, direct,
and forgiving on a phone screen.

### 3.1 Gesture Map

| Gesture | What happens |
| --- | --- |
| **Drag starting on/near Tide** (within 48 CSS px of Tide, when a slot is ready) | **Fling a new cycler.** Time gently eases to `aimTimeScale = 0.20` (world stays softly alive, never awkwardly frozen). Pull back (slingshot) or drag forward (configurable; default **slingshot** to match iOS `0016`) to shape the probe's launch orbit. Release to launch! Pull back inside the 16 px dead zone to cancel. |
| **Drag starting on/near any flying probe** (within 40 CSS px) | **Sculpt its orbit.** Time gently eases to `aimTimeScale = 0.15`. Dragging applies a **nudge impulse** (capped at `min(probe.fuel, maxNudgeDv = 10)`). You watch its entire multi-lap glowing ribbon deform smoothly around planets and belts in real time. Release to fire the nudge! |
| **Drag empty space (1 finger)** | Smooth camera pan. |
| **Pinch (2 fingers)** | Smooth camera zoom. |
| **Double-tap a planet or probe** | Smoothly lock/unlock camera reference frame onto that body (or double-tap empty space to return to Star frame). |
| **Tap a flying probe** | Highlights that probe's full future orbital loop quietly for 6 seconds so you can inspect its rhythm without changing it. |

### 3.2 What the Live Orbital Preview Shows (Crucial!)

This is what replaces "hunting for a green marker." While your thumb is down
(launching from Tide or sculpting a flying probe):

1. **Multi-lap luminous loop:** Run the exact deterministic `Forecast` on a
   cloned `World` forward for **`horizonSec = 75` game seconds** (~2–3 full
   laps of an inner cycler). Draw it as a smooth, glowing ribbon (not coarse
   dots) that gently fades in opacity with time (lap 1 bright, lap 2 medium,
   lap 3 ethereal).
2. **Skim shimmer along the ribbon:** Anywhere the predicted path passes within
   `skimRadius` of an ore-bearing rock *at the right time* (checked against
   closed-form `rails.ts` positions—fast, zero extra simulation!), paint a
   **warm golden glow swell** along that segment of the ribbon, and gently
   brighten the rock's ghost at that passing moment.
   - *Result:* As you sweep your thumb, you immediately see **how much gold
     lights up along your curve**—a smooth, continuous visual gradient, never a
     binary green/grey sniper pixel!
3. **Resonance / Return Beads (Tide Encounters):** Every time the predicted
   loop swings back through Tide's `deliveryRadius` *while Tide is actually
   there*, draw a **bright pulsing cyan-gold diamond/ring** at that encounter
   point (one for lap 1, lap 2, lap 3).
   - *Result:* When your thumb hits a true **resonant cycler** (say, 2:1 or 3:2
     with Tide), *two or three* glowing return beads light up along your loop
     simultaneously, accompanied by a subtle musical harmonic tick! You *feel*
     resonance under your thumb without reading a single number.
4. **Slingshot Arc Highlight:** Where the path curves tightly through Dune's or
   Atlas's Hill sphere, tint that bend electric cyan so players immediately
   spot gravity-assist curves.
5. **No crash surprises:** If the predicted path hits a planet or star, end the
   ribbon cleanly in a bright crimson starburst—never hidden.
6. **Soft Prograde / Retrograde Detent:** When sculpting a flying probe, add a
   subtle magnetic angle bias (±6° soft pull + tiny haptic tick) along the
   probe's exact prograde and retrograde tangent. This quietly teaches players
   the most powerful habit in orbital mechanics while still allowing free
   360° angles.

### 3.3 Edge Cases & Touch Polish

- **Screen-edge reach:** Scale the slingshot drag curve generously so max
  launch Δv (`22` u/s) is reached within **130 CSS px** (comfortable on a 390px
  phone even near screen edges), with an exponential fine-control curve
  (`t^1.45`) so gentle inner-belt nudges feel silky and controllable.
- **Launch offset from Tide:** Spawn the new probe at Tide's `radius * 1.8` in
  the launch direction, with Tide's base launcher paying Tide's escape climb
  (`launchEscape = true`) so the drag vector directly controls the excess
  heliocentric velocity—making launching intuitive in every direction.
- **Always-whole preview:** Keep the existing `cff3937` guarantee: never flash
  a half-computed preview while the thumb moves; display the last complete
  ribbon until the new worker/sliced forecast finishes within the frame budget.

---

## 4. Visual & Sensory Direction (The "Flashy, Satisfying" Bar)

This prototype MUST feel lush and kinetic from minute one. Do **not** test this
gameplay in flat diagnostic wireframes.

### 4.1 Layered Glow Rendering (Fast, Zero `shadowBlur`)

Never call `ctx.shadowBlur` per frame (it destroys mobile frame rates). Instead,
at startup, bake 4 tiny offscreen radial-gradient glow sprites (`64×64` px:
warm gold, cyan-white, violet, crimson) and stamp them with
`ctx.globalCompositeOperation = 'lighter'` (additive blending). On iOS/SpriteKit,
use `SKBlendMode.add` on pre-baked radial `SKTexture`s.

- **Background:** Deep midnight-indigo gradient (`#050712` → `#090d1e`, not flat
  `#000`), with a two-layer parallax starfield that drifts gently when panning.
- **Star:** Layered breathing corona (two softly pulsing additive glow sprites
  + warm core).
- **Planets:** Illuminated directional shading (lit on the star-facing crescent,
  velvet shadow on the night side—the iOS app already does this in
  `Slingbase/Render/Textures.swift`!), subtle atmospheric rim glow, and a soft
  translucent **Delivery Aura** ring around Tide that pulses whenever ore beams
  in.
- **Belt & Rings:** Give every ore-bearing rock a tiny warm additive glint
  whose brightness scales with remaining ore, plus a whisper-faint gossamer
  orbital dust band connecting the belt so the system reads like a jewel box.
- **Probe & Orbit Trails:**
  - Each active probe has a bright core, a delicate **cargo glow halo** (grows
    warmer and richer gold as its hold fills), and a **long tapered ribbon
    trail** (180–240 samples) whose color shifts subtly with speed (cool
    sapphire near apoapsis → blazing white-cyan near periapsis).
  - Probes that are currently skimming draw luminous **siphon threads** (curved
    or dotted golden energy arcs) pulling sparkling particles directly off nearby
    rocks into the probe.

### 4.2 Object-Pooled Particle System (`web/src/app/particles.ts`)

Pre-allocate a flat typed pool (e.g., `512` particles, zero per-frame object
allocations):
1. **Launch / Nudge Plume:** 16–28 warm plasma sparks ejected opposite the burn
   vector with slight angular spread and fast alpha decay.
2. **Skim Siphon Motes:** Tiny gold/cyan/violet sparks (matching rock grade)
   spawned at the rock and accelerated smoothly toward the skimming probe over
   0.35 s, disappearing in a bright flash on arrival.
3. **Delivery Fountain:** When inside Tide's aura with cargo, stream glowing
   gold sparks from the probe along a curved arc into Tide's center, spawning
   an expanding faint ripple ring on Tide's atmosphere.
4. **Slingshot Bow-Shock:** An expanding, fading cyan arc/ring centered on the
   probe at closest approach to Dune or Atlas.

### 4.3 Generative Audio & Haptics

Extend `web/src/app/audio.ts` (and later `AVAudioEngine` + CoreHaptics on iOS):
- **Skim chimes:** A soft marimba/kalimba-like sine+overtone pluck from a
  **D-major pentatonic scale** (`D5, E5, F#5, A5, B5, D6, E6`). Higher-grade
  rocks play higher octaves with a glassy shimmer. Rate-limit to max 6 chimes/sec
  across all probes so a 10-probe aquarium sounds like an ambient wind chime,
  never noisy chaos.
- **Delivery swell:** A warm rising fifth/octave chord when ore beams into Tide.
- **Slingshot whoosh:** Filtered pink-noise sweep + sub-bass swell peaking right
  at periapsis around Dune or Atlas.
- **Resonance tick (while aiming):** When a 2nd or 3rd Tide return bead lights
  up on the preview curve, play a single crystalline harmonic ping + light
  haptic tick.

---

## 5. Architecture & Implementation Plan

### 5.1 Engine Contract (Zero Compromises)

- **Physics stays untouched:** `World.step`, `dt = 1/120`, leapfrog, ascending
  ID force summation, and deterministic replay remain identical.
- **No new physics cheats:** Probes move under pure Newtonian gravity from the
  star and planets. Launching and nudging are standard engine `burn` inputs
  logged through `Session.commitInput` (or a thin `launchProbe` game action that
  spawns a probe deterministically at a step boundary and logs its initial
  `burn` input).
- **Preview = Truth:** The multi-lap preview runs `Forecast` on a reduced clone
  of `World` using the exact same step function. Committed launches and nudges
  match their preview sample-for-sample.
- **Game rules stay in `web/src/game/cycler.ts`:** Skim harvesting, flyby
  delivery, capacitor recharge, probe slot unlocking, and slingshot event
  detection live in `cycler.ts` (called from `postStep`), cleanly isolated from
  the old logistics `rules.ts` and `trips.ts`.

### 5.2 Files to Add / Touch (Web Prototype)

| File | Responsibility |
| --- | --- |
| `web/src/game/cycler.ts` | Pure deterministic rules: skim harvest, flyby delivery, capacitor recharge, slingshot peak detection, probe slot progression, gentle renewal. Exports `CyclerState`, `cloneCycler`, `stepCycler`, and deterministic preview helpers (`previewSkims`, `previewReturns`). |
| `web/src/game/scenarios.ts` | Add `CYCLER` constants and `cycler(cfg, rules)` scenario builder (Tide, Dune, Atlas, Inner Belt, Outer Ring, Atlas Trojans). |
| `web/src/app/experiments.ts` | Add `'cycler'` preset (`?x=cycler`), disabling draft editor, tripbar, autoDock, and old lanes. |
| `web/src/app/particles.ts` | Zero-GC typed particle pool (plumes, siphon motes, delivery fountain, shockwave rings) + pre-baked additive glow sprites. |
| `web/src/app/cyclerrender.ts` | Additive-glow canvas renderer for the cycler toy: luminous speed-tinted trails, multi-lap preview ribbon with gold skim swells & cyan return beads, Tide progress halo & probe pips, rock glints, siphon threads. |
| `web/src/app/input.ts` / `app.ts` | Wire "Fling from Tide" and "Sculpt any probe" gestures with soft prograde/retrograde detent and gentle `aimTimeScale` slow-down. |
| `web/src/app/audio.ts` | Add pentatonic skim chimes, delivery swell, slingshot whoosh, and resonance preview ping. |
| `web/test/cycler.test.ts` | Behaviour tests (see §5.4). |
| `web/scripts/cycler-probe.ts` | Offline verification script checking inner-belt loops, Dune slingshot loops, and multi-lap Tide return encounters. |

### 5.3 Tuning Knobs (All in One Typed Config Object)

Place under `CyclerConfig` (and expose in the hidden `G` / 3-finger-tap panel):

| Knob | Seed | Controls |
| --- | --- | --- |
| `skimRadius` | `24` | Halo radius around rocks where passing probes siphon ore. |
| `skimRate` | `18` | Base ore siphoned per second at center/slow pass. |
| `deliveryRadius` | `42` | Aura radius around Tide for flyby beaming & recharge. |
| `beamRate` | `45` | Ore beamed to Tide per second while passing through aura. |
| `rechargeRate` | `18` | Capacitor Δv recharged per second inside Tide's aura. |
| `probeTank` | `20` | Max nudge capacitor per probe (Δv). |
| `maxLaunchDv` | `22` | Max launch speed from Tide (slingshot drag). |
| `maxNudgeDv` | `10` | Max single in-flight sculpt impulse (Δv). |
| `aimTimeScale` | `0.20` | Gentle slow-motion factor while thumb is down. |
| `previewSec` | `75` | Multi-lap preview horizon (game seconds). |
| `startProbes` | `3` | Initial probe slots on Tide. |
| `maxProbes` | `10` | Cap on simultaneous active cyclers. |
| `slingshotCharge` | `2` | Optional tiny capacitor boost on Dune/Atlas slingshot. |

### 5.4 Tests & Performance Gates

1. **Determinism & Replay (`cycler.test.ts`):** Launch two cyclers, apply a
   mid-flight sculpt nudge, advance 10,000 steps; replay from snapshot + logged
   actions and assert bit-identical `World` state, rock ore, probe cargo, and
   banked worth.
2. **Preview = Reality:** Launch with a predicted Tide return bead at step `S`;
   step the full world to `S` and verify the probe actually enters Tide's
   `deliveryRadius` and delivers cargo within sampling tolerance (justified in
   comment: `sampleEvery` step granularity).
3. **Prograde vs Retrograde Skim:** Identical radial distance pass through the
   Inner Belt; verify a prograde pass harvests strictly more ore than a
   retrograde pass.
4. **No Stopping / Freefall Preservation:** Verify skimming a rock and beaming
   at Tide never mutate velocity or attach/dock the probe.
5. **Performance (`RATE=4 node scripts/fps.mjs http://localhost:5173/?x=cycler&perf`):**
   With 10 active cyclers, 64 rocks, active particles, and thumb dragging a 75s
   preview ribbon, hold **60 fps** unslowed and **≥50 fps** at 4× CPU throttle,
   with zero per-frame particle allocations.

### 5.5 Native iOS Port Notes (When Kept)

If Toy 1 passes the phone test, porting to `SlingCore/` + `Slingbase/` is clean:
- `CyclerRules` becomes a pure Swift module sitting *above* `SlingCore`
  (consuming `WorldState` snapshots and emitting `BurnInput`s—zero changes to
  `SlingCore`'s leapfrog integrator).
- SpriteKit shines here: `SKBlendMode.add` glow nodes, `SKEmitterNode` plumes,
  `SKShapeNode` / custom Metal trail mesh for buttery 120fps ProMotion ribbons,
  and `CHHapticEngine` continuous hum during skims + sharp ticks on resonance
  beads and slingshots.

---

## 6. Five-Minute Phone Playtest Rubric ("Kill or Keep")

Play `?x=cycler` on an actual iPhone for 5 minutes with sound on. Judge strictly
on these five questions:

1. **First 15 seconds:** Without reading anything, does flinging your first
   probe and watching gold sparks peel off the belt immediately feel good?
2. **No pixel hunting:** Can you shape satisfying orbits with relaxed thumb
   swipes, or are you still squinting and micro-adjusting?
3. **The aquarium test:** When 5–6 probes are looping simultaneously, do you
   find yourself just *staring at it* and smiling?
4. **The strategy pull:** Did you naturally try to line up a 2-lap Tide return
   bead or bend a curve around Dune to hit the outer cyan ring?
5. **The vision §11 test:** After closing the tab, do you actually *want* to
   reopen it later just to flick a few orbits while sitting on the couch?
