import CyclerCore
import Foundation
import SlingCore
import Testing
@testable import Slingbase

/// The active camera by itself (0024, and coming back: 0025): boxes in, cameras out.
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
    static func subject(_ low: Vec2, _ high: Vec2, pulled: Vec2? = nil, isFromHome: Bool = false) -> Framing.Subject {
        .init(box: box(low, high), pulled: pulled, isFromHome: isFromHome)
    }
    /// A square about the middle.
    static func square(_ r: Double, pulled: Vec2? = nil, isFromHome: Bool = false) -> Framing.Subject {
        subject(Vec2(-r, -r), Vec2(r, r), pulled: pulled, isFromHome: isFromHome)
    }
    static let star = BodyID(1), dune = BodyID(3), a = CyclerThing.probe(BodyID(9)), b = CyclerThing.probe(BodyID(10))
    static func resting(at home: Camera = Camera(scale: 0.68)) -> Framing {
        Framing(limits: limits, opening: .init(frame: star, view: home))
    }
    static func picked(home: Camera = Camera(scale: 0.68)) -> Framing {
        var f = resting(at: home)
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
            // It wobbles, and shortens a little, inside the view.
            let d = 6 * sin(Double(k)), long = 420 - 0.14 * Double(k)
            Self.run(&f, &camera, 1 / 60, Self.subject(Vec2(-250 + d, -200), Vec2(-250 + d + long, 200 + d)), Self.portrait)
        }
        #expect(camera == before)
    }

    @Test func aBoxThatLeavesIsFittedOnceAndOneMuchTooSmallIsClosedInOn() {
        var f = Self.picked(), camera = Camera(scale: 1)
        Self.run(&f, &camera, 1.5, Self.subject(Vec2(-400, -400), Vec2(400, 400)), Self.portrait)
        let fitted = camera
        // Seven tenths as big is well enough,
        Self.run(&f, &camera, 2, Self.square(280), Self.portrait)
        #expect(camera == fitted)
        // less than two thirds isn't.
        Self.run(&f, &camera, Tuning.dwell + Tuning.backEase, Self.square(200), Self.portrait)
        #expect(abs(camera.scale / fitted.scale - 2) < 0.05)
    }

    /// It closes in only once the reason has lasted, and what it then holds has to change a good deal again.
    @Test func closingInDoesNotHunt() {
        var f = Self.picked(), camera = Camera(scale: 1)
        Self.run(&f, &camera, 2.5, Self.square(400), Self.portrait)
        var before = camera
        // To and fro over the edge of too small, never for long,
        for _ in 0..<12 {
            Self.run(&f, &camera, 0.3, Self.square(250), Self.portrait)
            Self.run(&f, &camera, 0.1, Self.square(290), Self.portrait)
        }
        #expect(camera == before)
        // small for good: once in,
        Self.run(&f, &camera, 3, Self.square(250), Self.portrait)
        #expect(camera.scale > before.scale * 1.5)
        before = camera
        // and by a third either way it stays there.
        for r in [190.0, 250, 180, 250, 200] { Self.run(&f, &camera, 1, Self.square(r), Self.portrait) }
        #expect(camera == before)
    }

    /// A road that shortens all the way home is followed in, in a few eases and never out.
    @Test func aRoadThatShrinksIsFollowedIn() {
        var f = Self.picked(), camera = Camera(scale: 0.3), moves = 0, wasMoving = false
        for k in 0..<1200 {
            let r = 600 - 0.42 * Double(k), last = camera
            Self.run(&f, &camera, 1 / 60, Self.square(r), Self.portrait)
            #expect(camera.scale >= last.scale - 1e-9)
            if camera != last, !wasMoving { moves += 1 }
            wasMoving = camera != last
        }
        Self.run(&f, &camera, 2, Self.square(96), Self.portrait)
        #expect(moves >= 2 && moves <= 5, "\(moves)")
        #expect(camera.scale > Tuning.closest / Tuning.wide)
    }

    @Test func aSmallThingAtTheEdgeIsBroughtInNoFurtherThanNeeded() {
        var f = Self.picked(home: Camera(scale: 1)), camera = Camera(scale: 1)
        let at = Vec2(210, 0), r = Vec2(20, 20)
        Self.run(&f, &camera, 1.5, Self.subject(at - r, at + r, isFromHome: true), Self.portrait)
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
        var f = Self.resting(), camera = Camera(scale: 0.68)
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
        Self.run(&f, &camera, Tuning.dwell + 0.2, Self.subject(small.0, small.1), Self.portrait)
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
        let f = Self.resting(), from = Camera(scale: 0.68), thing = Vec2(-270, 0)
        let b = Self.box(Vec2(-400, -300), Vec2(300, 300))
        let wide = f.widened(b, about: thing, from: from, most: from.scale, in: Self.portrait)
        let best = f.fit(b, from: from, in: Self.portrait)
        #expect(wide.scale >= best.scale * Tuning.extraWide - 1e-9 && wide.scale <= best.scale + 1e-9)
        #expect(Framing.holds(b, wide, in: Self.portrait))
    }

    // MARK: Whose it is

    @Test func aHandKeepsTheCameraUntilThePickChangesOrAPullBegins() {
        let a = Self.a, b = Self.b, big = Self.subject(Vec2(-500, -500), Vec2(500, 500))
        for next in [(b, false), (a, true)] {
            var f = Self.picked(), camera = Camera(scale: 1)
            Self.run(&f, &camera, 0.2, big, Self.portrait)
            camera = Camera(center: Vec2(50, 50), scale: 2)
            f.letGo(pick: a, at: .init(frame: Self.star, view: camera))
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

    // MARK: Coming back

    /// Runs `f` with this in hand each frame, as the scene does.
    @discardableResult
    static func fly(_ f: inout Framing, _ camera: inout Camera, _ seconds: Double, _ pick: CyclerThing? = nil, isPulling: Bool = false,
                    _ subject: Framing.Subject? = nil) -> [Camera] {
        (0..<Int((seconds * 60).rounded())).map { _ in
            f.attend(pick: pick, isPulling: isPulling)
            run(&f, &camera, 1 / 60, subject, portrait)
            return camera
        }
    }
    static func isClose(_ a: Camera, _ b: Camera) -> Bool { abs(log(a.scale / b.scale)) < 0.03 && (a.center - b.center).length * b.scale < 4 }

    /// Out to a road of 600 either way, with `a` in hand.
    static func wide() -> (Framing, Camera, home: Camera) {
        let home = Camera(center: Vec2(20, -10), scale: 0.68)
        var f = resting(at: home), camera = home
        fly(&f, &camera, 2.5, a, square(600))
        #expect(camera.scale < 0.4)
        return (f, camera, home)
    }

    @Test func whenThePickEndsItWaitsAMomentAndGoesHomeAndStays() {
        var (f, camera, home) = Self.wide()
        let out = camera
        Self.fly(&f, &camera, Tuning.dwell - 0.05)
        #expect(camera == out && !f.isComingHome)
        var last = camera.scale
        for c in Self.fly(&f, &camera, Tuning.backEase + 0.05) {
            #expect(c.scale >= last)
            last = c.scale
        }
        #expect(Self.isClose(camera, home))
        Self.fly(&f, &camera, 2)
        #expect(camera == home && !f.isComingHome)
        #expect(Self.fly(&f, &camera, 30).allSatisfy { $0 == home })
    }

    @Test func aNewPickWithinTheMomentKeepsItOut() {
        var (f, camera, _) = Self.wide()
        let out = camera
        for k in 0..<4 {
            Self.fly(&f, &camera, 0.3)
            Self.fly(&f, &camera, 0.5, k % 2 == 0 ? Self.b : Self.a, Self.square(560))
        }
        #expect(camera == out)
    }

    /// Half way home something else comes to hand, a pull begins, or a hand takes the camera.
    @Test func theWayHomeIsInterruptedWithoutAJump() {
        for isPull in [false, true] {
            var (f, camera, _) = Self.wide()
            var seen = Self.fly(&f, &camera, Tuning.dwell + 0.3)
            let half = camera.scale
            #expect(f.isComingHome)
            seen += Self.fly(&f, &camera, 2, isPull ? nil : Self.b, isPulling: isPull, Self.square(500, pulled: isPull ? .zero : nil))
            #expect(!f.isComingHome && f.isActive && camera.scale < half)
            #expect(Framing.holds(Self.square(500).box, camera, in: Self.portrait))
            let steps = zip(seen, seen.dropFirst()).map { a, b in a.worldToScreen(b.center).length + 200 * abs(log(b.scale / a.scale)) }
            #expect(steps.max()! < 12)
        }
        var (f, camera, _) = Self.wide()
        Self.fly(&f, &camera, Tuning.dwell + 0.3)
        let put = camera
        f.letGo(pick: nil, at: .init(frame: Self.star, view: put))
        #expect(Self.fly(&f, &camera, 5).allSatisfy { $0 == put })
    }

    @Test func homeIsWhereTheHandLastPutIt() {
        var (f, camera, home) = Self.wide()
        #expect(f.home.view == home, "the active camera changed it")
        // Put somewhere while wide: it stays there when the pick ends,
        camera = Camera(center: Vec2(80, 0), scale: 0.9)
        let put = camera
        f.letGo(pick: Self.a, at: .init(frame: Self.star, view: put))
        #expect(Self.fly(&f, &camera, 1, Self.a, Self.square(600)).allSatisfy { $0 == put })
        #expect(Self.fly(&f, &camera, 3).allSatisfy { $0 == put })
        // and comes back there from the next road.
        Self.fly(&f, &camera, 2, Self.b, Self.square(600))
        #expect(camera.scale < 0.4)
        Self.fly(&f, &camera, 4)
        #expect(camera == put)
        // Turning the phone changes the opening view, and not a chosen one.
        f.open(at: Camera(scale: 0.4))
        #expect(f.home.view == put)
        var g = Self.resting()
        g.open(at: Camera(scale: 0.4))
        #expect(g.home.view.scale == 0.4)
    }

    @Test func homeInTheFrameOfSomethingLostIsTheStarsAgain() {
        var (f, camera, home) = Self.wide()
        let there = Framing.Home(frame: BodyID(9), view: Camera(scale: 1))
        f.letGo(pick: nil, at: there)
        f.lost(BodyID(10))
        #expect(f.home == there)
        f.lost(BodyID(9))
        #expect(f.home == .init(frame: Self.star, view: home))
        Self.fly(&f, &camera, 3)
        #expect(camera == home)
    }

    @Test func homeInAnotherFrameIsForTheCallerToGoTo() {
        var (f, camera, _) = Self.wide()
        f.letGo(pick: Self.a, at: .init(frame: Self.dune, view: Camera(scale: 1)))
        let put = camera
        for k in 0..<60 {
            f.attend(pick: nil, isPulling: false)
            #expect(f.frame(1 / 60, camera, subject: nil, in: Self.portrait, isHomeElsewhere: true) == nil)
            if k == 10 { #expect(!f.isComingHome) }
        }
        #expect(f.isComingHome && camera == put)
        // (not under a finger)
        _ = f.frame(1 / 60, camera, subject: nil, in: Self.portrait, isStill: true, isHomeElsewhere: true)
        #expect(!f.isComingHome)
    }

    /// A pull that comes to nothing: home with nothing in hand, else the view there was.
    @Test func aPullCalledOffGoesBackToWhatItWas() {
        let far = Self.square(700, pulled: .zero)
        var f = Self.resting(), camera = Camera(scale: 0.68)
        Self.fly(&f, &camera, 2, isPulling: true, far)
        #expect(camera.scale < 0.4)
        // Back in the dead zone with the finger down: it waits for that to lift.
        for _ in 0..<90 {
            f.attend(pick: nil, isPulling: false, isTouching: true)
            _ = f.frame(1 / 60, camera, subject: nil, in: Self.portrait, isStill: true).map { camera = $0 }
        }
        #expect(camera.scale < 0.4)
        Self.fly(&f, &camera, 3)
        #expect(camera == f.home.view)

        // A probe in hand, whose view it was; and one with the view the player gave it.
        for isByHand in [false, true] {
            f = Self.resting()
            camera = Camera(scale: 0.68)
            Self.fly(&f, &camera, 2.5, Self.a, Self.square(250))
            if isByHand {
                camera = Camera(center: Vec2(30, 30), scale: 1.1)
                f.letGo(pick: Self.a, at: .init(frame: Self.star, view: camera))
            }
            let was = camera
            Self.fly(&f, &camera, 2, Self.a, isPulling: true, far)
            #expect(camera.scale < 0.4)
            Self.fly(&f, &camera, 3.5, Self.a, Self.square(250))
            #expect(camera == was && f.isActive == !isByHand)
        }
    }

    @Test func aPullThatDidSomethingKeepsItsRoadInView() {
        var f = Self.resting(), camera = Camera(scale: 0.68)
        Self.fly(&f, &camera, 2, Self.a, isPulling: true, Self.square(700, pulled: .zero))
        f.acted()
        Self.fly(&f, &camera, 4, Self.a, Self.square(700))
        #expect(camera.scale < 0.4 && f.isActive)
    }

    @Test func aLaunchWithNothingInHandIsWatchedAndThenLeft() {
        var f = Self.resting(), camera = Camera(scale: 0.68)
        let home = camera
        f.attend(pick: nil, isPulling: true)
        f.launched()
        // Its road isn't there yet; then it is; then others are none of its business.
        Self.fly(&f, &camera, 0.2)
        #expect(camera == home)
        Self.fly(&f, &camera, 1.8, nil, Self.square(400))
        #expect(Framing.holds(Self.square(400).box, camera, in: Self.portrait) && f.isActive)
        Self.fly(&f, &camera, Tuning.look + Tuning.ease - 1.85, nil, Self.square(900))
        #expect(Framing.holds(Self.square(400).box, camera, in: Self.portrait) && !f.isComingHome)
        #expect(!Framing.holds(Self.square(900).box, camera, in: Self.portrait))
        Self.fly(&f, &camera, 0.1 + Tuning.backEase, nil, Self.square(900))
        #expect(Self.isClose(camera, home) && !f.isActive)
        // One whose road never comes is not waited for for ever.
        Self.fly(&f, &camera, 2)
        f.attend(pick: nil, isPulling: true)
        f.launched()
        Self.fly(&f, &camera, Tuning.look + 0.1)
        #expect(!f.isLastLook && camera == home)
    }

    /// Long, short and long again, a second apart: out once, and home once.
    @Test func launchesInARowDoNotPump() {
        var f = Self.resting(), camera = Camera(scale: 0.68), seen = [camera]
        for r in [600.0, 200, 590] {
            seen += Self.fly(&f, &camera, 0.5, isPulling: true, Self.square(r, pulled: .zero))
            f.launched()
            seen += Self.fly(&f, &camera, 1, nil, Self.square(r))
        }
        #expect(zip(seen, seen.dropFirst()).allSatisfy { $1.scale <= $0.scale + 1e-9 })
        #expect(camera.scale < 0.4)
        Self.fly(&f, &camera, 4)
        #expect(camera == f.home.view)
    }

    /// Tide or a station: at home if home shows it, and otherwise at home's scale.
    @Test func whatIsHeldFromHomeDoesNotStayWide() {
        var (f, camera, home) = Self.wide()
        Self.fly(&f, &camera, 3, .tide, Self.square(60, isFromHome: true))
        #expect(camera == home && f.isActive)
        (f, camera, home) = Self.wide()
        let away = Self.subject(Vec2(400, 0), Vec2(460, 60), isFromHome: true)
        Self.fly(&f, &camera, 3, .tide, away)
        #expect(abs(camera.scale - home.scale) < 1e-9 && Framing.holds(away.box, camera, in: Self.portrait))
        // It goes by the edge of home: one move out, and one back.
        var moves = 0, wasMoving = false
        for k in 0..<1200 {
            let x = 230 + 70 * sin(Double(k) / 1200 * .pi), last = camera
            if k == 0 { camera = home }
            Self.fly(&f, &camera, 1 / 60, .tide, Self.subject(Vec2(x - 20, 0), Vec2(x, 20), isFromHome: true))
            if k > 0, camera != last, !wasMoving { moves += 1 }
            wasMoving = k > 0 && camera != last
        }
        #expect(moves <= 2, "\(moves)")
    }
}
