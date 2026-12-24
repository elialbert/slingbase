import SpriteKit
import SwiftUI

/// Cycler, full screen. No menus and no words: everything is in the scene,
/// its VoiceOver elements too (`CyclerScene.voiceOverElements`).
struct CyclerView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var scene: CyclerScene
    @State private var feedback: CyclerFeedback

    init() {
        let (save, keeper) = CyclerKeeper.open(), scene: CyclerScene
        if let save {
            scene = CyclerScene(save)
        } else {
            #if DEBUG
            scene = CyclerScene(game: CyclerGame(config: CyclerDemo.config()))
            #else
            scene = CyclerScene()
            #endif
        }
        scene.keeper = keeper
        let feedback = CyclerFeedback()
        #if DEBUG
        // `-SBMute YES`: no sound or haptics. `-SBSound YES`: both from the
        // start, without a touch (for frame-rate checks with `-SBThrows`).
        if !UserDefaults.standard.bool(forKey: "SBMute") {
            feedback.attach(to: scene)
            if UserDefaults.standard.bool(forKey: "SBSound") { feedback.touched() }
        }
        #else
        feedback.attach(to: scene)
        #endif
        _scene = State(initialValue: scene)
        _feedback = State(initialValue: feedback)
    }

    var body: some View {
        // 120 fps on ProMotion phones (Info.plist opts in); 60 elsewhere.
        SpriteView(scene: scene, preferredFramesPerSecond: 120, options: [.ignoresSiblingOrder])
            .background(Color.black)
            .onChange(of: scenePhase) { _, phase in
                if phase != .active { scene.leave() }
                feedback.setActive(phase == .active)
            }
    }
}
