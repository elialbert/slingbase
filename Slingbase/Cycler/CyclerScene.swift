import CyclerCore
import SlingCore
import SpriteKit
import UIKit

/// Cycler on screen. Each frame: hand the frame's time to the game (which
/// steps the session by whole fixed steps), light what happened, then draw the
/// moment between the last two steps through the camera. The scene never
/// touches the session, and nothing here uses SpriteKit physics.
///
/// Nothing is made per frame: textures are painted when the scene is, and
/// whatever comes and goes is drawn with fixed pools of sprites.
///
/// A finger on Tide pulls back to launch (`CyclerGame`). One on a probe picks it,
/// and a pull bends its orbit; while one is picked, so does a pull from empty
/// space, and the pill at the bottom is up for it. A pick lapses by itself.
/// Building is the same hand: a tap on Tide picks it, and its pill holds what
/// can be flung; a seed in flight is a probe that stays picked, and its pill
/// unfolds it; a station is picked by a tap, and while a gate is, a pull turns it.
/// With nothing picked one finger pans; two always zoom. A double tap follows a
/// planet or a probe, and on empty space goes back to the star.
///
/// While something is picked or pulled on, the view holds it and its road by
/// itself (`CyclerFraming`), until a hand moves the camera, and afterwards goes
/// back to the view the player last chose. It does so in the frame of a planet
/// that is followed; a probe is not followed meanwhile, since its road can only
/// be held in view by a view that stays put.
@MainActor
final class CyclerScene: SKScene, CyclerHands {
    let game: CyclerGame
    /// Every event of the game, once, as it is lit. For sound and touch.
    var onEvent: ((CyclerEvent) -> Void)?
    /// Once a frame, with its real seconds (clamped), after it is drawn; and
    /// as fingers land. For sound and touch.
    var onFrame: ((Double) -> Void)?
    var onTouch: (() -> Void)?
    /// What the hand did that is no event of the rules, to be heard.
    var onHand: ((CyclerCue) -> Void)?
    /// Keeps the game on disk; nil: nobody does.
    var keeper: CyclerKeeper?
    /// The button that starts over is being held, or asked about: another game may be wanted soon;
    var onWindDown: (() -> Void)?
    /// it has been held to the end, and this game is over;
    var onStartOver: (() -> Void)?
    /// and now there is nothing left of it to be seen.
    var onDark: (() -> Void)?
    /// A finger is on one of the pill's buttons.
    var isOnPillButton: Bool { pill.press?.button != nil }

    private(set) var frameCamera = FrameCamera(frame: Cycler.star, camera: Camera(scale: 1))
    /// Zoom limits, points per world unit.
    static let zoom = 0.2...5.0

    private let fingers = CyclerFingers()
    private var voice: CyclerVoice?
    private var framing = CyclerFraming(limits: CyclerScene.zoom, opening: .init(frame: Cycler.star, view: Camera(scale: 1)))
    /// The view keeps still until then (`CyclerGame.time`): a tap may be the first half of a double tap.
    private var stillUntil = 0.0
    /// The change of frame there is, is the active camera's way back to a probe that is followed, and not the player's.
    private var isSwitchingHome = false
    private var lastUpdateTime: TimeInterval?
    private var projection = CyclerProjection()

    private(set) var pill = CyclerPill()
    private var spot = CyclerSpot()
    /// What the finger that is down began as: on the pill; having picked, so
    /// that its lift isn't a tap on something else; what was picked before it,
    /// for a pinch to give back; what a tap would pick, as things were when it landed.
    private var touch = (onPill: false, hasPicked: false, before: CyclerThing?.none, near: CyclerThing?.none)

    private(set) var curtain = CyclerCurtain()
    /// The hold that starts over is under way, and how many thirds of it are done.
    private var isWindingDown = false, holdTicks = 0
    private let veil = SKSpriteNode(color: .rgb(5, 7, 18), size: .zero)

    private(set) var flashes = CyclerFlashes()
    private(set) var flow = CyclerFlowLight()
    /// The rings as they look.
    private(set) var ringLight: CyclerRingLight
    /// The light of the closed ones, and how wild it has all become (0034).
    private(set) var frenzy: CyclerFrenzy
    /// The planet that has just been converted, for as long as the camera looks at it.
    private var beheld: BodyID?
    private(set) var sparks = CyclerSparks()
    /// The step each probe last handed ore over at: one ripple a pass, however long the stream.
    private var lastDelivery: [BodyID: Int] = [:]

    // Drawing, from the back. Lights are added to what is under them, so their
    // pools only need to be the right side of things that cover.
    private let backdrop: CyclerBackdrop
    private let backLights: GlowPool, rockLights: GlowPool, frontLights: GlowPool, sparkLights: GlowPool
    private let threads: LinePool
    private let darts: MarkPool
    private let rings: RingPool
    /// The pools everything but roads, aim and sparks is drawn with.
    private let worldPools: [SpritePool]
    private let rocks: CyclerRocks
    private let slingers: CyclerSlingers
    private let panels: CyclerRingsView
    private let blaze: CyclerFrenzyView
    private let builder: CyclerBuilder
    private let tide: CyclerTide
    private let probes: CyclerProbes
    private let stations: CyclerStations
    private let buildView: CyclerBuildView
    private let look: CyclerRoadView, ahead: CyclerRoadView
    private let aimView: CyclerAimView
    private let reticle: CyclerReticle
    private let pillView: CyclerPillView
    private var builderCall = CyclerBuilderCall()
    private let builderBloom: CyclerBuilderBloom
    private let hole: CyclerHole
    /// Everything that fades as the star draws the system in.
    private var fading: [SKNode] = []

    /// The finished game's end, once it has begun (0030): from then on touches do nothing.
    private(set) var ending: CyclerEnding?
    #if DEBUG
    /// Holds the ending at this many seconds in, for a picture of it.
    var endingHeldAt: Double?
    /// The same for the flare of the last ring that closed, which begins again.
    var flareHeldAt: Double? { didSet { frenzy.flareAgain() } }
    #endif
    var isEnding: Bool { ending != nil }
    var reducesMotion: () -> Bool = { UIAccessibility.isReduceMotionEnabled }
    /// The next game couldn't be saved: seconds until it is tried again.
    private var retryAfter: Double?
    /// Nothing to be seen: what comes next may take its place.
    var isDark: Bool { curtain.act == .leaving && curtain.dark >= 1 }
    private static let retrySeconds = 4.0

    #if DEBUG
    private var frameStats = FrameStats()
    private let statsLabel = SKLabelNode(fontNamed: "Menlo")
    private var demo = CyclerDemo()
    #endif

