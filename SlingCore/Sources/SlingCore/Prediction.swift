/// Sampled future positions of chosen bodies, from `World.predict`.
public struct Prediction: Sendable {
    public struct Track: Equatable, Sendable {
        public let id: BodyID
        /// One position per entry of `sampleSteps`.
        public let positions: [Vec2]
    }

    /// The step index of each sample: the start step, then every `sampleEvery` steps.
    public let sampleSteps: [Int]
    /// One track per requested id, in the order requested.
    public let tracks: [Track]
    /// Every event the predicted run produced.
    public let events: [Event]
    /// The predicted world at the end of the horizon.
    public let finalState: World

    public func track(_ id: BodyID) -> Track? { tracks.first { $0.id == id } }
}

extension World {
    /// Runs the same step function on a copy of `state` (plus `extraInputs`)
    /// for `steps` steps, sampling the positions of `ids` at the start and
    /// after every `sampleEvery` steps. `state` is never mutated.
    ///
    /// Checks for task cancellation every 1024 steps and throws
    /// `CancellationError` so stale previews can be dropped; cancellation
    /// never changes the result of a run that completes.
    public static func predict(
        from state: World,
        extraInputs: [Impulse] = [],
        steps: Int,
        sampleEvery: Int = 1,
        tracking ids: [BodyID]
    ) throws -> Prediction {
        guard steps >= 0 else { throw SimError.invalidArgument("steps must be ≥ 0") }
        guard sampleEvery >= 1 else { throw SimError.invalidArgument("sampleEvery must be ≥ 1") }
        var world = state
        for impulse in extraInputs { try world.schedule(impulse) }
        var indices: [Int] = []
        indices.reserveCapacity(ids.count)
        for id in ids {
            guard let i = world.index(of: id) else { throw SimError.unknownBody(id) }
            indices.append(i)
        }

        let sampleCount = steps / sampleEvery + 1
        var sampleSteps: [Int] = []
        sampleSteps.reserveCapacity(sampleCount)
        var positions = indices.map { _ in [Vec2]() }
        for k in positions.indices { positions[k].reserveCapacity(sampleCount) }

        func sample() {
            sampleSteps.append(world.step)
            for (k, i) in indices.enumerated() { positions[k].append(world.bodies[i].position) }
        }

        var events: [Event] = []
        sample()
        if steps > 0 {
            for n in 1...steps {
                world.stepOnce(events: &events)
                if n % sampleEvery == 0 { sample() }
                if n & 1023 == 0 { try Task.checkCancellation() }
            }
        }
        let tracks = zip(ids, positions).map { Prediction.Track(id: $0, positions: $1) }
        return Prediction(sampleSteps: sampleSteps, tracks: tracks, events: events, finalState: world)
    }

    /// Reproduces a run: copies `snapshot`, schedules `inputs` (in addition to
    /// any still pending in the snapshot) and advances to `step`. Inputs
    /// before the snapshot's step are rejected, like any past input.
    public static func replay(from snapshot: World, inputs: [Impulse], to step: Int) throws(SimError) -> World {
        var world = snapshot
        for impulse in inputs { try world.schedule(impulse) }
        try world.advance(to: step)
        return world
    }
}
