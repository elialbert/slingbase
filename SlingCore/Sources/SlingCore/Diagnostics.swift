/// Conserved quantities, for tests and debug overlays. Not used by the step.
/// (The massive totals aren't conserved with bodies on rails, which feel no force.)
extension World {
    /// Kinetic plus (softened) potential energy of the massive bodies.
    /// Pinned bodies contribute potential but no kinetic energy.
    public var massiveEnergy: Double {
        let g = config.gravitationalConstant
        let eps2 = config.softening * config.softening
        var kinetic = 0.0, potential = 0.0
        for (n, a) in massiveIndices.enumerated() {
            let ba = bodies[a]
            kinetic += 0.5 * ba.mass * ba.velocity.lengthSquared
            for c in massiveIndices[(n + 1)...] {
                let bc = bodies[c]
                let d2 = (ba.position - bc.position).lengthSquared + eps2
                if d2 > 0 { potential -= g * ba.mass * bc.mass / d2.squareRoot() }
            }
        }
        return kinetic + potential
    }

    /// Total angular momentum of the massive bodies about the origin (z component).
    public var massiveAngularMomentum: Double {
        massiveIndices.reduce(0.0) { sum, i in
            let b = bodies[i]
            return sum + b.mass * b.position.cross(b.velocity)
        }
    }

    /// Specific orbital energy of `id` relative to `primary`, counting only
    /// the primary's (softened) potential: `v²/2 − GM/r`.
    public func specificEnergy(of id: BodyID, relativeTo primary: BodyID) -> Double? {
        guard let b = body(id), let p = body(primary) else { return nil }
        let rel = b.position - p.position
        let v = b.velocity - p.velocity
        let r = (rel.lengthSquared + config.softening * config.softening).squareRoot()
        return 0.5 * v.lengthSquared - config.gravitationalConstant * p.mass / r
    }

    /// Specific angular momentum (z) of `id` relative to `primary`.
    public func specificAngularMomentum(of id: BodyID, relativeTo primary: BodyID) -> Double? {
        guard let b = body(id), let p = body(primary) else { return nil }
        return (b.position - p.position).cross(b.velocity - p.velocity)
    }
}
