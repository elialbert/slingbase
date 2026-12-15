import SwiftUI
import UIKit
import Testing
@testable import Slingbase

@MainActor
struct TapTargetTests {
    /// Hosts `view` in a window, lays it out, and returns the hit frames the views reported.
    private func measure<V: View>(_ view: V) -> [String: CGRect] {
        var frames: [String: CGRect] = [:]
        let host = UIHostingController(rootView: view.onPreferenceChange(HitFramesKey.self) { frames = $0 })
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 800))
        window.rootViewController = host
        window.makeKeyAndVisible()
        // Layout and preference delivery are asynchronous; wait on the event with a deadline.
        let deadline = Date().addingTimeInterval(5)
        while frames.isEmpty && Date() < deadline {
            host.view.setNeedsLayout(); host.view.layoutIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        return frames
    }

    private func timeFrames() -> [String: CGRect] {
        let model = TimeControlsModel(clock: SimClock(timeline: Timeline(initial: DemoSystem.makeWorld())))
        return measure(TimeControlsView(model: model))
    }

    @Test func timeControlsReportEveryControlAtLeast44() {
        let f = timeFrames()
        #expect(Set(f.keys) == ["rewind", "undo", "pause", "faster", "slower"])
        for (id, r) in f { #expect(r.width >= 44 && r.height >= 44, "\(id) is \(r.size)") }
    }

    @Test func timeControlHitFramesDoNotOverlap() {
        let r = Array(timeFrames().values)
        for i in r.indices { for j in r.indices where j > i { #expect(!r[i].intersects(r[j])) } }
    }

    @Test func thrustToggleIsAtLeast44() {
        let model = TimeControlsModel(clock: SimClock(timeline: Timeline(initial: DemoSystem.makeWorld())))
        let f = measure(ThrustStyleToggle(impulse: ImpulseController(defaults: nil), time: model))
        let r = f["thrust"]
        #expect(r != nil && r!.width >= 44 && r!.height >= 44)
    }
}
