/// Turns display-link time into whole fixed simulation steps (an accumulator),
/// and says how far the display is between the last two steps (`alpha`).
///
/// This is the app's single sim-time source: the scene only feeds it the
/// real time that passed since the last frame. Pause and speed live here
/// (ticket 0005 drives them); the scene never steps the world on its own.
///
/// Rendering lags the simulation by up to one step: a frame shows
/// `previous + (current − previous)·alpha`, so motion is continuous at any
/// display rate.
struct SimClock: Sendable {
    /// Fixed timestep in game seconds (the engine's `Config.dt`).
    let dt: Double
    /// Game seconds per real second. 1 = real time.
    var timeScale: Double = 1
    /// While paused no steps are taken and `alpha` holds still.
    var isPaused = false
    /// The most real time one frame may account for. A longer gap (the app
    /// was in the background, the phone was locked, a debugger break) counts
    /// as this much, so returning never makes the world jump.
    var maxFrameDelta: Double = 0.1
    /// Hard cap on steps per frame (protects the frame budget at high
    /// `timeScale`). Time beyond it is dropped, not queued.
    var maxStepsPerFrame: Int = 64

    /// Game time accumulated but not yet stepped, in `[0, dt)`.
    private(set) var accumulator: Double = 0

    init(dt: Double) {
        precondition(dt > 0 && dt.isFinite)
        self.dt = dt
    }

    /// Interpolation factor between the previous and the current step, in `[0, 1)`.
    var alpha: Double { min(max(accumulator / dt, 0), 1) }

    /// Accounts for `realDelta` seconds of wall time and returns how many
    /// whole steps to advance now (0…`maxStepsPerFrame`).
    mutating func steps(forRealDelta realDelta: Double) -> Int {
        guard !isPaused, realDelta.isFinite, realDelta > 0, timeScale.isFinite, timeScale > 0 else { return 0 }
        accumulator += min(realDelta, maxFrameDelta) * timeScale
        var n = Int((accumulator / dt).rounded(.down))
        if n > maxStepsPerFrame {
            n = maxStepsPerFrame
            // Drop the backlog: show the newest step rather than fall behind.
            accumulator = dt * 0.999
        } else {
            accumulator = max(0, accumulator - Double(n) * dt)
        }
        return n
    }

    /// Forgets partial time (e.g. after a rewind or restore), so the next
    /// frame starts exactly on a step.
    mutating func resetAccumulator() { accumulator = 0 }
}
