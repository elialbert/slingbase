import CyclerCore
import Foundation
import SlingCore
import Testing
@testable import Slingbase

/// The active camera by itself (0024): boxes in, cameras out.
struct CyclerFramingTests {
    typealias Framing = CyclerFraming
    typealias Tuning = CyclerFraming.Tuning

    /// An iPhone 17 Pro, upright and on its side: safe area, and the pill's upper edge.
    static let portrait = Framing.Room(width: 402, height: 874, top: 62, pillTop: -437 + 34 + 14 + 58)
    static let landscape = Framing.Room(width: 874, height: 402, left: 62, right: 62, pillTop: -201 + 21 + 14 + 58)
    static let rooms = [portrait, landscape]
    static let limits = 0.2...5.0

    static func box(_ low: Vec2, _ high: Vec2) -> Framing.Box {
        var b = Framing.Box()
        b.add(low)
        b.add(high)
        return b
    }
    static func subject(_ low: Vec2, _ high: Vec2, pulled: Vec2? = nil, mayCloseIn: Bool = true) -> Framing.Subject {
        .init(box: box(low, high), pulled: pulled, mayCloseIn: mayCloseIn)
    }
    static func picked() -> Framing {
        var f = Framing(limits: limits)
        f.attend(pick: .probe(BodyID(9)), isPulling: false)
        return f
    }

    /// Runs `f` for `seconds`; gives the camera after each frame.
    @discardableResult
    static func run(_ f: inout Framing, _ camera: inout Camera, _ seconds: Double, _ subject: Framing.Subject?, _ room: Framing.Room,
                    fps: Double = 60, reducesMotion: Bool = false) -> [Camera] {
        (0..<Int((seconds * fps).rounded())).map { _ in
            if let next = f.frame(1 / fps, camera, subject: subject, in: room, reducesMotion: reducesMotion) { camera = next }
            return camera
        }
    }

    @Test func theRoomIsInsideTheSafeAreaAndAboveThePill() {
        #expect(Self.portrait.low == Vec2(-201, -331) && Self.portrait.high == Vec2(201, 375))
        #expect(Self.landscape.low == Vec2(-375, -108) && Self.landscape.high == Vec2(375, 201))
    }

    @Test(arguments: rooms, [Vec2(500, 300), Vec2(200, 900), Vec2(700, 700)])
    func aBigBoxIsFittedToTheRoom(room: Framing.Room, size: Vec2) {
        let low = Vec2(-40, 120), b = Self.box(low, low + size)
        var f = Self.picked(), camera = Camera(scale: 2)
        Self.run(&f, &camera, 1.5, .init(box: b), room)
        #expect(Framing.holds(b, camera, in: room.inset(Tuning.fitMargin - 0.1)))
        let middle = camera.worldToScreen(low + size * 0.5), want = (room.low + room.high) * 0.5
        // As big as it can be: it reaches the margin one way, and is in the middle that way. The other way it needn't be.
        let on = size * camera.scale, x = on.x / (room.width - 2 * Tuning.fitMargin), y = on.y / (room.height - 2 * Tuning.fitMargin)
        #expect(abs(max(x, y) - 1) < 1e-3)
        #expect(x > y ? abs(middle.x - want.x) < 0.2 : abs(middle.y - want.y) < 0.2)
    }

    @Test(arguments: rooms)
    func theZoomStaysInsideItsLimits(room: Framing.Room) {
        for size in [0.001, 3, 60, 900, 5000, 1e7] {
            for start in [0.2, 0.7, 5] {
                var f = Self.picked(), camera = Camera(center: Vec2(4000, 0), scale: start)
                for c in Self.run(&f, &camera, 1.5, Self.subject(.zero, Vec2(size, size)), room) {
                    #expect(c.scale >= 0.2 - 1e-9 && c.scale <= 5 + 1e-9)
                }
                #expect(camera.scale <= Tuning.closest * 1.001, "a short road fills the screen")
            }
        }
    }

    @Test func nothingMovesInsideTheDeadBand() {
        var f = Self.picked(), camera = Camera(scale: 0.6)
        let before = camera
        for k in 0..<240 {
            // It wobbles, and shortens by a third, inside the view.
            let d = 6 * sin(Double(k)), long = 420 - 0.5 * Double(k)
            Self.run(&f, &camera, 1 / 60, Self.subject(Vec2(-250 + d, -200), Vec2(-250 + d + long, 200 + d)), Self.portrait)
        }
        #expect(camera == before)
    }

