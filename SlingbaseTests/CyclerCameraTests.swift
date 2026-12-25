import CyclerCore
import Foundation
import SlingCore
import Testing
@testable import Slingbase

extension CyclerPlayer {
    var camera: Camera { scene.frameCamera.camera }
    /// What the active camera should hold is in view, clear of the pill (give or take the dead band's `slack`).
    func isFramed(slack: Double = 0) -> Bool {
        scene.subjectForTesting.map { CyclerFraming.holds($0, camera, in: scene.roomForTesting.inset(-slack)) } ?? false
    }

    /// Frames, with the roads asked for in them worked out.
    mutating func fly(_ seconds: Double, each: (CyclerPlayer) -> Void = { _ in }) async throws {
        let game = game
        for _ in 0..<Int(seconds * 60) {
            frames(1)
            if game.isLookingAhead { try await wait("no road") { !game.isLookingAhead } }
            each(self)
        }
    }

    /// Two fingers, spread or closed by `factor` about `middle`, and both lifted.
    mutating func pinch(by factor: Double, about middle: Vec2 = Vec2(0, 100)) {
        let arm = Vec2(60, 0)
        down(middle - arm)
        frames(2)
        secondFinger(middle + arm)
        for k in 1...6 {
            let now = 1 + (factor - 1) * Double(k) / 6
            move(middle - arm * now)
            secondMove(middle + arm * now)
            frames(1)
        }
        up(middle - arm * factor)
        frames(2)
        secondUp(middle + arm * factor)
    }

    /// What a hand can have done: what is logged, its flame, and what was heard.
    func expectNothingDone(since log: Int, sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(launches.count == log && game.aim == nil, sourceLocation: sourceLocation)
    }
}

@MainActor
struct CyclerCameraTests {
    nonisolated static let sizes = [CGSize(width: 390, height: 844), CGSize(width: 844, height: 390)]

    @Test(arguments: sizes)
    func aPickedProbesRoadIsInViewWithinASecondAndStays(size: CGSize) async throws {
        var p = CyclerPlayer.flying([(20, 9), (180, 3)], then: 3)
        p.scene.size = size
        p.frames(2)
        // Close in on it, so that its road is well off the screen.
        p.scene.zoom(by: 3, about: p.at(p.first))
        p.tap(p.at(p.first))
        try await p.fly(1)
        #expect(p.isFramed())
        // Its road is worked out again more than once; the view moves only now and then.
        var moves = 0, last = p.camera, wasMoving = false, turns = 0
        try await p.fly(11) { p in
            #expect(p.isFramed(slack: 30))
            let isMoving = p.camera != last
            if isMoving { moves += 1 }
            if isMoving, !wasMoving { turns += 1 }
            (last, wasMoving) = (p.camera, isMoving)
        }
        #expect(turns <= 3 && moves < 4 * 60, "\(turns) moves, \(moves) frames")
    }

