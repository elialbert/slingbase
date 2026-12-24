# Cycler Evolution: Deployed Infrastructure, Live Flow & Outer System

> Concise handoff spec building on the current Cycler implementation (`web/src/game/cycler.ts`,
> `cyclertoy.ts`, `cyclerrender.ts`). Numbers below are starting seeds—measure and tune them with
> `scripts/cycler-probe.ts` just like the last pass, and log any departures in
> [docs/web-gameplay-play-log.md](web-gameplay-play-log.md).

---

## 0. Small Friction Fixes (Do First)

Quick tweaks to sharpen what already works:

1. **Don't punish comet-chasing with attunement loss:** Right now any nudge wipes `p.streak = 0`.
   Change it so skimming a comet's dust **preserves (or grants +1 toward) attunement**, or small
   nudges (`dv <= 2.5`) don't wipe streak. Players should feel eager—not penalized—to bend an
   attuned probe into a surprise comet tail.
2. **Intentional Heavy / Special Launches:** Instead of forcing `nextHeavy()` silently on the next
   launch, let the player tell what's queued (already shown by the gold pip) and optionally tap a
   small toggle chip on Tide's pill (or Tide's pip) when a special launch (Heavy Probe, Relay Seed,
   or Gate Seed) is ready, so a player saving a Relay Seed isn't forced to spend it on a quick
   comet scout.

---

## 1. Player-Deployed Orbital Infrastructure ("Architect the Clockwork")

Replace the automatic fixed relays at Dune L4 / Atlas L4 with **stations the player actually flies
into orbit and unfolds themselves**. Zero menus, pure physics—every session becomes a unique
clockwork machine the player designed.

### 1a. Deployable Relay Stations

- **Unlock:** Earned via milestones (e.g., first Relay Seed at Stage 2, second at Stage 4—plus
  optional third when the outer system opens). Shown as a distinct **golden diamond pip** orbiting
  Tide.
- **Launch & Fly:** Fling the Relay Seed from Tide like a normal probe (with a generous nudge tank,
  e.g. `30` Δv, so it's easy to shape into a clean orbit—near the outer cyan ring, inside Atlas's
  Trojans, or even on a slow eccentric cycler). It does not skim ore while still a seed.
- **Deploy:** While a flying Relay Seed is picked, its bottom pill shows a **Deploy** button (hold
  briefly, like Retire, so there are no accidental taps). Deploying blooms it with a golden shockwave
  and harmonic chord into a permanent **Relay Station** (`radius ≈ 40`) that:
  - Beams cargo from any passing probe straight back to Tide (same dramatic long gold arc as today)
    and recharges passing probes' nudge fuel.
  - Shows up as return beads (with station ghosts) on probe previews just like relays do today.
- **Orbit stability & previews (implementation note):** Choose whichever keeps previews exact and
  long-lived after probing:
  - *Stabilized orbit (recommended):* On deploy, lock the station onto its instantaneous
    star-centered Keplerian ellipse (closed-form), OR snap gently onto a planet's L4/L5 track if
    deployed close to a Lagrange point (show a soft magnetic L4/L5 ring while aiming a seed near
    it!). Closed-form tracks keep stations from being randomly flung away by Dune/Atlas over 10
    minutes *and* make `readPath()` cheap and exact.
  - *Reclaimable:* A deployed station can still be tapped and retired (hold-to-retire on its pill)
    to return the Relay Seed to Tide after a short cooldown—so a bad placement is never permanent.

### 1b. Deployable Sling Gate (Accelerator Ring)

Once deployed relays feel great, add a second deployable structure unlocked at Stage 3/4: a **Sling
Gate**.

- **Deploy:** Flown and deployed the same way as a Relay Seed, oriented along its velocity vector at
  deployment (or with a simple drag-to-aim direction while picked).
- **Effect:** Any probe passing through the gate's aperture (`radius ≈ 22`) gets a **free
  directional boost** (`dv ≈ 4–6`, zero fuel cost, brief per-probe cooldown so it fires once per
  pass) along the gate's axis, with a crisp electric-cyan ring flash and bassy impulse sound.
  - **Engine contract:** Apply the boost as a standard deterministic `burn` input at that step
    boundary (never mutate velocity directly).
  - **Preview honesty:** Make sure `Forecast` / preview runs apply the same gate impulse when a
    previewed path threads a gate, so the previewed trajectory bends through the gate exactly as
    the real probe will.
