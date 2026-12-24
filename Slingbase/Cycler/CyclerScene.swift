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
/// With nothing picked one finger pans; two always zoom. A double tap follows a
/// planet or a probe, and on empty space goes back to the star.
@MainActor
final class CyclerScene: SKScene, CyclerHands {
    let game: CyclerGame
    /// Every event of the game, once, as it is lit. For sound and touch.
    var onEvent: ((CyclerEvent) -> Void)?
    /// Once a frame, with its real seconds (clamped), after it is drawn; and
    /// as fingers land. For sound and touch.
    var onFrame: ((Double) -> Void)?
    var onTouch: (() -> Void)?
    /// A finger is on one of the pill's buttons.
    var isOnPillButton: Bool { pill.press?.button != nil }

    private(set) var frameCamera = FrameCamera(frame: Cycler.star, camera: Camera(scale: 1))
    /// Zoom limits, points per world unit.
    static let zoom = 0.2...5.0
    /// The opening view reaches this far across and up: the belt and Dune across
    /// a phone, the outer ring above and below.
    static let across = 285.0, up = 420.0

    private let fingers = CyclerFingers()
    private var voice: CyclerVoice?
    private var userMovedCamera = false
    private var lastUpdateTime: TimeInterval?
    private var projection = CyclerProjection()

    private(set) var pill = CyclerPill()
    private var spot = CyclerSpot()
    /// What the finger that is down began as: on the pill; having picked, so
    /// that its lift isn't a tap on something else; what was picked before it,
    /// for a pinch to give back; what a tap would pick, as things were when it landed.
    private var touch = (onPill: false, hasPicked: false, before: BodyID?.none, near: BodyID?.none)

    private(set) var flashes = CyclerFlashes()
    private(set) var sparks = CyclerSparks()
    /// The step each probe last handed ore over at: one ripple a pass, however long the stream.
    private var lastDelivery: [BodyID: Int] = [:]

    // Drawing, from the back. Lights are added to what is under them, so their
    // pools only need to be the right side of things that cover.
    private let backdrop = CyclerBackdrop()
    private let backLights: GlowPool, rockLights: GlowPool, frontLights: GlowPool, sparkLights: GlowPool
    private let threads: LinePool
    private let darts: MarkPool
    private let rings: RingPool
    /// The pools everything but roads, aim and sparks is drawn with.
    private let worldPools: [SpritePool]
    private let rocks: CyclerRocks
    private let slingers: CyclerSlingers
    private let tide: CyclerTide
    private let probes: CyclerProbes
    private let look: CyclerRoadView, ahead: CyclerRoadView
    private let aimView: CyclerAimView
    private let reticle: CyclerReticle
    private let pillView: CyclerPillView

    #if DEBUG
    private var frameStats = FrameStats()
    private let statsLabel = SKLabelNode(fontNamed: "Menlo")
    private var demo = CyclerDemo()
    #endif

    init(game: CyclerGame = CyclerGame(), size: CGSize = CGSize(width: 390, height: 844)) {
        self.game = game
        let textures = CyclerTextures()
        backLights = GlowPool(16, textures, z: 5.4)
        rockLights = GlowPool(300, textures, z: 9)
        frontLights = GlowPool(460, textures, z: 14)
        sparkLights = GlowPool(CyclerSparks.capacity, textures, z: 16)
        threads = LinePool(420, textures, z: 13)
        darts = MarkPool(game.wakes.count, textures, z: 15)
        worldPools = [backLights, rockLights, frontLights, threads, darts]
        rings = RingPool(CyclerSparks.ringCapacity, textures, z: 16)
        rocks = CyclerRocks(textures, z: 8)
        slingers = CyclerSlingers(z: 10, zoneZ: 5.6)
        tide = CyclerTide(z: 11)
        probes = CyclerProbes(textures, wakes: game.wakes.count, z: 12)
        look = CyclerRoadView(textures, tide: tide.ballTexture, z: 6)
        ahead = CyclerRoadView(textures, tide: tide.ballTexture, z: 7)
        aimView = CyclerAimView(textures, z: 17)
        reticle = CyclerReticle(textures, z: 15.4)
        pillView = CyclerPillView(textures, z: 20)
        super.init(size: size)
        scaleMode = .resizeFill
        anchorPoint = CGPoint(x: 0.5, y: 0.5)
        backgroundColor = .rgb(5, 7, 18)
        for node in [backdrop.node, backLights.node, rockLights.node, frontLights.node, sparkLights.node, threads.node, darts.node, rings.node,
                     rocks.node, slingers.node, tide.node, probes.node, look.node, ahead.node, aimView.node, reticle.node, pillView.node] { addChild(node) }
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
        demo.begin(self)
        #endif
    }

