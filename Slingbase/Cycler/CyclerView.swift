import SpriteKit
import SwiftUI

/// Cycler, full screen. No menus and no words: everything is in the scene,
/// its VoiceOver elements too (`CyclerScene.voiceOverElements`).
struct CyclerView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var scene: CyclerScene

    init() {
        #if DEBUG
        _scene = State(initialValue: CyclerScene(game: CyclerGame(config: CyclerDemo.config())))
        #else
        _scene = State(initialValue: CyclerScene())
        #endif
    }

    var body: some View {
        // 120 fps on ProMotion phones (Info.plist opts in); 60 elsewhere.
        SpriteView(scene: scene, preferredFramesPerSecond: 120, options: [.ignoresSiblingOrder])
            .background(Color.black)
            .onChange(of: scenePhase) { _, phase in if phase != .active { scene.interrupt() } }
    }
}
