import SlingCore

/// The world-to-screen transform, owned by the app (no SpriteKit camera or
/// physics). "Screen" here is SpriteKit scene points with the origin at the
/// view's centre and y up (the scene uses anchor point 0.5, 0.5).
///
/// `screen = (world − center) · scale`
struct Camera: Equatable, Sendable {
    /// The world point at the centre of the screen.
    var center: Vec2
    /// Screen points per world unit.
    private(set) var scale: Double

    /// Zoom limits, points per world unit. The low end frames the whole demo
    /// system on a phone with room to spare; the high end puts a moon
    /// (radius ~1.3) at well over 100 points across.
    static let minScale = 0.12
    static let maxScale = 80.0

    init(center: Vec2 = .zero, scale: Double) {
        self.center = center
        self.scale = Self.clamp(scale)
    }

    /// A camera that fits a circle of `radius` world units around `center`
    /// into a view of `viewSize` points, with `margin` points to spare.
    static func fitting(radius: Double, around center: Vec2 = .zero,
                        viewSize: (width: Double, height: Double), margin: Double = 16) -> Camera {
        let side = max(1, min(viewSize.width, viewSize.height) - 2 * margin)
        return Camera(center: center, scale: side / (2 * max(radius, 1e-9)))
    }

    func worldToScreen(_ p: Vec2) -> Vec2 { (p - center) * scale }
    func screenToWorld(_ s: Vec2) -> Vec2 { center + s * (1 / scale) }

    /// Moves the view by `screenDelta` points (content follows the finger).
    mutating func pan(byScreen delta: Vec2) {
        center = center - delta * (1 / scale)
    }

    /// Multiplies the zoom by `factor` (clamped to the limits), keeping the
    /// world point under `anchor` (screen coordinates) where it is.
    mutating func zoom(by factor: Double, about anchor: Vec2) {
        guard factor.isFinite, factor > 0 else { return }
        let fixed = screenToWorld(anchor)
        scale = Self.clamp(scale * factor)
        center = fixed - anchor * (1 / scale)
    }

    private static func clamp(_ s: Double) -> Double {
        guard s.isFinite, s > 0 else { return minScale }
        return min(max(s, minScale), maxScale)
    }
}
