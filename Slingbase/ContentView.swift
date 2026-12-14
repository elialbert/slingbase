import SlingCore
import SpriteKit
import SwiftUI

/// Hosts the SpriteKit scene, with the time controls over it.
struct ContentView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var scene = StarScene()
    @State private var time = TimeControlsModel(clock: SimClock(timeline: Timeline(initial: TimeControlsModel.demoWorld())))

    var body: some View {
        SpriteView(scene: scene)
            .background(Color.black)
            .overlay(alignment: .trailing) { TimeControlsView(model: time) }
            .contentShape(Rectangle())
            .simultaneousGesture(TapGesture().onEnded { time.wake() })
            .onAppear { time.start() }
            .onDisappear { time.stop() }
            .onChange(of: scenePhase) { _, phase in if phase != .active { time.interrupt() } }
    }
}