- **Why it's fun:** Players can place a Sling Gate at periapsis or near Dune/Atlas to kick probes
  into rich outer orbits—or build multi-stage orbital highways out of pure geometry.

---

## 2. Live Throughput ("Make the System Sing")

Right now stages unlock purely from cumulative `total` banked, so waiting passively unlocks
everything and there's little feedback on whether your current clockwork is actually *humming* or
stalled.

### Rolling Flow Rate (`flow`)

- Track a deterministic **rolling 60-second delivery rate** (`worth / min`, computed from a tiny
  ring buffer of `(step, worth)` deliveries inside `CyclerState`, so it clones and replays
  bit-identically).
- **Visual & Audio Aliveness (no dashboard):**
  - Tide's atmosphere, rings, and inner glow subtly **bloom** across 4–5 flow tiers (e.g., quiet
    blue at `< 80/min` → warm gold-rimmed halo at `150/min` → radiant double-ring aurora at
    `350/min` → luminous harmonic shimmer at `650+/min`; tune thresholds from real probe runs).
  - As flow climbs, gently enrich the ambient/delivery soundscape (warmer harmonic overtones on
    deliveries, subtle shimmering pad when your network is singing at peak flow).
  - If flow drops because probes drifted or belts thinned, Tide's bloom softens gently—a calm,
    wordless cue to tune an orbit or chase a comet.
- **Meaningful Unlocks:**
  - Early stages (wider Tide aura, first Relay Seed) stay tied to cumulative `total` so the first
    2–3 minutes always feel welcoming.
  - Later milestones (e.g., Sling Gate, 2nd Relay Seed, and the Outer System below) can require
    hitting a **peak flow rate** (or offer *either* high flow *or* a higher total), rewarding active
    engineering without hard-locking casual play.
- **Minimal Readout:** Keep zero text on the main screen. Optionally show the current flow rate as a
  quiet numeric pulse only when Tide itself is tapped/picked (mirroring how probe stats live only on
  the probe pill).

---

## 3. Stretch / Next Stage: Opening the Outer System (Rime & Deep Drift)

Only after Parts 1 & 2 feel great—this gives deployed Relays, Sling Gates, and high flow rate a
huge spatial payoff:

- **Trigger:** Reaching the top inner-system milestone (e.g., peak flow threshold or Stage 4)
  smoothly widens the camera's default zoom-out range and wakes up the **Outer System** (`r ≈ 550–820`):
  - **Rime** (`r ≈ 620`, ringed ice giant, heavier gravity lens than Atlas) with a small orbiting
    **Moon** (`d ≈ 45` around Rime).
  - **Deep Drift** (`r ≈ 700–780`): sparse, huge crystalline rocks (`grade = 8–10`) that glint deep
    indigo-white.
- **Why it clicks with Parts 1 & 2:** A direct launch from Tide (`maxLaunchDv = 14`) can't easily
  reach Rime and return—you *need* an **Atlas slingshot**, a **Sling Gate**, or an **outer Relay**
  you deployed near Atlas/Rime to establish a deep-space loop.

---

## Checks & Playtest Goals

- **Determinism & Replay:** Deploying a Relay, triggering a Sling Gate boost, retiring a station,
  and rolling `flow` all replay bit-identically from snapshot + logged actions.
- **Preview = Reality:** A probe path threading a deployed Sling Gate and swinging past a deployed
  Relay matches its preview sample-for-sample.
- **60 fps at 4× throttle:** Keep baked sprites, zero `shadowBlur`, and `RATE=4 node scripts/fps.mjs`
  at 60 fps.
- **Phone gut-check:**
  1. Does flying a Relay Seed into an orbit of your own choosing and blooming it feel awesome?
  2. Do you actually feel Tide "coming alive" as you tune your cyclers to boost live flow?
  3. Does threading a probe through a Sling Gate make you grin?