    @Test func aBoxThatLeavesIsFittedOnceAndOneMuchTooSmallIsClosedInOn() {
        var f = Self.picked(), camera = Camera(scale: 1)
        Self.run(&f, &camera, 1.5, Self.subject(Vec2(-400, -400), Vec2(400, 400)), Self.portrait)
        let fitted = camera
        // Half as big is well enough,
        Self.run(&f, &camera, 1, Self.subject(Vec2(-200, -200), Vec2(200, 200)), Self.portrait)
        #expect(camera == fitted)
        // less than 45% isn't, unless it isn't to close in.
        Self.run(&f, &camera, 1, Self.subject(Vec2(-160, -160), Vec2(160, 160), mayCloseIn: false), Self.portrait)
        #expect(camera == fitted)
        Self.run(&f, &camera, 1.5, Self.subject(Vec2(-160, -160), Vec2(160, 160)), Self.portrait)
        #expect(abs(camera.scale / fitted.scale - 2.5) < 0.01)
    }

    @Test func aSmallThingAtTheEdgeIsBroughtInNoFurtherThanNeeded() {
        var f = Self.picked(), camera = Camera(scale: 1)
        let at = Vec2(210, 0), r = Vec2(20, 20)
        Self.run(&f, &camera, 1.5, Self.subject(at - r, at + r, mayCloseIn: false), Self.portrait)
        let x = camera.worldToScreen(at).x
        #expect(camera.scale == 1 && x > 60 && x < 120)
        #expect(abs(camera.center.y) < 1e-9)
    }

