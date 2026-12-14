#if DEBUG
import Foundation
import os

/// DEBUG-only frame-time statistics for the on-screen overlay and the log,
/// so frame pacing can be checked on a phone. Fixed storage; one string is
/// built per second.
struct FrameStats {
    private var count = 0
    private var sum = 0.0
    private var worst = 0.0
    private var drops = 0
    private var windowStart: Double?
    private var reports = 0

    /// Frames longer than this multiple of the target interval count as dropped.
    static let dropThreshold = 1.5
    static let log = Logger(subsystem: "com.elialbert.slingbase", category: "frames")

    /// Records one frame of `delta` seconds at `now`; every second returns a
    /// summary line (and logs it every 5 s).
    mutating func record(delta: Double, now: Double, targetInterval: Double) -> String? {
        guard delta > 0, delta < 1 else { return nil } // skip resumes from background
        count += 1
        sum += delta
        worst = max(worst, delta)
        if delta > targetInterval * Self.dropThreshold { drops += 1 }
        guard let start = windowStart else {
            windowStart = now
            return nil
        }
        guard now - start >= 1 else { return nil }
        let line = String(format: "%.0f fps  avg %.2f ms  max %.2f ms  drops %d",
                          Double(count) / (now - start), sum / Double(count) * 1000, worst * 1000, drops)
        reports += 1
        if reports % 5 == 0 { Self.log.debug("\(line, privacy: .public)") }
        count = 0
        sum = 0
        worst = 0
        drops = 0
        windowStart = now
        return line
    }
}
#endif
