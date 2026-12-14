import SlingCore
import Testing
@testable import Slingbase

struct CameraTests {
    /// Round trips go through one multiply and one divide by `scale`, so
    /// they agree to a few ulps of the coordinates involved (~1e-12 relative).
    static let tolerance = 1e-9

    private func close(_ a: Vec2, _ b: Vec2, _ tol: Double = tolerance) -> Bool {
        abs(a.x - b.x) <= tol * max(1, abs(a.x)) && abs(a.y - b.y) <= tol * max(1, abs(a.y))
    }

    @Test(arguments: [0.12, 0.5, 3.0, 80.0])
    func screenWorldRoundTrip(scale: Double) {
        let cam = Camera(center: Vec2(123.5, -77.25), scale: scale)
        for w in [Vec2(0, 0), Vec2(500, -300), Vec2(-0.001, 1e4)] {
            #expect(close(cam.screenToWorld(cam.worldToScreen(w)), w))
        }
        for s in [Vec2(0, 0), Vec2(195, 422), Vec2(-195, -422)] {
            #expect(close(cam.worldToScreen(cam.screenToWorld(s)), s))
        }
    }

    @Test func centreMapsToScreenOrigin() {
        let cam = Camera(center: Vec2(40, 9), scale: 2.5)
        #expect(cam.worldToScreen(Vec2(40, 9)) == .zero)
        #expect(cam.worldToScreen(Vec2(41, 9)) == Vec2(2.5, 0))
    }

    @Test(arguments: [0.5, 1.7, 10.0])
    func zoomKeepsAnchorFixed(factor: Double) {
        var cam = Camera(center: Vec2(10, 20), scale: 1)
        let anchor = Vec2(150, -260)
        let before = cam.screenToWorld(anchor)
        cam.zoom(by: factor, about: anchor)
        #expect(abs(cam.scale - factor) < 1e-12)
        #expect(close(cam.screenToWorld(anchor), before))
        #expect(close(cam.worldToScreen(before), anchor))
    }

    @Test func zoomIsClampedAndStillKeepsAnchor() {
        var cam = Camera(center: .zero, scale: 1)
        let anchor = Vec2(-80, 33)
        let before = cam.screenToWorld(anchor)
        cam.zoom(by: 1e6, about: anchor)
        #expect(cam.scale == Camera.maxScale)
        #expect(close(cam.screenToWorld(anchor), before))
        cam.zoom(by: 1e-9, about: anchor)
        #expect(cam.scale == Camera.minScale)
        #expect(close(cam.screenToWorld(anchor), before))
    }

    @Test func badZoomFactorsAreIgnored() {
        var cam = Camera(center: Vec2(1, 2), scale: 3)
        for f in [0, -2, .nan, .infinity] { cam.zoom(by: f, about: Vec2(5, 5)) }
        #expect(cam == Camera(center: Vec2(1, 2), scale: 3))
    }

    @Test func panMovesContentWithTheFinger() {
        var cam = Camera(center: Vec2(0, 0), scale: 2)
        let w = Vec2(10, 10)
        let before = cam.worldToScreen(w)
        cam.pan(byScreen: Vec2(30, -12))
        #expect(close(cam.worldToScreen(w), before + Vec2(30, -12)))
    }

    @Test func fittingFramesTheRadius() {
        let cam = Camera.fitting(radius: 360, viewSize: (390, 844), margin: 16)
        // The circle's horizontal extent fits the narrow side minus margins.
        #expect(abs(cam.worldToScreen(Vec2(360, 0)).x - (195 - 16)) < 1e-9)
        #expect(Camera.fitting(radius: DemoSystem.systemExtent, viewSize: (390, 844)).scale >= Camera.minScale)
    }
}
