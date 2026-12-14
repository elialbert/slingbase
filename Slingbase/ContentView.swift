import SpriteKit
import SwiftUI

/// Hosts the solar-system scene full screen. No chrome (vision §5).
struct ContentView: View {
    @State private var scene = SystemScene(driver: .demo())

    var body: some View {
        // 120 fps on ProMotion phones (Info.plist opts in); 60 elsewhere.
        SpriteView(scene: scene, preferredFramesPerSecond: 120, options: [.ignoresSiblingOrder])
            .background(Color.black)
            .accessibilityElement()
            .accessibilityLabel("Solar system")
            .accessibilityHint("Drag to pan, pinch to zoom, tap an object to select it.")
            .accessibilityAddTraits(.allowsDirectInteraction)
    }
}