    @Test(arguments: sizes)
    func theLongestLaunchIsFramedAsItIsPulledAndFliesAsShown(size: CGSize) async throws {
        var p = CyclerPlayer()
        p.scene.size = size
        p.frames(2)
        p.scene.zoom(by: 1.6, about: p.tide)
        let start = p.tide, scale = p.camera.scale
        p.down(start)
        for k in 1...30 {
            p.move(start + Vec2(-20, -5) * Double(k) * 0.25)
            try await p.fly(1.0 / 60)
        }
        var last = p.camera.scale
        try await p.fly(1.2) { p in
            #expect(p.camera.scale <= last + 1e-12)
            last = p.camera.scale
        }
        #expect(p.isFramed(slack: 1) && p.camera.scale < scale)
        #expect((p.tide - start).length < 120, "Tide ran from under the finger")
        let shown = try #require(p.game.aim?.shown), planned = try #require(shown.planned)
        p.up(try #require(p.game.aim?.finger))
        #expect(p.launches.last?.action == .launch(planned.launch) && p.launches.last?.step == planned.step)
        p.expectFlight(along: shown, samples: 60)
    }

    @Test func aNudgeThatGrowsTheRoadIsFramed() async throws {
        var p = CyclerPlayer.flying()
        p.pick(p.first)
        try await p.fly(1)
        p.scene.zoom(by: 2, about: p.at(p.first))
        try await p.aim(from: p.empty, Vec2(-150, 60))
        try await p.fly(1.3)
        #expect(p.isFramed(slack: 1))
        let shown = try #require(p.game.aim?.shown), nudge = try #require(shown.nudge)
        p.up(try #require(p.game.aim?.finger))
        #expect(p.nudges == [nudge])
        try await p.fly(1)
        #expect(p.isFramed())
    }

    /// The same finger does the same, whatever the camera does under it.
    @Test func aPullMeansTheSameHoweverTheCameraMoves() async throws {
        var launched: [CyclerAction] = [], nudged: [CyclerAction] = [], moved: [Bool] = []
        for zoom in [0.3, 4.0] {
            var p = CyclerPlayer()
            p.scene.zoom(by: zoom, about: .zero)
            p.scene.pan(by: p.tide * -1)
            let camera = p.camera
            try await p.aim(Vec2(-90, 50))
            try await p.fly(0.5)
            moved.append(p.camera != camera)
            p.up(try #require(p.game.aim?.finger))
            launched.append(try #require(p.launches.last?.action))

            p = CyclerPlayer.flying()
            p.pick(p.first)
            p.scene.zoom(by: zoom, about: .zero)
            p.frames(1)
            // (straight to the game: where nothing is near is not the same in both views)
            p.game.beginNudge(of: p.first, at: Vec2(10, 20), onIt: false)
            p.game.movePull(to: Vec2(10, 20) + Vec2(80, -70))
            try await p.fly(0.5)
            nudged.append(try #require(p.game.endPull()))
        }
        #expect(moved == [false, true])
        #expect(launched[0] == launched[1] && nudged[0] == nudged[1])
    }

    @Test func aHandOnTheCameraKeepsItUntilTheNextPullOrPick() async throws {
        var p = CyclerPlayer.flying()
        p.pick(p.first)
        try await p.fly(1)
        let log = p.launches.count
        p.pinch(by: 3)
        let put = p.camera
        try await p.fly(4)
        #expect(p.camera == put && p.picked == p.first)
        p.expectNothingDone(since: log)
        // Landing, and staying in the dead zone, is not a pull.
        let from = p.empty
        p.down(from)
        p.move(from + Vec2(8, 8))
        try await p.fly(0.5)
        #expect(p.camera == put)
        p.move(from + Vec2(60, 40))
        try await p.fly(1.3)
        #expect(p.camera != put && p.isFramed(slack: 1))
        p.up(from)
        p.frames(60)

        p.pinch(by: 2)
        let again = p.camera, other = p.game.state.probes[1].id
        try await p.fly(0.5)
        #expect(p.camera == again)
        p.game.pick(.probe(other))
        try await p.fly(1.2)
        #expect(p.camera != again && p.isFramed())
    }

    @Test func withNothingPickedItNeverMoves() async throws {
        var p = CyclerPlayer.flying()
        let camera = p.scene.frameCamera
        try await p.fly(5)
        #expect(p.scene.frameCamera == camera)
        try await p.fly(25)
        #expect(p.scene.frameCamera == camera)
        // A pick let go of, where a hand has put the view: that is home.
        p.pick(p.first)
        try await p.fly(1)
        p.pinch(by: 0.5)
        let left = p.scene.frameCamera
        p.game.unpick()
        try await p.fly(3)
        #expect(p.scene.frameCamera == left && left != camera)
    }

    /// The camera is back at `home`, or as good as.
    private func expectHome(_ p: CyclerPlayer, _ home: Camera, sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(CyclerFramingTests.isClose(p.camera, home), "\(p.camera), not \(home)", sourceLocation: sourceLocation)
        #expect(p.scene.frameCamera.frame == Cycler.star, sourceLocation: sourceLocation)
    }

    /// A pull all the way: far out, with the finger still down.
    private func pullFar(_ p: inout CyclerPlayer) async throws {
        let v = try #require(p.game.session.world.body(Cycler.tide)?.velocity)
        try await p.aim(v * (-140 / v.length))
        try await p.fly(1.3)
    }

    @Test(arguments: sizes)
    func aLongLaunchFromTheOpeningViewComesBackToIt(size: CGSize) async throws {
        var p = CyclerPlayer()
        p.scene.size = size
        p.frames(2)
        let home = p.camera
        // Upright, a road that leaves: followed to the system's edge and no further (0031).
        // On its side the opening view shows that already, so the pull there is one whose
        // road goes down, under the pill.
        let isUpright = size.width < size.height
        if isUpright {
            try await pullFar(&p)
        } else {
            try await p.aim(Vec2(-70, -121))
            try await p.fly(1.3)
        }
        let wide = p.camera.scale
        #expect(wide < home.scale * 0.9, "\(wide) from \(home.scale)")
        p.up(try #require(p.game.aim?.finger))
        try await p.fly(1.5)
        #expect(p.camera.scale <= wide * 1.001, "it was not watched")
        var last = p.camera.scale
        try await p.fly(2.5) { p in
            #expect(p.camera.scale >= last - 1e-9)
            last = p.camera.scale
        }
        expectHome(p, home)
        try await p.fly(1)
        let rest = p.camera
        #expect(rest == home)
        try await p.fly(30) { #expect($0.camera == rest) }
    }

    @Test func threeLaunchesASecondApartDoNotPump() async throws {
        var p = CyclerPlayer.flying([], then: 0), seen: [Double] = []
        let home = p.camera
        for _ in 0..<3 {
            try await pullFar(&p)
            seen.append(p.camera.scale)
            p.up(try #require(p.game.aim?.finger))
            try await p.fly(1) { seen.append($0.camera.scale) }
        }
        #expect(p.launches.count == 3)
        #expect(zip(seen, seen.dropFirst()).allSatisfy { $1 <= $0 + 1e-9 }, "it came in between")
        try await p.fly(4.5)
        expectHome(p, home)
    }

    @Test func aHugeRoadLetGoOfLeadsHome() async throws {
        var p = CyclerPlayer.flying([(20, 9), (180, 3)], then: 3)
        let home = p.camera
        p.pick(p.first)
        try await p.fly(1.5)
        #expect(p.camera != home)
        let out = p.camera
        p.tap(p.pill(.letGo))
        #expect(p.game.picked == nil)
        p.frames(12)
        #expect(p.camera == out, "it did not wait")
        try await p.fly(2.5)
        expectHome(p, home)
    }

    @Test func aLongPullTakenBackReturnsTheView() async throws {
        var p = CyclerPlayer()
        let home = p.camera, start = p.tide
        try await pullFar(&p)
        // (to the edge of the system and no further, 0031)
        #expect(p.camera.scale < home.scale * 0.9)
        p.move(start + Vec2(3, 3))
        try await p.fly(1)
        #expect(p.camera.scale < home.scale * 0.9, "it moved under a finger")
        p.up(start + Vec2(3, 3))
        #expect(p.launches.isEmpty)
        try await p.fly(3)
        expectHome(p, home)
        // And one the system took away.
        try await pullFar(&p)
        p.scene.interrupt()
        try await p.fly(3)
        expectHome(p, home)
    }

    /// Followed by a double tap, let go of for a pull, and followed again; lost, it is the star's view that is home.
    @Test func aFollowedProbeIsFollowedAgainUntilItIsLost() async throws {
        var p = CyclerPlayer.flying()
        let id = p.first, home = p.camera
        p.scene.follow(id)
        p.frames(60)
        try await pullFar(&p)
        #expect(p.scene.frameCamera.frame == Cycler.star)
        p.up(try #require(p.game.aim?.finger))
        var last = p.at(id)
        try await p.fly(5) { p in
            #expect((p.at(id) - last).length < 25, "a jump")
            last = p.at(id)
        }
        #expect(p.scene.frameCamera.frame == id && p.at(id).length < 1)
        p.game.retire(id)
        p.frames(3)
        #expect(p.scene.frameCamera.frame == Cycler.star && p.game.state.probe(id) == nil)
        try await p.fly(3)
        expectHome(p, home)
    }

    /// Where the finger lands while the view is on its way back.
    enum Landing: CaseIterable { case tide, empty, pill }

    /// It stops in the very frame, stays while the finger does, does nothing else, and then goes on home.
    @Test(arguments: Landing.allCases)
    func aFingerStopsTheWayHome(landing: Landing) async throws {
        var p = CyclerPlayer()
        let home = p.camera
        try await pullFar(&p)
        p.up(try #require(p.game.aim?.finger))
        let wide = p.camera.scale
        if landing == .pill {
            // Tide in hand while its launch is watched: its pill is up, and the active camera has the way back.
            try await p.fly(0.5)
            p.tap(p.tide)
        }
        for _ in 0..<300 where p.camera.scale < wide * 1.1 { try await p.fly(1.0 / 60) }
        #expect(p.camera.scale >= wide * 1.1 && p.camera.scale < home.scale * 0.97, "it is not on its way")
        #expect(p.scene.framingForTesting.isActive == (landing == .pill))

        let at = switch landing {
        case .tide: p.tide
        case .empty: p.empty
        case .pill: p.scene.pill.middle
        }
        let stopped = p.scene.frameCamera, log = p.launches, thing = p.game.picked?.thing
        p.down(at)
        #expect((p.scene.pill.press != nil) == (landing == .pill))
        try await p.fly(1) { #expect($0.scene.frameCamera == stopped) }
        p.up(at)
        #expect(p.launches == log && p.game.aim == nil && p.game.picked?.thing == thing)
        try await p.fly(4)
        expectHome(p, home)
        #expect(p.launches == log)
    }

    @Test func aFingerStopsTheWayBackToAFollowedProbe() async throws {
        var p = CyclerPlayer.flying()
        let id = p.first
        p.scene.follow(id)
        p.frames(60)
        try await pullFar(&p)
        p.up(try #require(p.game.aim?.finger))
        for _ in 0..<300 where p.scene.frameCamera.frame != id { try await p.fly(1.0 / 60) }
        try await p.fly(0.4)
        #expect(p.scene.frameCamera.isSwitching)
        let star = p.at(Cycler.star), scale = p.camera.scale, log = p.launches, from = p.empty
        p.down(from)
        try await p.fly(1) { p in
            #expect((p.at(Cycler.star) - star).length < 1e-9 && p.camera.scale == scale)
        }
        p.up(from)
        #expect(p.launches == log && p.game.aim == nil && p.game.picked == nil)
        // And then it is followed again.
        try await p.fly(3)
        #expect(p.scene.frameCamera.frame == id && p.at(id).length < 1 && p.launches == log)
    }

    /// The opening view of a phone on its side is another one; and it is home there.
    @Test func turningThePhoneWhileItIsWideLeadsToTheNewOpeningView() async throws {
        var p = CyclerPlayer()
        try await pullFar(&p)
        p.scene.size = Self.sizes[1]
        try await p.fly(3)
        var other = CyclerPlayer()
        other.scene.size = Self.sizes[1]
        other.frames(2)
        expectHome(p, other.camera)
    }

    @Test func tideInHandDoesNotCloseIn() async throws {
        var p = CyclerPlayer()
        p.scene.zoom(by: 0.4, about: .zero)
        let camera = p.camera
        p.tap(p.tide)
        try await p.fly(3)
        #expect(p.game.picked?.thing == .tide && p.camera == camera)
    }

    /// In the frame of a planet the fit is made as the road is drawn there; a followed probe is let go of for its road.
    @Test func aFollowedPlanetStaysTheFrameAndAProbeDoesNot() async throws {
        var p = CyclerPlayer.flying()
        let dune = p.game.system.planets[1].id
        p.scene.follow(dune)
        p.frames(60)
        p.game.pick(.probe(p.first))
        try await p.fly(1.5)
        #expect(p.scene.frameCamera.frame == dune && p.isFramed())

        // Followed by a double tap, it is in the middle, picked as it is, until the next pull.
        p = CyclerPlayer.flying()
        let id = p.first, at = p.at(id)
        for _ in 0..<2 {
            p.down(at)
            p.frames(4)
            p.up(at)
            p.frames(4)
        }
        #expect(p.scene.frameCamera.frame == id)
        try await p.fly(1)
        #expect(p.at(id).length < 1 && p.picked == id)
        let before = p.at(Cycler.tide)
        try await p.aim(from: p.empty, Vec2(60, 30))
        #expect((p.at(Cycler.tide) - before).length < 5, "the view jumped")
        try await p.fly(1.3)
        #expect(p.scene.frameCamera.frame == Cycler.star && p.isFramed(slack: 1))
    }

    @Test func turningThePhoneFitsAgain() async throws {
        var p = CyclerPlayer.flying([(20, 9), (180, 3)], then: 3)
        p.pick(p.first)
        try await p.fly(1)
        p.scene.size = Self.sizes[1]
        try await p.fly(1.2)
        #expect(p.isFramed())
    }
}

/// A hand that reaches for the camera does nothing else.
@MainActor
struct CyclerReachingTests {
    /// A pull of each kind, held with its road or arrow up.
    enum Kind: CaseIterable { case launch, nudge, turn, builderLaunch, builderNudge }

    private func pulling(_ kind: Kind) async throws -> CyclerPlayer {
        var p = switch kind {
        case .launch, .nudge: CyclerPlayer.flying()
        case .turn: CyclerPlayer.staged()
        case .builderLaunch: CyclerPlayer.late()
        case .builderNudge: try await CyclerPlayer.sending(short: 6)
        }
        switch kind {
        case .launch: try await p.aim(Vec2(-90, 50))
        case .nudge:
            p.pick(p.first)
            try await p.aim(from: p.empty, Vec2(-90, 50))
        case .turn:
            _ = try await p.build(.gate)
            let from = p.clear
            p.down(from)
            p.move(from + Vec2(0, 80))
            p.frames(3)
            #expect(p.game.aim?.turn != nil)
        case .builderLaunch:
            #expect(p.game.choose(.builder))
            try await p.aim(Vec2(-90, 50))
            #expect(p.game.aim?.shown?.path.probe.isBuilder == true)
        case .builderNudge: try await p.aim(from: p.empty, Vec2(-90, 50))
        }
        return p
    }

    @Test(arguments: Kind.allCases, [true, false])
    func aPullThatBecomesAPinchDoesNothing(kind: Kind, firstLiftsFirst: Bool) async throws {
        var p = try await pulling(kind)
        let feedback = CyclerFeedback()
        feedback.attach(to: p.scene)
        feedback.touched()
        p.frames(2)
        var heard: [CyclerCue] = []
        let isFlung = { (cue: CyclerCue) in if case .fling = cue { true } else { cue == .turn } }
        feedback.onCue = { heard.append($0) }
        let log = p.launches.count, thing = p.game.picked?.thing, finger = try #require(p.game.aim?.finger), sparks = p.scene.sparks.countForTesting
        p.secondFinger(finger + Vec2(100, 60))
        #expect(p.game.aim == nil)
        p.move(finger + Vec2(-30, 0))
        p.secondMove(finger + Vec2(140, 90))
        #expect(p.scene.sparks.countForTesting == sparks)
        p.frames(3)
        if firstLiftsFirst { p.up(finger) } else { p.secondUp(finger) }
        p.frames(3)
        // What is left on the glass moves nothing.
        let camera = p.camera
        if firstLiftsFirst { p.secondMove(finger + Vec2(0, 200)) } else { p.move(finger + Vec2(0, 200)) }
        #expect(p.camera == camera)
        if firstLiftsFirst { p.secondUp(finger) } else { p.up(finger) }
        p.frames(30)
        p.expectNothingDone(since: log)
        #expect(p.game.picked?.thing == thing && !heard.contains(where: isFlung))
    }

    @Test func aFingerThatLandsRightAfterAPinchDoesNothing() {
        var p = CyclerPlayer.flying()
        p.pick(p.first)
        let log = p.launches.count, other = p.game.state.probes[1].id
        p.pinch(by: 0.8)
        p.frames(12)        // 0.2 s
        let from = p.empty, camera = p.camera
        p.down(from)
        p.move(from + Vec2(80, 40))
        p.frames(20)
        p.up(from + Vec2(80, 40))
        p.expectNothingDone(since: log)
        #expect(p.camera == camera && p.picked == p.first)
        // Nor does a tap: it neither picks nor lets go.
        p.pinch(by: 0.9)
        p.frames(6)
        p.tap(p.at(other))
        #expect(p.picked == p.first)
        p.pinch(by: 0.9)
        p.frames(6)
        p.tap(p.empty)
        #expect(p.picked == p.first)

        // Another pinch so soon is one, and once it has settled a pull is a pull.
        let scale = p.camera.scale
        p.pinch(by: 2)
        p.pinch(by: 1.5)
        #expect(p.camera.scale > scale * 2)
        p.frames(16)
        let start = p.empty
        p.down(start)
        p.move(start + Vec2(80, 40))
        p.frames(2)
        p.up(start + Vec2(80, 40))
        #expect(p.launches.count == log + 1)
    }

    @Test(arguments: Kind.allCases)
    func aPullShorterThanTheDeadZoneDoesNothing(kind: Kind) async throws {
        var p = try await pulling(kind)
        let start = try #require(p.game.aim?.start), log = p.launches.count
        for back in [Vec2(9, 9), Vec2(0, -CyclerTouch.deadZone)] {
            p.move(start + back)
            p.frames(2)
            #expect(p.game.aim?.want == nil && p.game.aim?.turn == nil)
        }
        p.up(start + Vec2(0, -CyclerTouch.deadZone))
        p.frames(20)
        p.expectNothingDone(since: log)
    }
}