    /// `isNext`: it takes the place of a game that was left, and comes out of the dark.
    init(game: CyclerGame = CyclerGame(), size: CGSize = CGSize(width: 390, height: 844), isNext: Bool = false) {
        self.game = game
        if isNext { curtain = .down }
        ringLight = CyclerRingLight(game.state.rings)
        frenzy = CyclerFrenzy(ringLight, in: game.state)
        let system = game.system, stones = game.state.rocks, textures = CyclerTextures(rocks: stones)
        backdrop = CyclerBackdrop(system)
        backLights = GlowPool(16, textures, z: 5.4)
        rockLights = GlowPool(66 + 3 * stones.count, textures, z: 9)
        frontLights = GlowPool(470, textures, z: 14)
        sparkLights = GlowPool(CyclerSparks.capacity, textures, z: 16)
        threads = LinePool(420, textures, z: 13)
        // (a seed is two)
        darts = MarkPool(2 * game.wakes.count, textures, z: 15)
        worldPools = [backLights, rockLights, frontLights, threads, darts]
        rings = RingPool(CyclerSparks.ringCapacity, textures, z: 16)
        rocks = CyclerRocks(textures, z: 8)
        slingers = CyclerSlingers(system, z: 10, zoneZ: 5.6)
        tide = CyclerTide(system.home, textures, z: 11)
        buildView = CyclerBuildView(system, textures, z: 5.7)
        stations = CyclerStations(textures, z: 5.8)
        probes = CyclerProbes(textures, wakes: game.wakes.count, z: 12)
        // (on the tracks, under everything that moves; each hub's plate just behind its planet)
        panels = CyclerRingsView(textures, z: 4.6, plateZ: 9.9)
        // (over the rings, under the star's core, the stations, the roads and all that flies)
        blaze = CyclerFrenzyView(textures, z: 4.7)
        builder = CyclerBuilder(textures, z: 11.8)
        look = CyclerRoadView(textures, tide: tide.ballTexture, balls: slingers.balls, z: 6)
        ahead = CyclerRoadView(textures, tide: tide.ballTexture, balls: slingers.balls, z: 7)
        aimView = CyclerAimView(textures, z: 17)
        reticle = CyclerReticle(textures, z: 15.4)
        pillView = CyclerPillView(textures, z: 20)
        hole = CyclerHole(textures, z: 19.5)
        // (over everything on the table, under the pill)
        builderBloom = CyclerBuilderBloom(textures, z: 16.5)
        super.init(size: size)
        scaleMode = .resizeFill
        anchorPoint = CGPoint(x: 0.5, y: 0.5)
        backgroundColor = .rgb(5, 7, 18)
        for node in [backdrop.node, backLights.node, rockLights.node, frontLights.node, sparkLights.node, threads.node, darts.node, rings.node,
                     rocks.node, panels.node, blaze.node, slingers.node, builder.node, buildView.node, stations.node, tide.node, probes.node, look.node, ahead.node, aimView.node, reticle.node, builderBloom.node, pillView.node, veil, hole.node] { addChild(node) }
        fading = [rocks.node, slingers.node, builder.node, buildView.node, stations.node, tide.node, probes.node, look.node, ahead.node,
                  rockLights.node, frontLights.node, threads.node, darts.node, sparkLights.node, rings.node, builderBloom.node]
        // (the pill is in front of it: the ring closes in full light)
        veil.zPosition = 19
        drawCurtain()
        fingers.hands = self
        game.onEvent = { [weak self] in self?.happened($0) }
        layout()
        #if DEBUG
        statsLabel.fontSize = 10
        statsLabel.fontColor = SKColor(white: 1, alpha: 0.55)
        statsLabel.horizontalAlignmentMode = .left
        statsLabel.verticalAlignmentMode = .bottom
        statsLabel.zPosition = 100
        statsLabel.isHidden = UserDefaults.standard.bool(forKey: "SBHideStats")
        addChild(statsLabel)
        demo.begin(self, isNext: isNext)
        #endif
    }