    /// No jump at the start, on the way, or when it is sent elsewhere half way; and what is in view at both ends is in view all the way.
    @Test func anEaseIsSmoothAndCanBeInterrupted() {
        var f = Self.picked(), camera = Camera(scale: 1.4)
        let first = Self.subject(Vec2(-500, -500), Vec2(100, 100)), second = Self.subject(Vec2(-100, -100), Vec2(900, 500))
        var seen = [camera]
        seen += Self.run(&f, &camera, 0.25, first, Self.portrait)
        seen += Self.run(&f, &camera, 1.5, second, Self.portrait)
        let steps = zip(seen, seen.dropFirst()).map { (a, b) in b.worldToScreen(a.center).length + 200 * abs(log(b.scale / a.scale)) }
        #expect(steps[0] < 12)
        for (a, b) in zip(steps, steps.dropFirst()) { #expect(abs(b - a) < 12) }
        #expect(steps.last! == 0, "it comes to rest")

        f = Self.picked()
        camera = Camera(center: Vec2(300, 0), scale: 0.4)
        let p = Vec2(200, 0)
        for c in Self.run(&f, &camera, 1.5, Self.subject(Vec2(150, -50), Vec2(250, 50)), Self.portrait) {
            #expect(abs(c.worldToScreen(p).x) < 201)
        }
    }

    @Test(arguments: [(false, Tuning.ease), (true, Tuning.reducedEase)])
    func anEaseTakesItsTimeAtAnyFrameRate(reducesMotion: Bool, takes: Double) {
        let wide = Self.subject(Vec2(-300, -300), Vec2(300, 300))
        var ends: [Double] = []
        for fps in [60.0, 120] {
            var f = Self.picked(), camera = Camera(scale: 1)
            let goal = f.fit(wide.box, from: camera, in: Self.portrait)
            Self.run(&f, &camera, takes, wide, Self.portrait, fps: fps, reducesMotion: reducesMotion)
            #expect(abs(camera.scale - goal.scale) < 0.03 * abs(1 - goal.scale))
            ends.append(camera.scale)
        }
        #expect(abs(ends[0] - ends[1]) < 0.003)
    }

    // MARK: Pulling

    @Test(arguments: rooms)
    func whileAFingerPullsItOnlyWidensAboutTheThing(room: Framing.Room) {
        var f = Framing(limits: Self.limits), camera = Camera(scale: 0.68)
        f.attend(pick: nil, isPulling: true)
        let thing = Vec2(60, 40), start = camera.worldToScreen(thing)
        var last = camera.scale
        for k in 0..<300 {
            // The road grows, shrinks away, and grows again.
            let r = 30 + 330 * abs(sin(Double(k) / 60))
            for c in Self.run(&f, &camera, 1 / 60, Self.subject(Vec2(-r, -r), Vec2(r, r), pulled: thing), room) {
                #expect(c.scale <= last + 1e-12)
                last = c.scale
                #expect((c.worldToScreen(thing) - start).length < Tuning.slide * 2)
            }
        }
        Self.run(&f, &camera, 1.5, Self.subject(Vec2(-360, -360), Vec2(360, 360), pulled: thing), room)
        #expect(Framing.holds(Self.box(Vec2(-360, -360), Vec2(360, 360)), camera, in: room))
    }

    @Test func aPullThatBeginsWhileItClosesInStopsThat() {
        var f = Self.picked(), camera = Camera(scale: 0.25)
        let small = (Vec2(-60, -60), Vec2(60, 60))
        Self.run(&f, &camera, 0.2, Self.subject(small.0, small.1), Self.portrait)
        #expect(camera.scale > 0.25)
        f.attend(pick: .probe(BodyID(9)), isPulling: true)
        var last = camera.scale
        for c in Self.run(&f, &camera, 1, Self.subject(small.0, small.1, pulled: .zero), Self.portrait) {
            #expect(c.scale <= last + 1e-12)
            last = c.scale
        }
    }

    /// A thing at the edge with its road the other way: sliding it a little beats shrinking everything about it.
    @Test func aThingAtTheEdgeDoesNotShrinkTheWorld() {
        let f = Framing(limits: Self.limits), from = Camera(scale: 0.68), thing = Vec2(-270, 0)
        let b = Self.box(Vec2(-400, -300), Vec2(300, 300))
        let wide = f.widened(b, about: thing, from: from, most: from.scale, in: Self.portrait)
        let best = f.fit(b, from: from, in: Self.portrait)
        #expect(wide.scale >= best.scale * Tuning.extraWide - 1e-9 && wide.scale <= best.scale + 1e-9)
        #expect(Framing.holds(b, wide, in: Self.portrait))
    }

    // MARK: Whose it is

    @Test func aHandKeepsTheCameraUntilThePickChangesOrAPullBegins() {
        let a = CyclerThing.probe(BodyID(9)), b = CyclerThing.probe(BodyID(10)), big = Self.subject(Vec2(-500, -500), Vec2(500, 500))
        for next in [(b, false), (a, true)] {
            var f = Self.picked(), camera = Camera(scale: 1)
            Self.run(&f, &camera, 0.2, big, Self.portrait)
            f.letGo(pick: a)
            camera = Camera(center: Vec2(50, 50), scale: 2)
            for _ in 0..<60 {
                f.attend(pick: a, isPulling: false)
                Self.run(&f, &camera, 1 / 60, big, Self.portrait)
            }
            #expect(camera == Camera(center: Vec2(50, 50), scale: 2) && !f.isActive)
            f.attend(pick: next.0, isPulling: next.1)
            #expect(f.isActive)
            Self.run(&f, &camera, 1.5, big, Self.portrait)
            #expect(Framing.holds(big.box, camera, in: Self.portrait))
        }
    }

    @Test func whenThePickEndsItGlidesToAStopAndStays() {
        var f = Self.picked(), camera = Camera(scale: 1)
        let big = Self.subject(Vec2(-500, -500), Vec2(500, 500))
        Self.run(&f, &camera, 0.15, big, Self.portrait)
        f.attend(pick: nil, isPulling: false)
        let goal = f.fit(big.box, from: camera, in: Self.portrait).scale
        Self.run(&f, &camera, 1, big, Self.portrait)
        let rest = camera
        #expect(rest.scale > goal * 1.2, "it went on to the fit")
        Self.run(&f, &camera, 1, big, Self.portrait)
        #expect(camera == rest)
    }

    @Test func aLaunchWithNothingInHandIsFittedOnce() {
        var f = Framing(limits: Self.limits), camera = Camera(scale: 1)
        f.attend(pick: nil, isPulling: true)
        f.launched()
        // Its road isn't there yet; then it is; then others are none of its business.
        f.attend(pick: nil, isPulling: false)
        Self.run(&f, &camera, 0.2, nil, Self.portrait)
        #expect(camera.scale == 1)
        let road = Self.subject(Vec2(-300, -300), Vec2(300, 300))
        for _ in 0..<90 {
            f.attend(pick: nil, isPulling: false)
            Self.run(&f, &camera, 1 / 60, road, Self.portrait)
        }
        #expect(Framing.holds(road.box, camera, in: Self.portrait) && !f.isActive)
        let rest = camera
        for _ in 0..<60 {
            f.attend(pick: nil, isPulling: false)
            Self.run(&f, &camera, 1 / 60, Self.subject(Vec2(-900, -900), Vec2(900, 900)), Self.portrait)
        }
        #expect(camera == rest)
    }
}