    required init?(coder aDecoder: NSCoder) { fatalError("init(coder:) is not used") }

    // MARK: Camera

    private var openingCamera: Camera {
        Camera(scale: max(Self.zoom.lowerBound, min(size.width / 2 / Self.across, size.height / 2 / Self.up)))
    }

    private func layout() {
        guard size.width > 0, size.height > 0 else { return }
        backdrop.layout(size)
        if !userMovedCamera { frameCamera.set(Cycler.star, camera: openingCamera) }
        project()
        #if DEBUG
        statsLabel.position = CGPoint(x: -size.width / 2 + 12, y: -size.height / 2 + 10)
        #endif
    }

    override func didChangeSize(_ oldSize: CGSize) {
        super.didChangeSize(oldSize)
        // (SpriteKit also calls this from `init`, before there is anything to lay out)
        if size != oldSize, fingers.hands != nil { layout() }
    }

    private func project() {
        projection.update(frameCamera) { game.place($0) }
    }

    /// Where a body is on screen, scene points. Nil once it is gone.
    func screenPoint(of id: BodyID) -> Vec2? { game.place(id).map(projection.screen) }

    /// Follows `id`: it eases to the middle and stays there. The zoom is left alone.
    func follow(_ id: BodyID) {
        guard game.place(id) != nil else { return }
        userMovedCamera = true
        frameCamera.switchTo(id, camera: Camera(scale: frameCamera.camera.scale))
    }

