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
    /// Whether the selected object can take an impulse (shows the gesture toggle).
    @State private var shipSelected = false
    /// Mirrors `scene.showsAllFutures` (the show-all-futures toggle).
    @State private var showsFutures = false
    /// The labelled closest approach, read out by VoiceOver as the scene's value.
    @State private var approachReadout = ""
    /// The selected ship's fuel, in words, for VoiceOver (0014).
    @State private var fuelSpeech = ""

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
            .accessibilityHint("Drag to pan, pinch to zoom, tap an object to select it. "
                + "Double-tap an object to follow it; double-tap empty space to return to the star. "
                + "Drag from a selected ship to aim a thrust; lift to fire.")
            .accessibilityValue([fuelSpeech, approachReadout].filter { !$0.isEmpty }.joined(separator: ". "))
            .accessibilityAddTraits(.allowsDirectInteraction)
            .overlay(alignment: .trailing) { TimeControlsView(model: time) }
            .overlay(alignment: .bottomLeading) {
                HStack(spacing: 8) {
                    FuturesToggle(isOn: showsFutures, time: time) { scene.toggleFutures() }
                    if shipSelected {
                        ThrustStyleToggle(impulse: scene.impulse, time: time)
                    }
                }
                .padding([.leading, .bottom], 16)
                .opacity(time.controlsVisible ? 1 : 0)
                .allowsHitTesting(time.controlsVisible)
                .animation(.easeInOut(duration: 0.3), value: time.controlsVisible)
            }
            .contentShape(Rectangle())
            .simultaneousGesture(TapGesture().onEnded { time.wake() })
            .onAppear {
                scene.onSelectionChange = { [time] id in
                    shipSelected = id.map { time.clock.world.body($0)?.isShip == true } ?? false
                }
                scene.onFuturesChange = { showsFutures = $0 }
                scene.onApproachReadout = { approachReadout = $0 ?? "" }
                scene.onFuelSpeechChange = { fuelSpeech = $0 ?? "" }
                showsFutures = scene.showsAllFutures
                shipSelected = scene.selectedID.map { time.clock.world.body($0)?.isShip == true } ?? false
            }
            .onDisappear { time.stop() }
            .onChange(of: scenePhase) { _, phase in if phase != .active { time.interrupt() } }
    }
}
