import SpriteKit
import SwiftUI

/// Hosts the SpriteKit scene. The scene resizes with the view.
struct ContentView: View {
    @State private var scene = StarScene()

    var body: some View {
        SpriteView(scene: scene)
            .background(Color.black)
    }
}