    /// What was followed is gone: the camera stays where it is, then eases back to the star.
    private func letGo(of id: BodyID) {
        guard frameCamera.mix.contains(where: { $0.body == id }) || frameCamera.frame == id else { return }
        let scale = frameCamera.camera.scale, next = frameCamera.frame == id ? Cycler.star : frameCamera.frame
        frameCamera.set(Cycler.star, camera: Camera(center: projection.middle, scale: scale))
        frameCamera.switchTo(next, camera: Camera(scale: scale))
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

    /// The probe nearest a finger at `point`, if any is within `reach`.
    private func under(_ point: Vec2, within reach: Double) -> (id: BodyID, away: Double)? {
        var best: (id: BodyID, away: Double)?
        for probe in game.state.probes {
            let d = miss(probe.id, point)
            if d < best?.away ?? reach { best = (probe.id, d) }
        }
        return best
    }

    func grab(at point: Vec2) -> Bool {
        let picked = game.picked?.id
        touch = (onPill: false, hasPicked: false, before: picked, near: nil)
        // The pill is on top of everything.
        if pill.touch(point, picked: picked, time: game.time) {
            touch.onPill = true
            return true
        }
        let home = screenPoint(of: Cycler.tide).map { (point - $0).length } ?? .infinity
        let near = under(point, within: CyclerTouch.far)
        if home >= CyclerTouch.home || home >= near?.away ?? .infinity { touch.near = near?.id }

        // (nearest wins, whether or not Tide has a probe: a pull on it never bends one that is just leaving)
        let probe = under(point, within: CyclerTouch.on), isHome = home < CyclerTouch.on && home < probe?.away ?? .infinity
        let hit = isHome ? nil : probe?.id
        if isHome, game.beginPull(at: point) {
            // A hand on Tide is for a new probe: whatever was picked is let go of.
            game.unpick()
            return true
        }
        guard let id = hit ?? picked else {
            // Nothing a pull could act on: the finger is the camera's. If it is
            // for a probe Tide hasn't got, Tide's pips shake.
            if isHome { flashes.empty = 1 }
            return false
        }
        // Picked as the finger lands, not as it lifts: however long or shaky the tap, it has worked.
        if id != picked {
            game.pick(id)
            touch.hasPicked = true
        }
        game.beginNudge(of: id, at: point, onIt: hit != nil)
        return true
    }

    func drag(to point: Vec2) { if touch.onPill { pill.slide(to: point) } else { game.movePull(to: point) } }

    func lift() {
        if touch.onPill {
            if pill.lift() == .letGo { game.unpick() }
            return
        }
        guard case let .nudge(nudge) = game.endPull(), let body = game.session.world.body(nudge.probe) else { return }
        // Its engine's flame, the other way.
        sparks.jet(26, body.position, body.velocity, along: nudge.deltaV * -1, speed: 34 + 5 * nudge.deltaV.length, spread: 0.42, life: 0.75, size: 7, .amber)
    }

    func callOff() {
        pill.cancel()
        game.cancelPull()
        game.restorePick(touch.before)
    }

    func tap(at point: Vec2) -> Bool {
        guard !touch.onPill else { return false }
        if !touch.hasPicked {
            if let near = touch.near { if near != game.picked?.id { game.pick(near) } } else { game.unpick() }
        }
        return true
    }

    func pan(by delta: Vec2) {
        userMovedCamera = true
        frameCamera.pan(byScreen: delta)
    }

    func zoom(by factor: Double, about point: Vec2) {
        userMovedCamera = true
        let scale = frameCamera.camera.scale, to = max(Self.zoom.lowerBound, min(Self.zoom.upperBound, scale * factor))
        frameCamera.zoom(by: to / scale, about: point)
    }

    func doubleTap(at point: Vec2) {
        guard !touch.onPill else { return }
        var hit = under(point, within: CyclerTouch.on)?.id
        if hit == nil {
            var reach = CyclerTouch.planet
            for planet in Cycler.planets {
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
    }

    /// The app is leaving the screen (background, a call, a locked phone).
    func interrupt() {
        fingers.drop()
        game.interrupt()
    }

    // MARK: Events

    private func locate(_ target: SparkTarget) -> Vec2? {
        switch target {
        case .none: nil
        case let .body(id): game.place(id)
        case let .rock(k): game.state.rocks[k].track.position(atStep: game.now, dt: game.dt)
        case let .mote(j): Comet.present(at: game.now * game.dt, config: game.state.config)?
                .position(at: game.now * game.dt - Double(j) * Cycler.cometLag)
        }
    }

    private static func scatter(_ size: Double) -> Vec2 { Vec2(.random(in: -size...size), .random(in: -size...size)) }

    /// Lights what happened, as the web's `happened` does.
    private func happened(_ event: CyclerEvent) {
        defer { onEvent?(event) }
        let world = game.session.world, state = game.state, home = SparkTarget.body(Cycler.tide)
        let tide = game.place(Cycler.tide) ?? .zero
        switch event {
        case let .skim(id, source, amount, grade):
            let n = 1 + Int(min(3, amount * 2.2).rounded())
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
            // (relay stations arrive with 0021)
            guard haven == .tide, let body = world.body(id) else { return }
            for _ in 0..<5 {
                sparks.draw(body.position, body.velocity, into: home, life: .random(in: 0.45...0.7), size: .random(in: 6...9), .gold, bow: .random(in: 0.25...0.6))
            }
            flashes.home = 1
            if (lastDelivery[id] ?? .min / 2) < world.step - 360 {
                sparks.ring(tide, from: 10, to: state.config.deliveryRadius * 1.15, life: 1.1, .gold, on: home)
            }
            lastDelivery[id] = world.step

        case let .slingshot(id, planet, closeness):
            if let body = world.body(id) {
                sparks.ring(body.position, from: 3, to: 30 + 34 * closeness, life: 0.9, .cyan, on: .body(id))
                sparks.ring(body.position, from: 2, to: 16 + 20 * closeness, life: 0.6, .white, on: .body(id))
                sparks.jet(14, body.position, body.velocity, along: body.velocity * -1, speed: 22, spread: 1.1, life: 0.7, size: 6, .cyan)
            }
            if let k = cyclerSlingers.firstIndex(where: { $0.id == planet }) { flashes.lens[k] = 1 }

        case let .launch(id, load):
            guard let body = world.body(id), let from = world.body(Cycler.tide) else { return }
            let push = body.velocity - from.velocity, speed = push.length, big = load != .light
            sparks.jet(big ? 40 : 24, body.position, from.velocity, along: push * -1, speed: 30 + 2 * speed, spread: 0.5, life: 0.8,
                       size: big ? 9 : 7, big ? .gold : .amber)
            sparks.ring(body.position, from: 2, to: big ? 34 : 22, life: 0.6, big ? .gold : .white, on: home)

        case .stage:
            flashes.stage = 1
            for i in 0..<4 {
                let n = Double(i)
                sparks.ring(tide, from: 10 + 10 * n, to: 120 + 60 * n, life: 1.6 + 0.4 * n, i % 2 == 0 ? .white : .gold, on: home)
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
        // Seeds and stations are 0021.
        case .deploy, .reclaim, .gate, .seedReady: break
        }
    }

    /// Glitter falling off a comet's tail, about 26 a second.
    private func glitter(_ seconds: Double) {
        let t = game.now * game.dt
        guard .random(in: 0..<1) < seconds * 26, let comet = Comet.present(at: t, config: game.state.config) else { return }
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
        // The retire button, held long enough. (A finger on the pill keeps the pick, as one aiming does.)
        if pill.press != nil || voice?.isOnPick == true { game.keepPick() }
        let played = game.frame(seconds: gap)
        let picked = game.picked?.id
        if pill.frame(real, time: game.time, picked: game.aim == nil ? picked : nil) == .retire, let picked { game.retire(picked) }
        spot.frame(real, on: game.aim?.probe ?? picked)
        voice?.update()
        flashes.fade(real)
        glitter(played)
        frameCamera.advance(to: game.time)
        project()
        draw(played: played)
        onFrame?(real)

        #if DEBUG
        demo.frame(self)
        let most = Double(view?.window?.windowScene?.screen.maximumFramesPerSecond ?? 60)
        let fps = min(most, Double(view?.preferredFramesPerSecond ?? 60))
        if let line = frameStats.record(delta: gap, now: currentTime, targetInterval: 1 / max(fps, 1)) { statsLabel.text = line }
        #endif
    }

    private func draw(played: Double) {
        let f = CyclerFrame(game: game, view: projection, size: size, now: game.now, time: game.time, spot: spot)
        for pool in worldPools { pool.begin() }
        backdrop.draw(f, glows: backLights)
        slingers.draw(f, flashes: flashes, glows: backLights)
        rocks.draw(f, glows: rockLights)
        tide.draw(f, flashes: flashes, under: rockLights, over: frontLights)
        CyclerCometLook.draw(f, glows: frontLights, lines: threads)
        probes.draw(f, rocks: rocks.places, glows: frontLights, lines: threads, marks: darts)
        for pool in worldPools { pool.end() }

        // The road under the thumb, and the last one thrown, fading (and faint while there is another to look at).
        // That of the probe in hand stays; the one under the thumb takes its place.
        let aiming = game.aim?.want != nil
        if let shown = game.look, !aiming || game.aim?.probe != shown.road.probe {
            let left = if let picked = game.picked, picked.id == shown.road.probe { (picked.until - game.time) / 1.2 + 0.4 } else { (shown.until - game.time) / 1.5 }
            look.draw(shown.road, alpha: min(1, max(0, left)) * (aiming ? 0.35 : 0.85), aiming: false, f)
        } else { look.hide() }
        if let road = game.aim?.shown { ahead.draw(road, alpha: 1, aiming: true, f) } else { ahead.hide() }
        reticle.draw(f)
        aimView.draw(f)
        pillView.draw(pill, f)

        sparkLights.begin()
        rings.begin()
        let game = game, now = f.now
        sparks.frame(seconds: played, scale: f.view.scale, glows: sparkLights, ringPool: rings, screen: f.view.screen) { [rocks] target in
            switch target {
            case .none: nil
            case let .body(id): game.place(id)
            case let .rock(k): rocks.places[k]
            case let .mote(j): Comet.present(at: now * game.dt, config: game.state.config)?.position(at: now * game.dt - Double(j) * Cycler.cometLag)
            }
        }
        rings.end()
        sparkLights.end()
    }

    #if DEBUG
    /// Tests: pieces of ribbon in the road under the thumb, and in the one last thrown.
    var roadPiecesForTesting: (ahead: Int, look: Int) { (ahead.pieces, look.pieces) }
    var isReticleShowingForTesting: Bool { reticle.isShowing }
    var fingersForTesting: CyclerFingers { fingers }
    var projectionStorageForTesting: UnsafeRawPointer? { projection.storageForTesting }
    #endif
}