    required init?(coder aDecoder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Goes on with a saved game: the view is home, nothing is in hand, and what happened before is over.
    convenience init(_ save: CyclerSave, size: CGSize = CGSize(width: 390, height: 844), isNext: Bool = false) {
        self.init(game: CyclerGame(save), size: size, isNext: isNext)
        // (Tide shines as it did: it hasn't just begun to take in ore)
        flow = CyclerFlowLight(rate: game.state.flow.rate)
        func home(_ view: CyclerSave.View?) -> CyclerFraming.Home? {
            guard let view, game.place(view.frame) != nil else { return nil }
            return .init(frame: view.frame, view: Camera(center: view.center, scale: min(max(view.scale, Self.zoom.lowerBound), Self.zoom.upperBound)))
        }
        let star = home(save.table.home), followed = home(save.table.followed)
        framing.restore(home: star?.frame == Cycler.star ? star : nil, followed: followed)
        frameCamera.set(framing.home.frame, camera: framing.home.view)
        project()
    }

    /// The game as it is, to be written down: the view that is home, and not what is in hand.
    var save: CyclerSave {
        func view(_ home: CyclerFraming.Home?) -> CyclerSave.View? {
            home.map { .init(frame: $0.frame, center: $0.view.center, scale: $0.view.scale) }
        }
        // (the builder isn't kept: the format has only a seed, and another tap chooses it again)
        let kept = framing.kept, chosenSeed: SeedKind? = if case let .seed(kind) = game.chosen { kind } else { nil }
        return CyclerSave(session: game.session, table: .init(home: view(kept.home), followed: view(kept.followed),
                                                              chosen: chosenSeed, prefersLight: game.prefersLight))
    }

    // MARK: Camera

    /// The whole of the system above and below, on a phone held upright, and most
    /// of it across: how much is the system's to say.
    private var openingCamera: Camera {
        Camera(scale: max(Self.zoom.lowerBound, min(size.width / 2 / game.system.across, size.height / 2 / (game.system.extent + 10))))
    }

    private func layout() {
        guard size.width > 0, size.height > 0 else { return }
        backdrop.layout(size)
        veil.size = size
        let isAtHome = !framing.isActive && frameCamera == FrameCamera(frame: framing.home.frame, camera: framing.home.view)
        framing.open(at: openingCamera)
        if isAtHome, !isEnding { frameCamera.set(framing.home.frame, camera: framing.home.view) }
        if isEnding { frameCamera.set(Cycler.star, camera: wholeCamera) }
        project()
        #if DEBUG
        statsLabel.position = CGPoint(x: -size.width / 2 + 12, y: -size.height / 2 + 10)
        #endif
    }

    override func didChangeSize(_ oldSize: CGSize) {
        super.didChangeSize(oldSize)
        // (SpriteKit also calls this from `init`, before there is anything to lay out)
        guard size != oldSize, fingers.hands != nil else { return }
        // Where a finger came down is a place on the old screen: it does nothing on this one.
        interrupt()
        layout()
    }

    private func project() {
        projection.update(frameCamera, in: game.system) { game.place($0) }
    }

    /// Where a body is on screen, scene points. Nil once it is gone.
    func screenPoint(of id: BodyID) -> Vec2? { game.place(id).map(projection.screen) }

    /// Follows `id`: it eases to the middle and stays there. The zoom is left alone.
    func follow(_ id: BodyID) {
        guard !isEnding, game.place(id) != nil else { return }
        frameCamera.switchTo(id, camera: Camera(scale: frameCamera.camera.scale))
        keepView()
    }

    /// The player's hand has the camera: where it is, or is being sent, is home.
    private func keepView() {
        isSwitchingHome = false
        framing.letGo(pick: game.picked?.thing, at: .init(frame: frameCamera.frame, view: frameCamera.transition?.animation?.to ?? frameCamera.camera))
    }

    /// What was followed is gone: the camera goes on from where it is, in the star's frame, to the home it had there.
    private func letGo(of id: BodyID) {
        framing.lost(id)
        guard frameCamera.mix.contains(where: { $0.body == id }) || frameCamera.frame == id else { return }
        let next = frameCamera.frame
        stayPut()
        // (a camera on its way somewhere is on its way home)
        if next != id { frameCamera.switchTo(next, camera: framing.home.view) }
    }

    /// The same view, in the star's frame.
    private func stayPut() {
        frameCamera.set(Cycler.star, camera: Camera(center: projection.middle, scale: frameCamera.camera.scale))
        framing.stop()
        isSwitchingHome = false
    }

    /// Where things can be seen: inside the safe area, above the pill (whether or not it is up).
    private var room: CyclerFraming.Room {
        let safe = view?.window?.safeAreaInsets ?? .zero
        return .init(width: size.width, height: size.height, top: safe.top, left: safe.left, right: safe.right,
                     pillTop: pill.middle.y + CyclerPill.height / 2)
    }

    /// The active camera's part of a frame.
    private func frameSubject(_ seconds: Double) {
        let picked = game.picked?.thing, aim = game.aim, isPulling = (aim?.power ?? 0) > 0
        if fingers.hasCamera { keepView() }
        framing.attend(pick: picked, isPulling: isPulling, isTouching: aim != nil || fingers.areDown)
        if !framing.isLastLook { beheld = nil }
        if framing.isActive, frameCamera.frame != Cycler.star, game.system.planet(frameCamera.frame) == nil {
            stayPut()
            project()
        }
        // Any finger that isn't pulling, or a tap that may be half of a double one: nothing moves under it.
        // (Nor on the way home while the frame is changing.)
        let isStill = (!isPulling && (aim != nil || fingers.areDown)) || game.time < stillUntil || (!framing.isActive && frameCamera.isSwitching)
        let isHomeElsewhere = framing.home.frame != frameCamera.frame, isReduced = UIAccessibility.isReduceMotionEnabled
        let subject = framing.isActive && !isStill ? subject(aim, picked) : nil
        let camera = framing.frame(seconds, frameCamera.camera, subject: subject, in: room, isStill: isStill,
                                   isHomeElsewhere: isHomeElsewhere, reducesMotion: isReduced)
        if let camera {
            frameCamera.setCamera(camera)
            project()
        }
        if framing.isComingHome, isHomeElsewhere {
            // A probe that was followed: it is again.
            framing.stop()
            frameCamera.switchTo(framing.home.frame, camera: framing.home.view,
                                 duration: isReduced ? CyclerFraming.Tuning.reducedEase : CyclerFraming.Tuning.backEase)
            isSwitchingHome = true
        }
    }

    /// What the view should hold: what is pulled or in hand, and its road as it is drawn. Nil while that is being worked out.
    private func subject(_ aim: CyclerAim?, _ picked: CyclerThing?) -> CyclerFraming.Subject? {
        var out = CyclerFraming.Subject()
        if framing.isLastLook, aim == nil, let beheld, let planet = game.system.planet(beheld) {
            // Its first arc, for as long as it takes to fold open.
            for later in [0, CyclerFraming.Tuning.look / game.dt] {
                out.box.add(projection.inFrame(planet.position(atStep: game.now + later), atStep: game.now + later), radius: planet.drawnRadius + Cycler.firstArc)
            }
            return out
        }
        guard let thing = aim?.target ?? picked else {
            // A launch, with nothing in hand after it.
            guard let road = game.look?.road else { return nil }
            add(road, to: &out.box)
            return out
        }
        let config = game.state.config, place: Vec2, reach: Double
        var road = aim?.shown
        switch thing {
        case .tide:
            (place, reach) = (game.place(Cycler.tide) ?? .zero, game.state.aura)
            if aim == nil {
                out.isFromHome = true
                if framing.isLastLook {
                    // What it has just launched.
                    guard let look = game.look else { return nil }
                    road = look.road
                }
            }
        case let .probe(id):
            guard let at = game.place(id) else { return nil }
            (place, reach) = (at, game.state.probe(id)?.isBuilder == true ? Cycler.builderRadius : 0)
            if road == nil, let look = game.look, look.road.probe == id { road = look.road }
            if road == nil, aim == nil { return nil }
        case let .station(id):
            guard let station = game.state.station(id), let at = game.place(id) else { return nil }
            (place, reach) = (at, station.kind == .gate ? config.gateRadius * 1.5 : config.relayRadius)
            out.isFromHome = true
        }
        // Nothing past the edge of the system is followed (0031): what is out there is held at the edge,
        let isBeyond = place.length > edge
        let at = projection.inFrame(isBeyond ? place * (edge / place.length) : place, atStep: game.now)
        out.box.add(at, radius: isBeyond ? 0 : reach)
        // and what is leaving is held from home, or the view would close in on the edge as the road left to hold shortens.
        if isBeyond || road.map(leaves) == true { out.isFromHome = true }
        if aim != nil { out.pulled = at }
        if let road { add(road, to: &out.box) }
        return out
    }

    /// How far from the star the camera holds anything.
    private var edge: Double { game.system.extent * CyclerFraming.Tuning.edge }

    private func leaves(_ road: CyclerRoad) -> Bool {
        road.path.end?.reason == .escape || (road.path.positions.last?.length ?? 0) > edge
    }

    /// A road from now on, as `CyclerRoadView` draws it, with Tide and the
    /// stations where it meets them and the planets that bend it. Its places past
    /// the edge of the system are left out.
    private func add(_ road: CyclerRoad, to box: inout CyclerFraming.Box) {
        let steps = road.path.steps, places = road.path.positions, read = road.reading, now = game.now, edge = edge
        for j in road.joints where Double(steps[j]) >= now && places[j].length <= edge {
            let step = Double(steps[j])
            box.add(projection.inFrame(places[j], atStep: step))
            if let planet = read.sling[j], let body = game.system.planet(planet) {
                box.add(projection.inFrame(body.position(atStep: step), atStep: step), radius: body.drawnRadius)
            }
        }
        if let end = road.path.end {
            let step = Double(end.step)
            if end.position.length <= edge { box.add(projection.inFrame(end.position, atStep: step)) }
            if let planet = road.path.converts.flatMap(game.system.planet) {
                box.add(projection.inFrame(planet.position(atStep: step), atStep: step), radius: planet.drawnRadius + Cycler.builderRadius)
            }
        }
        for pass in read.returns where Double(steps[pass.sample]) >= now {
            let step = Double(steps[pass.sample])
            switch pass.place {
            case .tide: box.add(projection.inFrame(game.system.home.position(atStep: step), atStep: step), radius: game.system.home.drawnRadius)
            case let .relay(id): add(id, atStep: step, to: &box)
            // (the pass is on the road, and in the box with it)
            case .panel: break
            }
        }
        for pass in read.gates where Double(steps[pass.sample]) >= now { add(pass.place, atStep: Double(steps[pass.sample]), to: &box) }
    }

    private func add(_ id: StationID, atStep step: Double, to box: inout CyclerFraming.Box) {
        guard let station = game.state.station(id) else { return }
        let place = station.orbit.position(atStep: step, dt: game.dt)
        guard place.length <= edge else { return }
        box.add(projection.inFrame(place, atStep: step),
                radius: station.kind == .gate ? game.state.config.gateRadius : 0)
    }

    // MARK: Hands

    /// How far a finger is from a probe, or from where it was a moment ago: a thumb is always a little late.
    private func miss(_ probe: BodyID, _ point: Vec2) -> Double {
        guard let at = screenPoint(of: probe), let body = game.session.world.body(probe) else { return .infinity }
        let frame = game.session.world.body(frameCamera.frame)?.velocity ?? .zero
        let back = (frame - body.velocity) * (projection.scale * CyclerTouch.late * game.clock.rate), long = back.lengthSquared
        let t = long > 0 ? max(0, min(1, (point - at).dot(back) / long)) : 0
        return (at + back * t - point).length
    }

    /// Where a station is on screen, scene points. Nil once it is gone.
    func screenPoint(of id: StationID) -> Vec2? { game.place(id).map(projection.screen) }

    /// The probe or station nearest a finger at `point`, if any is within `reach`.
    private func under(_ point: Vec2, within reach: Double) -> (thing: CyclerThing, away: Double)? {
        var best: (thing: CyclerThing, away: Double)?
        for probe in game.state.probes {
            let d = miss(probe.id, point)
            if d < best?.away ?? reach { best = (.probe(probe.id), d) }
        }
        for station in game.state.stations {
            guard let at = screenPoint(of: station.id) else { continue }
            let d = (at - point).length
            if d < best?.away ?? reach { best = (.station(station.id), d) }
        }
        return best
    }

    func grab(at point: Vec2) -> Bool {
        // (this game is over)
        guard curtain.act != .leaving, !isEnding else { return false }
        let picked = game.picked?.thing
        touch = (onPill: false, hasPicked: false, before: picked, near: nil)
        // The pill is on top of everything.
        if pill.touch(point, picked: picked, time: game.time) {
            touch.onPill = true
            return true
        }
        let home = screenPoint(of: Cycler.tide).map { (point - $0).length } ?? .infinity
        let near = under(point, within: CyclerTouch.far)
        // (Tide too, whether or not it has anything to fling: its pill is where to see and choose)
        touch.near = home < CyclerTouch.home && home < near?.away ?? .infinity ? .tide : near?.thing

        // (nearest wins, whether or not Tide has a probe: a pull on it never bends one that is just leaving)
        let other = under(point, within: CyclerTouch.on), isHome = home < CyclerTouch.on && home < other?.away ?? .infinity
        let isReady = game.canLaunch, hit = isHome ? (isReady ? .tide : nil) : other?.thing
        // Picked as the finger lands, not as it lifts: however long or shaky the tap, it has worked.
        // (Not Tide: a hand on it is for a launch, and only a tap picks it.)
        if let hit, hit != .tide, hit != picked {
            game.pick(hit)
            touch.hasPicked = true
        }
        switch hit ?? picked {
        case .tide where isReady:
            game.beginPull(at: point, onIt: hit != nil)
            // Whatever else was picked is let go of.
            if picked != .tide { game.unpick() }
            return true
        case let .probe(id):
            game.beginNudge(of: id, at: point, onIt: hit != nil)
            return true
        case let .station(id) where game.state.station(id)?.kind == .gate:
            game.beginTurn(of: id, at: point, onIt: hit != nil)
            return true
        default:
            // Nothing a pull could act on (a relay is only tapped): the finger
            // is the camera's. If it is for a probe Tide hasn't got, Tide's pips shake.
            if isHome, !isReady { flashes.empty = 1 }
            return touch.hasPicked
        }
    }

    /// A builder is ready at Tide: the bloom, the chip's call, and light going out
    /// across the system, further and brighter for the last there will be.
    private func announceBuilder() {
        let state = game.state, isLast = CyclerBuilderCall.isLast(state)
        builderCall.ready(isLast: isLast)
        guard !reducesMotion(), let tide = game.place(Cycler.tide) else { return }
        let home = SparkTarget.body(Cycler.tide)
        sparks.ring(tide, from: 44, to: 10, life: 1.1, .gold, on: home)
        sparks.ring(tide, from: 30, to: 8, life: 0.8, .white, on: home)
        for q in 0..<(isLast ? 7 : 4) {
            let n = Double(q), across = game.system.extent
            sparks.ring(tide, from: 20 + 8 * n, to: across * (isLast ? 0.55 + 0.14 * n : 0.45 + 0.17 * n), life: 1.3 + 0.28 * n,
                        isLast ? (q % 2 == 0 ? .sky : .white) : (q % 2 == 0 ? .gold : .white), on: home)
        }
    }

    /// What a button of the pill does, tapped, held for long enough, or through VoiceOver.
    func act(_ button: CyclerPill.Button) {
        // (this game is over, and saved as it is: VoiceOver could still ask)
        guard curtain.act != .leaving, !isEnding else { return }
        let thing = game.picked?.thing
        switch button {
        case .letGo: game.unpick()
        case .retire: if let id = thing?.probe { game.retire(id) }
        case .unfold: if let id = thing?.probe, !game.unfold(id) { refuse(button) }
        case .foldUp: if let id = thing?.station { game.foldUp(id) }
        case .dart: choose(nil, button)
        case let .seed(kind): choose(.seed(kind), button)
        case .builder:
            // (VoiceOver comes this way with no finger on the chip)
            builderCall.answered()
            choose(.builder, button)
        case .startOver: startOver()
        }
    }

    private func startOver() {
        guard let onStartOver, curtain.act != .leaving else { return refuse(.startOver) }
        curtain.leave()
        // (at once: what is saved now is the end of it, and VoiceOver comes between two frames)
        game.slowing = 1
        interrupt()
        game.unpick()
        onHand?(.dissolve)
        onStartOver()
    }

    /// The game that was to end doesn't: there was no saving the next one.
    func goOn() {
        // (a finished game has nothing to go on with: it stays dark, and tries again)
        guard !isEnding else { return retryAfter = Self.retrySeconds }
        curtain.comeBack()
        game.slowing = 0
        onHand?(.deny)
        UIAccessibility.post(notification: .announcement, argument: "Can't start over now. This game goes on")
    }

    /// The light as the hold on that button goes, and the game's clock with it.
    private func dim(_ seconds: Double) {
        let held = pill.held(.startOver), before = holdTicks
        holdTicks = Int(held * 3)
        if held > 0, !isWindingDown { onWindDown?() }
        // (felt twice on the way: it is a long one)
        if holdTicks > before, holdTicks < 3 { onHand?(.detent) }
        isWindingDown = held > 0
        let isDark = curtain.frame(seconds, held: held)
        game.slowing = isEnding || curtain.act == .leaving ? 1 : held
        if curtain.act == .leaving { game.unpick() }
        drawCurtain()
        if isDark { onDark?() }
    }

    private func drawCurtain() {
        let isLit = curtain.dark <= 0
        if veil.isHidden != isLit { veil.isHidden = isLit }
        if !isLit { veil.alpha = curtain.dark }
    }

    private func choose(_ load: Load?, _ button: CyclerPill.Button) {
        guard game.choose(load) else { return refuse(button) }
        // (higher for a seed or the builder than for a probe after all)
        onHand?(.chip(on: game.chosen != nil))
    }

    private func refuse(_ button: CyclerPill.Button) {
        pill.refuse(button)
        onHand?(.deny)
    }

    func drag(to point: Vec2) { if touch.onPill { pill.slide(to: point) } else { game.movePull(to: point) } }

    func lift() {
        if touch.onPill {
            if let button = pill.lift() { act(button) }
            return
        }
        let done = game.endPull()
        if case .launch = done {
            beheld = nil
            framing.launched()
        } else if done != nil { framing.acted() }
        if case .aimGate = done { onHand?(.turn) }
        guard case let .nudge(nudge) = done, let body = game.session.world.body(nudge.probe) else { return }
        // Its engine's flame, the other way. The builder's is wide, slow and long.
        let isBuilder = game.state.probe(nudge.probe)?.isBuilder == true, back = nudge.deltaV * (-1 / max(1e-9, nudge.deltaV.length))
        sparks.jet(isBuilder ? 60 : 26, body.position + back * (isBuilder ? Cycler.builderRadius : 0), body.velocity, along: back,
                   speed: (34 + 5 * nudge.deltaV.length) * (isBuilder ? 0.6 : 1), spread: isBuilder ? 0.7 : 0.42, life: isBuilder ? 1.5 : 0.75, size: isBuilder ? 11 : 7, .amber)
    }

    func callOff() {
        pill.cancel()
        game.cancelPull()
        // (a finger on the pill picked nothing by landing; a seed it unfolded is gone, and its station is in hand)
        if !touch.onPill { game.restorePick(touch.before) }
    }

    func tap(at point: Vec2) -> Bool {
        guard !touch.onPill, !isEnding else { return false }
        stillUntil = game.time + CyclerTouch.doubleTapSeconds
        if !touch.hasPicked {
            if let near = touch.near { if near != game.picked?.thing { game.pick(near) } } else { game.unpick() }
        }
        return true
    }

    func pan(by delta: Vec2) {
        guard !isEnding else { return }
        frameCamera.pan(byScreen: delta)
        keepView()
    }

    func zoom(by factor: Double, about point: Vec2) {
        guard !isEnding else { return }
        let scale = frameCamera.camera.scale, to = max(Self.zoom.lowerBound, min(Self.zoom.upperBound, scale * factor))
        frameCamera.zoom(by: to / scale, about: point)
        keepView()
    }

    func doubleTap(at point: Vec2) {
        guard !touch.onPill, !isEnding else { return }
        let thing = under(point, within: CyclerTouch.on)?.thing
        // (a station isn't followed; nor is a double tap on one for the star)
        guard thing?.station == nil else { return }
        var hit = thing?.probe
        if hit == nil {
            var reach = CyclerTouch.planet
            for planet in game.system.planets {
                let d = ((screenPoint(of: planet.id) ?? .zero) - point).length
                if d < reach { (hit, reach) = (planet.id, d) }
            }
        }
        follow(hit == frameCamera.frame ? Cycler.star : hit ?? Cycler.star)
    }

    private func each(_ touches: Set<UITouch>, _ body: (ObjectIdentifier, Vec2, Double) -> Void) {
        for touch in touches {
            let p = touch.location(in: self)
            body(ObjectIdentifier(touch), Vec2(p.x, p.y), touch.timestamp)
        }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        onTouch?()
        guard !isEnding else { return }
        each(touches) { fingers.down($0, at: $1, time: $2) }
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) { each(touches) { id, at, _ in fingers.move(id, to: at) } }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { each(touches) { fingers.up($0, at: $1, time: $2) } }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { each(touches) { fingers.up($0, at: $1, time: $2, cancelled: true) } }

    override func didMove(to view: SKView) {
        super.didMove(to: view)
        view.isMultipleTouchEnabled = true
        isAccessibilityElement = false
        view.isAccessibilityElement = false
        voice = CyclerVoice(self, in: view)
        voice?.update()
        if curtain.act == .arriving { UIAccessibility.post(notification: .announcement, argument: "A new system") }
    }

    /// The app is leaving the screen (background, a call, a locked phone), perhaps for good.
    func leave() {
        interrupt()
        keeper?.keepBeforeLeaving(save)
    }

    /// Whatever a finger was doing is off.
    func interrupt() {
        fingers.drop()
        game.interrupt()
        voice?.interrupt()
    }

    // MARK: Events

    private func locate(_ target: SparkTarget) -> Vec2? {
        switch target {
        case .none: nil
        case let .body(id): game.place(id)
        case let .rock(k): game.state.rocks[k].track.position(atStep: game.now, dt: game.dt)
        case let .mote(j): Comet.present(at: game.now * game.dt, config: game.state.config, system: game.system)?
                .position(at: game.now * game.dt - Double(j) * Cycler.cometLag)
        case let .station(id): game.place(id)
        case let .panel(planet, along): place(onPanel: planet, along)
        }
    }

    /// Where a place on a ring is now: it turns with its hub.
    private func place(onPanel planet: BodyID, _ along: Double) -> Vec2? {
        guard let ring = game.state.rings[planet] else { return nil }
        let a = ring.hubAngle(atStep: game.now, dt: game.dt) + along
        return Vec2(ring.track.radius * cos(a), ring.track.radius * sin(a))
    }

    private static func hue(_ seed: SeedKind) -> Glow { seed == .gate ? .cyan : .gold }

    private static func scatter(_ size: Double) -> Vec2 { Vec2(.random(in: -size...size), .random(in: -size...size)) }

    /// Lights what happened, as the web's `happened` does.
    private func happened(_ event: CyclerEvent) {
        defer { onEvent?(event) }
        let world = game.session.world, state = game.state, home = SparkTarget.body(Cycler.tide)
        let tide = game.place(Cycler.tide) ?? .zero
        switch event {
        case let .skim(id, source, amount, grade):
            let n = 1 + Int(showing: amount * 2.2, in: 0...3)
            switch source {
            case let .rock(k):
                guard let at = locate(.rock(k)) else { return }
                let w = state.rocks[k].track.angularSpeed
                for i in 0..<n {
                    sparks.draw(at + Self.scatter(2), Vec2(-w * at.y, w * at.x), into: .body(id), life: .random(in: 0.3...0.46),
                                size: .random(in: 4.5...7), i == 0 ? .gold : .grade(min(5, grade)), bow: .random(in: -0.35...0.35))
                }
            case let .mote(j):
                // A comet's dust: brighter.
                guard let at = locate(.mote(j)) else { return }
                for i in 0..<min(2, n) {
                    sparks.draw(at + Self.scatter(3), .zero, into: .body(id), life: .random(in: 0.3...0.5),
                                size: .random(in: 4.5...7), i == 0 ? .white : .violet, bow: .random(in: -0.45...0.45))
                }
            }

        case let .deliver(id, _, _, haven):
            guard let body = world.body(id) else { return }
            let to: SparkTarget, place: Vec2, reach: Double
            switch haven {
            case .tide:
                (to, place, reach) = (home, tide, state.config.deliveryRadius)
                flashes.home = 1
            case let .relay(relay):
                (to, place, reach) = (.station(relay), game.place(relay) ?? body.position, state.config.relayRadius)
                flashes.beam[relay.slot] = max(1, flashes.beam[relay.slot])
            case let .panel(planet):
                // Straight across to where it is passing.
                guard let ring = state.rings[planet] else { return }
                let along = atan2(body.position.y, body.position.x) - ring.hubAngle(atStep: Double(world.step), dt: game.dt)
                (to, reach) = (.panel(planet, along: along), 1.5 * Cycler.panelReach)
                place = locate(to) ?? body.position
            }
            for _ in 0..<5 {
                sparks.draw(body.position, body.velocity, into: to, life: .random(in: 0.45...0.7), size: .random(in: 6...9), .gold, bow: .random(in: 0.25...0.6))
            }
            if (lastDelivery[id] ?? .min / 2) < world.step - 360 {
                sparks.ring(place, from: min(10, reach / 3), to: reach * 1.15, life: 1.1, .gold, on: to)
            }
            lastDelivery[id] = world.step

        case let .slingshot(id, planet, closeness):
            if let body = world.body(id) {
                sparks.ring(body.position, from: 3, to: 30 + 34 * closeness, life: 0.9, .cyan, on: .body(id))
                sparks.ring(body.position, from: 2, to: 16 + 20 * closeness, life: 0.6, .white, on: .body(id))
                sparks.jet(14, body.position, body.velocity, along: body.velocity * -1, speed: 22, spread: 1.1, life: 0.7, size: 6, .cyan)
            }
            if let k = game.system.planets.firstIndex(where: { $0.id == planet }), k > 0 { flashes.lens[k - 1] = 1 }

        case let .launch(id, load):
            guard let body = world.body(id), let from = world.body(Cycler.tide) else { return }
            let push = body.velocity - from.velocity, speed = push.length, big = load != .light
            let hue = if case let .seed(kind) = load { Self.hue(kind) } else { big ? Glow.gold : .amber }
            sparks.jet(big ? 40 : 24, body.position, from.velocity, along: push * -1, speed: 30 + 2 * speed, spread: 0.5, life: 0.8,
                       size: big ? 9 : 7, hue)
            sparks.ring(body.position, from: 2, to: big ? 34 : 22, life: 0.6, big ? hue : .white, on: home)

        case let .stage(stage):
            flashes.stage = 1
            // (with Reduce Motion the builder's arrival has nothing travelling)
            if stage != Cycler.builderStage || !reducesMotion() {
                for i in 0..<4 {
                    let n = Double(i)
                    sparks.ring(tide, from: 10 + 10 * n, to: 120 + 60 * n, life: 1.6 + 0.4 * n, i % 2 == 0 ? .white : .gold, on: home)
                }
            }
            // The first builder there is arrives with its stage, not as `.builderReady`.
            if stage == Cycler.builderStage { announceBuilder() }
            // A seed, heavy probes or the builder: Tide comes to hand with its pill up, the
            // new thing on it pulsing. Nothing is chosen for the player.
            if stage == Cycler.heavyStage || stage == Cycler.builderStage || SeedKind.allCases.contains(where: { Cycler.seedStages($0).contains(stage) }) {
                flashes.chip = 1
                if game.aim == nil, pill.press == nil, !game.isKeptInHand { game.pick(.tide, for: CyclerTouch.newSeedSeconds) }
            }

        case .slot:
            flashes.slot = 1
            for i in 0..<3 {
                let n = Double(i)
                sparks.ring(tide, from: 8 + 8 * n, to: 90 + 40 * n, life: 1.3 + 0.35 * n, .gold, on: home)
            }

        case let .lost(id, reason, position, velocity):
            lastDelivery[id] = nil
            letGo(of: id)
            if reason == .crash {
                sparks.jet(36, position, velocity * 0.2, along: Vec2(1, 0), speed: 34, spread: .pi, life: 0.8, size: 8, .amber)
                sparks.ring(position, from: 2, to: 26, life: 0.7, .crimson)
            } else {
                sparks.jet(16, position, velocity * 0.5, along: Vec2(1, 0), speed: 12, spread: .pi, life: 1.1, size: 5, .cyan)
            }

        case let .attune(id):
            guard let body = world.body(id) else { return }
            for i in 0..<3 {
                let n = Double(i)
                sparks.ring(body.position, from: 4 + 4 * n, to: 30 + 22 * n, life: 1.1 + 0.3 * n, i % 2 == 0 ? .gold : .white, on: .body(id))
            }
            sparks.jet(30, body.position, body.velocity, along: Vec2(1, 0), speed: 26, spread: .pi, life: 1.2, size: 6, .gold)

        case let .detune(id):
            guard let body = world.body(id) else { return }
            sparks.ring(body.position, from: 26, to: 6, life: 0.5, .white, on: .body(id))

        case .comet: break

        // MARK: Building
        case let .deploy(id, station, seed, _, position):
            lastDelivery[id] = nil
            letGo(of: id)
            guard let at = game.place(station) else { return }
            // It blooms where it settles (a step from the seed, or the L-point it was drawn onto), and what is left of the seed runs to it.
            let hue = Self.hue(seed), reach = seed == .gate ? state.config.gateRadius : state.config.relayRadius, on = SparkTarget.station(station)
            for i in 0..<4 {
                let n = Double(i)
                sparks.ring(at, from: 3 + 5 * n, to: reach * (0.9 + 0.55 * n), life: 1.1 + 0.35 * n, i % 2 == 0 ? hue : .white, on: on)
            }
            sparks.jet(46, at, .zero, along: Vec2(1, 0), speed: 34, spread: .pi, life: 1.4, size: 7, hue)
            for i in 0..<14 {
                sparks.draw(position + Self.scatter(5), .zero, into: on, life: .random(in: 0.5...0.9), size: 6, i % 2 == 0 ? hue : .white, bow: .random(in: -0.45...0.45))
            }
            flashes.born[station.slot] = 1
            flashes.beam[station.slot] = seed == .relay ? 1.4 : 0
            flashes.gate[station.slot] = seed == .gate ? 1 : 0

        case let .reclaim(_, seed, position):
            let hue = Self.hue(seed)
            sparks.ring(position, from: (seed == .gate ? state.config.gateRadius : state.config.relayRadius) * 1.1, to: 4, life: 0.7, hue)
            for i in 0..<16 {
                sparks.draw(position + Self.scatter(8), .zero, into: home, life: .random(in: 0.9...1.7), size: 6, i % 2 == 0 ? hue : .white, bow: .random(in: -0.4...0.4))
            }

        case let .gate(id, station):
            guard let body = world.body(id), let gate = state.station(station), let at = game.place(station) else { return }
            let axis = gateAxis(gate, atStep: world.step, dt: game.dt), way = Vec2(cos(axis), sin(axis)), reach = state.config.gateRadius
            sparks.ring(at, from: reach, to: reach * 2.4, life: 0.55, .cyan, on: .station(station))
            sparks.ring(at, from: 3, to: reach * 1.3, life: 0.4, .white, on: .station(station))
            sparks.jet(26, body.position, body.velocity, along: way * -1, speed: 46, spread: 0.35, life: 0.7, size: 7, .cyan)
            sparks.jet(10, body.position, body.velocity, along: way, speed: 60, spread: 0.12, life: 0.5, size: 5, .white)
            flashes.gate[station.slot] = 1

        case let .seedReady(seed):
            // Back at Tide: a small arrival.
            sparks.ring(tide, from: 30, to: 8, life: 0.7, Self.hue(seed), on: home)

        // MARK: The endgame
        case .builderReady:
            announceBuilder()

        case let .convert(id, planet, position):
            lastDelivery[id] = nil
            letGo(of: id)
            guard let at = world.body(planet)?.position, let velocity = world.body(planet)?.velocity else { return }
            ringLight.touch(planet, at: position - at)
            if game.picked == nil, game.aim == nil, !fingers.areDown, framing.behold(after: .probe(id)) { beheld = planet }
            // Light goes out from it, and both ways along its track as the panel does.
            let on = SparkTarget.body(planet)
            for i in 0..<4 {
                let n = Double(i)
                sparks.ring(at, from: 6 + 6 * n, to: 46 + 34 * n, life: 1.1 + 0.3 * n, i % 2 == 0 ? .gold : .white, on: on)
            }
            for way in [-1.0, 1.0] {
                sparks.jet(26, at, velocity, along: velocity * way, speed: 40, spread: 0.12, life: 1.4, size: 8, .gold)
                sparks.jet(10, at, velocity, along: velocity * way, speed: 55, spread: 0.06, life: 1.1, size: 6, .white)
            }

        case let .ringClosed(planet):
            // (the flare is `frenzy`'s) From the seam, which is across from the hub.
            let isHome = planet == Cycler.tide
            guard !reducesMotion(), let seam = place(onPanel: planet, .pi) else { return }
            for i in 0..<3 {
                let n = Double(i)
                sparks.ring(seam, from: 4 + 4 * n, to: 40 + 26 * n, life: 0.9 + 0.3 * n, i % 2 == 0 ? .white : isHome ? .sky : .gold, on: .panel(planet, along: .pi))
            }

        case .homeRing:
            for i in 0..<4 {
                let n = Double(i)
                sparks.ring(tide, from: 8 + 8 * n, to: 70 + 45 * n, life: 1.3 + 0.35 * n, i % 2 == 0 ? .sky : .white, on: home)
            }

        // (the ending begins on the next frame, from the state: an opened game has no event)
        case .finished: break
        }
    }

    /// Glitter falling off a comet's tail, about 26 a second.
    private func glitter(_ seconds: Double) {
        let t = game.now * game.dt
        guard .random(in: 0..<1) < seconds * 26, let comet = Comet.present(at: t, config: game.state.config, system: game.system) else { return }
        let back = Double.random(in: 0...Double(Cycler.cometMotes) * Cycler.cometLag * 1.6)
        let at = comet.position(at: t - back), before = comet.position(at: t - back - 0.05), far = max(1, at.length)
        // Left behind, drifting on at a part of the comet's speed, and a little outward.
        let drift = (at - before) * (0.55 / 0.05) + Vec2(at.x * .random(in: 0...9) / far, at.y * .random(in: 0...9) / far)
        sparks.spark(at + Self.scatter(4), drift, life: .random(in: 0.5...1.4), size: .random(in: 2.5...5.5), Bool.random() ? .violet : .white)
    }

    // MARK: Frame

    override func update(_ currentTime: TimeInterval) {
        let gap = lastUpdateTime.map { currentTime - $0 } ?? 0
        lastUpdateTime = currentTime
        let real = min(max(gap, 0), SimClock.maxFrameSeconds)
        // (every frame: the safe area can change after the size has)
        pill.layout(size, safeBottom: Double(view?.window?.safeAreaInsets.bottom ?? 0))
        // (A finger on the pill keeps the pick, as one aiming does.)
        if pill.press != nil || voice?.isOnPick == true { game.keepPick() }
        beginEndingIfFinished()
        let played = game.frame(seconds: gap)
        // (again: that frame may have finished it, and a hold on Start Over mustn't end it first)
        beginEndingIfFinished()
        let picked = game.picked?.thing, handle = game.aim == nil ? picked : nil
        // A button held long enough.
        if let button = pill.frame(real, time: game.time, picked: handle, buttons: handle.map { CyclerPill.buttons(for: $0, in: game.state) } ?? []) { act(button) }
        advanceEnding(real)
        dim(real)
        spot.frame(real, on: game.aim?.probe ?? picked?.probe)
        flow.frame(real, toward: game.state.flow.rate)
        ringLight.frame(real, game.state.rings)
        frenzy.frame(real, ringLight, in: game.state, isInHand: game.aim != nil || picked?.probe != nil, reducesMotion: reducesMotion())
        #if DEBUG
        if let flareHeldAt { frenzy.hold(at: flareHeldAt) }
        #endif
        voice?.update()
        flashes.fade(real)
        builderCall.frame(real, isChipUp: pill.shown > 0.5 && pill.thing == .tide, isTouched: pill.press?.button == .builder, isHome: game.has(.builder))
        glitter(played)
        // (the way back to a probe that is followed stops under a finger, too, before it moves again)
        if isSwitchingHome, fingers.areDown, frameCamera.isSwitching { stayPut() }
        frameCamera.advance(to: game.time)
        if !frameCamera.isSwitching { isSwitchingHome = false }
        projection.pull = ending?.pull ?? 1
        project()
        if !isEnding { frameSubject(real) }
        // (the sparks of the last ring closing play out, though the game stands still)
        draw(played: isEnding ? real : played)
        onFrame?(real)
        keeper?.frame(real, hasActed: game.takeActed()) { save }

        #if DEBUG
        demo.frame(self)
        let most = Double(view?.window?.windowScene?.screen.maximumFramesPerSecond ?? 60)
        let fps = min(most, Double(view?.preferredFramesPerSecond ?? 60))
        if let line = frameStats.record(delta: gap, now: currentTime, targetInterval: 1 / max(fps, 1)) { statsLabel.text = line }
        #endif
    }

    // MARK: The end

    /// Looked for each frame, so it is the same for a game finished just now and one opened finished.
    private func beginEndingIfFinished() {
        // (without somebody to bring the next game, there is nothing to end into)
        guard ending == nil, game.state.finished != nil, onStartOver != nil, curtain.act != .leaving, size.width > 0 else { return }
        interrupt()
        game.unpick()
        game.slowing = 1
        ending = CyclerEnding(reducesMotion: reducesMotion())
        // (the app may be killed at any moment from here: the game is on disk as finished)
        keeper?.keep(save)
        onWindDown?()
        stayPut()
        project()
        frameCamera.switchTo(Cycler.star, camera: wholeCamera, duration: ending?.reducesMotion == true ? CyclerFraming.Tuning.reducedEase : CyclerEnding.power * 0.8)
        onHand?(.endingRise)
        UIAccessibility.post(notification: .announcement, argument: "Game finished")
    }

    /// All of the system, either way up.
    private var wholeCamera: Camera {
        Camera(scale: max(Self.zoom.lowerBound, min(size.width, size.height) / 2 / (game.system.extent + 10)))
    }

    private func advanceEnding(_ seconds: Double) {
        guard var now = ending else { return }
        var seconds = seconds
        #if DEBUG
        if let endingHeldAt { seconds = max(0, min(seconds, endingHeldAt - now.time)) }
        #endif
        let changed = now.frame(seconds)
        ending = now
        if changed {
            switch now.phase {
            case .power: break
            case .fall: onHand?(.endingFall)
            case .wink: onHand?(.wink)
            case .grow: onHand?(.endingGrow)
            case .done:
                // (there was no wink to cut the sound at)
                if now.reducesMotion { onHand?(.endingQuiet) }
                nextGame()
            }
        }
        if let left = retryAfter {
            retryAfter = left - seconds
            if left <= seconds {
                retryAfter = nil
                onStartOver?()
            }
        }
    }

    /// The new game, by the way a start-over takes: the finished one is kept as the last game.
    private func nextGame() {
        curtain.leave()
        onStartOver?()
    }

    /// The star's black hole, and everything that fades as it is drawn in.
    private func drawEnding() {
        let dim = ending?.dim ?? 1, isOut = ending?.isStarOut ?? false
        for node in fading { node.alpha = dim }
        backLights.node.alpha = isOut ? 0 : 1
        let middle = projection.screen(.zero)
        let far = Vec2(abs(middle.x) + size.width / 2, abs(middle.y) + size.height / 2).length
        hole.show(ending?.hole(covering: far), at: CGPoint(middle), warm: isEnding)
    }

    private func draw(played: Double) {
        let f = CyclerFrame(game: game, view: projection, size: size, now: game.now, time: game.time, spot: spot, flashes: flashes, flow: flow,
                            rings: ringLight, frenzy: frenzy, build: CyclerBuild(game), pixels: Double(view?.contentScaleFactor ?? 3), ending: ending)
        for pool in worldPools { pool.begin() }
        backdrop.draw(f, glows: backLights)
        slingers.draw(f, glows: backLights)
        panels.draw(f, glows: frontLights)
        blaze.draw(f)
        builder.draw(f, glows: rockLights)
        buildView.draw(f)
        stations.draw(f)
        rocks.draw(f, glows: rockLights)
        tide.draw(f, under: rockLights, over: frontLights)
        CyclerCometLook.draw(f, glows: frontLights, lines: threads)
        probes.draw(f, rocks: rocks.places, glows: frontLights, lines: threads, marks: darts)
        for pool in worldPools { pool.end() }

        // The road under the thumb, and the last one thrown, fading (and faint while there is another to look at).
        // That of the probe in hand stays; the one under the thumb takes its place.
        let aiming = game.aim?.want != nil
        if let shown = game.look, !aiming || game.aim?.probe != shown.road.probe {
            let left = if let picked = game.picked, picked.probe == shown.road.probe { (picked.until - game.time) / 1.2 + 0.4 } else { (shown.until - game.time) / 1.5 }
            look.draw(shown.road, alpha: min(1, max(0, left)) * (aiming ? 0.35 : 0.85), aiming: false, f)
        } else { look.hide() }
        if let road = game.aim?.shown { ahead.draw(road, alpha: 1, aiming: true, f) } else { ahead.hide() }
        reticle.draw(f)
        aimView.draw(f)
        let isReduced = reducesMotion()
        pillView.draw(pill, f, calling: builderCall.chip(time: game.time, reducesMotion: isReduced), isLast: builderCall.isLast, reducesMotion: isReduced)
        builderBloom.draw(builderCall, tide: projection.screen(game.place(Cycler.tide) ?? .zero), aura: game.state.aura * projection.scale,
                          size: size, reducesMotion: isReduced)
        drawEnding()

        sparkLights.begin()
        rings.begin()
        let game = game, now = f.now
        sparks.frame(seconds: played, scale: f.view.scale, glows: sparkLights, ringPool: rings, screen: f.view.screen) { [rocks] target in
            switch target {
            case .none: nil
            case let .body(id): game.place(id)
            case let .rock(k): rocks.places[k]
            case let .mote(j): Comet.present(at: now * game.dt, config: game.state.config, system: game.system)?.position(at: now * game.dt - Double(j) * Cycler.cometLag)
            case let .station(id): game.place(id)
            case .panel: self.locate(target)
            }
        }
        rings.end()
        sparkLights.end()
    }

    #if DEBUG
    /// Tests: pieces of ribbon in the road under the thumb, and in the one last thrown.
    var roadPiecesForTesting: (ahead: Int, look: Int) { (ahead.pieces, look.pieces) }
    /// Tests: whether the L-points show, and in how many dashes the track a seed would settle on.
    var buildForTesting: (isShowing: Bool, dashes: Int) { (buildView.isShowing, buildView.dashCount) }
    /// Tests: bands of ring showing, and the nodes all of them and their hubs are.
    var panelsForTesting: (shown: Int, nodes: Int) { (panels.shown, panels.nodeCount) }
    var isBuilderShowingForTesting: Bool { builder.isShowing }
    func chipForTesting(_ button: CyclerPill.Button) -> CyclerChip? { pillView.chip(button) }
    var chevronsForTesting: (count: Int, newest: Double) { pillView.chevrons }
    var pillNumbersForTesting: (probe: Int, relay: Int, tide: Int) { pillView.numbers }
    var builderCallForTesting: CyclerBuilderCall { builderCall }
    var bloomForTesting: [(glow: Glow, at: Vec2, radius: Double, alpha: Double)] { builderBloom.shownForTesting }
    /// Tests: rings of light begun (round and round).
    var ringsLitForTesting: Int { sparks.ringsLitForTesting }
    var blazeForTesting: CyclerFrenzyView { blaze }
    /// Tests: what a hand needs to see: roads, the reticle, what is aimed, probes and the pill.
    var handForTesting: [SKNode] { [look.node, ahead.node, reticle.node, aimView.node, probes.node, darts.node, pillView.node] }
    var seedsForTesting: (marks: Int, rings: Int) { tide.seedsShown }
    var beheldForTesting: BodyID? { framing.isLastLook ? beheld : nil }
    var isReticleShowingForTesting: Bool { reticle.isShowing }
    var framingForTesting: CyclerFraming { framing }
    var roomForTesting: CyclerFraming.Room { room }
    /// Tests: the box the active camera would hold now.
    var subjectForTesting: CyclerFraming.Box? { subject(game.aim, game.picked?.thing)?.box }
    var fingersForTesting: CyclerFingers { fingers }
    var voiceForTesting: CyclerVoice? { voice }
    var holeForTesting: (radius: Double, middle: Vec2)? { hole.radiusForTesting.map { ($0, projection.screen(.zero)) } }
    var projectionStorageForTesting: UnsafeRawPointer? { projection.storageForTesting }
    #endif
}
