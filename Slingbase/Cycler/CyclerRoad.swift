import CyclerCore
import SlingCore

/// A path worked out ahead, and what it meets.
struct CyclerRoad: Sendable {
    /// Tells one road from another.
    let serial: Int
    let question: Question
    let path: PredictedPath
    let reading: PathReading
    /// The samples its ribbon is drawn through: near together where it bends.
    let joints: [Int]

    /// Whose it is. (The path of a launch doesn't know of others still waiting
    /// to leave before it; its plan does.)
    var probe: BodyID { planned?.id ?? path.probe.id }
    /// The launch it is of; nil for the road of a probe already flying.
    var planned: PlannedLaunch? { if case let .launch(p) = question { p } else { nil } }
    /// The nudge being aimed that is on it.
    var nudge: Nudge? { if case let .nudge(n) = question { n } else { nil } }
    var crashes: Bool { path.end?.reason == .crash }

    enum Question: Equatable, Sendable {
        case launch(PlannedLaunch)
        /// A probe's road as it is, with whatever nudges are committed,
        case probe(BodyID)
        /// or with one more.
        case nudge(Nudge)

        /// The step it leaves at, or its burn is to start at.
        var step: Int? {
            switch self {
            case let .launch(p): p.step
            case let .nudge(n): n.startStep
            case .probe: nil
            }
        }
    }

    /// Works it out: the engine and the gates' rule, on a copy, off the main
    /// actor. Nil if there is nothing to work out, or the task was cancelled.
    static func answer(_ question: Question, session: CyclerSession, serial: Int) -> CyclerRoad? {
        let predictor: CyclerPredictor?
        switch question {
        case let .launch(p):
            predictor = session.predictor(launch: p.launch, atStep: p.step)
        case let .probe(id):
            predictor = session.predictor(probe: id)
        case let .nudge(nudge):
            predictor = session.predictor(probe: nudge.probe, nudge: nudge)
        }
        guard var predictor, let path = try? predictor.run(), path.steps.count > 1 else { return nil }
        return CyclerRoad(serial: serial, question: question, path: path, reading: session.state.readPath(path),
                          joints: joints(path.positions))
    }

    /// Up to `most` samples between joints, fewer where the path turns by more than about 4°.
    static func joints(_ points: [Vec2], most: Int = 4) -> [Int] {
        guard let last = points.indices.last, last > 0 else { return Array(points.indices) }
        let bend = 0.0025 // 1 − cos 4°
        var out = [0], from = 0
        for i in 1..<max(1, last) {
            let a = points[from + 1] - points[from], b = points[i + 1] - points[i]
            let turned = a.x * b.x + a.y * b.y < (1 - bend) * a.length * b.length
            if turned || i - from >= most {
                out.append(i)
                from = i
            }
        }
        out.append(last)
        return out
    }
}

/// Works roads out off the main actor, one at a time. A question asked while
/// one is being worked on waits, and a newer one takes its place: answers keep
/// coming while a finger moves, and never pile up.
@MainActor
final class RoadRunner {
    private struct Job {
        let question: CyclerRoad.Question
        let session: CyclerSession
        let done: (CyclerRoad) -> Void
    }

    private var running: (job: Job, serial: Int, task: Task<Void, Never>)?
    private var waiting: Job?
    private static var serial = 0

    var isWorking: Bool { running != nil }

    func ask(_ question: CyclerRoad.Question, of session: CyclerSession, then done: @escaping (CyclerRoad) -> Void) {
        let job = Job(question: question, session: session, done: done)
        if running == nil { start(job) } else { waiting = job }
    }

    /// Nothing asked so far will be answered.
    func cancel() {
        running?.task.cancel()
        running = nil
        waiting = nil
    }

    private func start(_ job: Job) {
        Self.serial += 1
        let serial = Self.serial, question = job.question, session = job.session
        let task = Task.detached(priority: .userInitiated) { [weak self] in
            let road = CyclerRoad.answer(question, session: session, serial: serial)
            await self?.finished(serial, road)
        }
        running = (job, serial, task)
    }

    private func finished(_ serial: Int, _ road: CyclerRoad?) {
        guard let running, running.serial == serial else { return }
        self.running = nil
        if let next = waiting {
            waiting = nil
            start(next)
        }
        if let road { running.job.done(road) }
    }
}
