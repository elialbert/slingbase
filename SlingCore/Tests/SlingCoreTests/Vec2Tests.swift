import Testing
@testable import SlingCore

struct Vec2Tests {
    @Test func arithmetic() {
        let a = Vec2(1, 2), b = Vec2(3, -4)
        #expect(a + b == Vec2(4, -2))
        #expect(a - b == Vec2(-2, 6))
        #expect(a * 2 == Vec2(2, 4))
        #expect(2 * a == a * 2)
    }

    @Test func dotAndLength() {
        #expect(Vec2(1, 2).dot(Vec2(3, -4)) == -5)
        // 3-4-5 triangle: exactly representable, so exact equality is fine.
        #expect(Vec2(3, 4).length == 5)
        #expect(Vec2.zero.length == 0)
    }
}
