import CyclerCore
import SpriteKit
import SwiftUI

/// Cycler, full screen. No menus and no words: everything is in the scene,
/// its VoiceOver elements too (`CyclerScene.voiceOverElements`).
struct CyclerView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var games: CyclerGames
    @State private var feedback: CyclerFeedback

    init() {
        let (save, keeper) = CyclerKeeper.open(), scene: CyclerScene
        if let save {
            scene = CyclerScene(save)
        } else {
            #if DEBUG
            scene = CyclerScene(game: CyclerGame(config: CyclerDemo.config(), system: CyclerDemo.system()))
            #else
            scene = CyclerScene()
            #endif
        }
        let feedback = CyclerFeedback()
        var heard: CyclerFeedback? = feedback
        #if DEBUG
        // `-SBMute YES`: no sound or haptics. `-SBSound YES`: both from the
        // start, without a touch (for frame-rate checks with `-SBThrows`).
        if UserDefaults.standard.bool(forKey: "SBMute") { heard = nil }
        #endif
        _games = State(initialValue: CyclerGames(scene: scene, keeper: keeper, feedback: heard))
        _feedback = State(initialValue: feedback)
        #if DEBUG
        if heard != nil, UserDefaults.standard.bool(forKey: "SBSound") { feedback.touched() }
        #endif
    }

    var body: some View {
        // 120 fps on ProMotion phones (Info.plist opts in); 60 elsewhere.
        SpriteView(scene: games.scene, preferredFramesPerSecond: 120, options: [.ignoresSiblingOrder])
            // (a view goes on showing the scene it was made with: another game is another view)
            .id(ObjectIdentifier(games.scene))
            .background(Color.black)
            .onChange(of: scenePhase) { _, phase in
                if phase != .active { games.scene.leave() }
                feedback.setActive(phase == .active)
            }
    }
}
