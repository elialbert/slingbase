import SlingCore
import SpriteKit
import SwiftUI

/// Hosts the solar-system scene full screen, with the time controls over it.
/// No other chrome (vision §5).
///
/// The scene's frame loop drives `TimeControlsModel.frame`, so stepping and
/// drawing happen together once per display frame; the model's own display
/// link (`start()`) is not used.
struct ContentView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var time: TimeControlsModel
    @State private var scene: SystemScene

    init() {
        let start = DemoSystem.prewarmed()
        let time = TimeControlsModel(clock: SimClock(timeline: Timeline(initial: start.world)))
        _time = State(initialValue: time)
        _scene = State(initialValue: SystemScene(time: time, trails: start.trails))
    }

    var body: some View {
        // 120 fps on ProMotion phones (Info.plist opts in); 60 elsewhere.
        SpriteView(scene: scene, preferredFramesPerSecond: 120, options: [.ignoresSiblingOrder])
            .background(Color.black)
            .accessibilityElement()
            .accessibilityLabel("Solar system")
            .accessibilityHint("Drag to pan, pinch to zoom, tap an object to select it.")
            .accessibilityAddTraits(.allowsDirectInteraction)
            .overlay(alignment: .trailing) { TimeControlsView(model: time) }
            .contentShape(Rectangle())
            .simultaneousGesture(TapGesture().onEnded { time.wake() })
            .onDisappear { time.stop() }
            .onChange(of: scenePhase) { _, phase in if phase != .active { time.interrupt() } }
    }
}
