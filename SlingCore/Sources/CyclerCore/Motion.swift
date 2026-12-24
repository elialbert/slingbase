import Foundation
import SlingCore

// The rules that decide where a probe goes: how it leaves, what a gate does to
// it, what a nudge does to it, what the builder reaches, when it is gone. The game (`CyclerRules`) and
// every preview (`CyclerPredictor`) call these same functions at the same
// point of a step, which is what makes a preview the flight. None is inlined:
// two copies could be optimised to round differently (see `Rail.state`).

/// The body a launch at `step` makes: just off Tide, its launcher having paid
/// the climb out. Only where Tide is at `step` is asked of the world, so it
/// can be planned ahead.
@inline(never)
public func probeBody(id: BodyID, direction d: Vec2, dv: Double, atStep step: Int, system: CyclerSystem, dt: Double) -> Body {
    let home = system.home, rail = home.rail, tide = rail.state(atStep: step, dt: dt), mass = home.mass, pad = Cycler.pad
    // The climb is only as far as Tide's pull reaches (its Hill radius): paid
    // to infinity, a light Tide would throw too hard.
    let hill = rail.radius * cbrt(mass / (3 * system.starMass))
    let climb = 2 * Cycler.engine.gravitationalConstant * mass * max(0, 1 / pad - 1 / max(pad, hill))
    let speed = (dv * dv + climb).squareRoot()
    return .ship(id: id, position: tide.position + d * pad, velocity: tide.velocity + d * speed, radius: Cycler.probeRadius)
}

/// Why a probe is gone after a step, if it is. `lost`: how far out that is (`CyclerSystem.lost`).
@inline(never)
func loss(of body: Body, lost: Double) -> LossReason? {
    if body.crash != nil { return .crash }
    return body.position.length > lost ? .escape : nil
}

/// The planet the builder is at after a step, if it is at one: not home, and none converted
/// before. At any speed: it is so big that no step could take it across one unseen. Asked
/// before `loss`, so it never crashes into the planet it converts.
@inline(never)
func arrival(of body: Body, rings: Rings, system: CyclerSystem, world: World) -> BodyID? {
    // (in the order of their ids)
    for planet in system.slingers where rings[planet.id] == nil {
        guard let at = world.body(planet.id)?.position else { continue }
        if (body.position - at).length <= Cycler.builderRadius + planet.drawnRadius { return planet.id }
    }
    return nil
}

/// The way a gate pushes at `step`, as an angle.
public func gateAxis(_ gate: Station, atStep step: Int, dt: Double) -> Double {
    gate.orbit.heading(atStep: Double(step), dt: dt) + gate.turn
}

/// The gates' rule for one probe, after a step: one that has just come inside
/// a gate is pushed along the gate's axis, by an impulse at the start of the
/// coming step. Once a pass, and it costs no fuel. Returns the (last) gate that pushed.
@inline(never)
func gateStep(_ stations: [Station], inside: inout SlotSet, body: Body, world: inout World, config: CyclerConfig) -> StationID? {
    var fired: StationID?
    let step = world.step, dt = world.config.dt
    for gate in stations where gate.kind == .gate {
        let d = body.position - gate.orbit.position(atStep: Double(step), dt: dt)
        guard d.length < config.gateRadius else {
            inside[gate.id] = false
            continue
        }
        guard !inside[gate.id] else { continue }
        inside[gate.id] = true
        let axis = gateAxis(gate, atStep: step, dt: dt)
        let push = Vec2(cos(axis) * config.gateDv, sin(axis) * config.gateDv)
        do {
            try world.schedule(Impulse(shipID: body.id, deltaV: push, atStep: step))
            fired = gate.id
        } catch {
            // Only for a configuration without a finite push: then there is none.
        }
    }
    return fired
}

/// Takes a nudge's Δv from the probe's fuel and schedules its burn. False,
/// and nothing changes, if there isn't the fuel for it or it isn't a push.
@inline(never)
func commitNudge(_ nudge: Nudge, on probe: inout Probe, world: inout World) -> Bool {
    let cost = nudge.deltaV.length
    guard cost > 0, cost <= probe.fuel + fuelSlack else { return false }
    // One burn at a time (the engine's rule): wait for those already committed.
    var start = max(nudge.startStep, world.step)
    if let burn = world.activeBurn(for: probe.id) { start = max(start, burn.endStep) }
    for p in world.pendingInputs where p.shipID == probe.id && p.isBurn { start = max(start, p.endStep(dt: world.config.dt)) }
    let burn = Impulse(shipID: probe.id, deltaV: nudge.deltaV, atStep: start,
                       thrust: .finite(acceleration: probe.acceleration))
    guard burn.burnSteps(dt: world.config.dt) > 0, (try? world.schedule(burn)) != nil else { return false }
    probe.fuel = max(0, probe.fuel - cost)
    return true
}

/// Rounding allowed when a nudge asks for all the fuel there is.
private let fuelSlack = 1e-9

/// Is a nudge of this Δv a hand on the probe, that it has to earn its
/// attunement again? A light touch is let off: leaning into a comet's tail
/// shouldn't cost what three quiet laps earned.
func undoesAttunement(dv: Double, _ c: CyclerConfig) -> Bool { dv > c.gentleNudge + 1e-9 }
