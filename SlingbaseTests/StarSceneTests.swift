import SpriteKit
import Testing
@testable import Slingbase

@MainActor
struct StarSceneTests {
    @Test func appCanConstructItsScene() {
        let scene = StarScene()
        #expect(scene.size.width > 0 && scene.size.height > 0)
        #expect(scene.starNode.parent === scene)
        #expect(!scene.starNode.children.isEmpty)
    }
}
