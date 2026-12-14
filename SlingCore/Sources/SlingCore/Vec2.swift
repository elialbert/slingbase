/// A 2D vector in game units. Double precision throughout (see AGENTS.md).
public struct Vec2: Equatable, Hashable, Sendable {
    public var x: Double
    public var y: Double

    public init(_ x: Double, _ y: Double) {
        self.x = x
        self.y = y
    }

    public static let zero = Vec2(0, 0)

    public static func + (a: Vec2, b: Vec2) -> Vec2 { Vec2(a.x + b.x, a.y + b.y) }
    public static func - (a: Vec2, b: Vec2) -> Vec2 { Vec2(a.x - b.x, a.y - b.y) }
    public static func * (v: Vec2, s: Double) -> Vec2 { Vec2(v.x * s, v.y * s) }
    public static func * (s: Double, v: Vec2) -> Vec2 { v * s }

    public func dot(_ other: Vec2) -> Double { x * other.x + y * other.y }
    public var lengthSquared: Double { dot(self) }
    public var length: Double { lengthSquared.squareRoot() }
}

extension Vec2 {
    /// z component of the 3D cross product.
    public func cross(_ other: Vec2) -> Double { x * other.y - y * other.x }
}
