import SlingCore
import SpriteKit
import UIKit

/// The solar system, drawn from SlingCore state.
///
/// Each frame: hand the frame time to `TimeControlsModel` (its `SimClock` is
/// the single sim-time source: it steps the world by whole fixed steps and
/// owns pause, speed and rewind), then place every node from the positions
/// interpolated between the last two steps, through `Camera`. The scene never
/// mutates the world, and nothing here uses SpriteKit physics.
///
/// Gestures: one-finger drag pans (with a little inertia), pinch zooms around
/// the pinch centre (and pans with it), tap selects the nearest object or
/// clears the selection. A drag that starts on or near the selected ship
/// aims an impulse instead of panning (`ImpulseController`): the predicted
/// path follows the finger and lifting it commits.
///
/// Reference frames (0006, `FrameCamera`): double-tap an object to make it
/// the frame (it eases to the centre and stays fixed there; everything else,
/// trails and the predicted path included, is drawn relative to it);
/// double-tap empty space to return to the star. The first tap of a
/// double-tap selects as usual, so single taps keep no delay. A pan moves the
/// view within the frame (`FrameTuning.panLeavesBodyFrame`: owner-may-flip).
///
/// Paths in a frame: a sample taken at step `s` is drawn relative to where
/// the frame body was at `s` (trail samples carry every body's position;
/// predictions use `Ephemeris` for massive bodies). Two exceptions, where
/// that would collapse a path to a point or needs a future nobody computed:
/// the frame body's own trail and predicted path, and any predicted path in
/// a ship frame, are drawn relative to the body's current position (their
/// star-frame shape, carried along with it).
@MainActor
final class SystemScene: SKScene, UIGestureRecognizerDelegate {
    /// The time source. The scene drives its frame loop (so stepping and
    /// drawing happen in one place each frame) but only reads its state.
    let time: TimeControlsModel
    /// Past trails, built from the worlds the clock reports.
    private(set) var trailRecorder: TrailRecorder
    /// The impulse gesture: aim, live preview, commit.
    let impulse: ImpulseController

    /// The frame of reference and the camera within it.
    private(set) var frameCamera: FrameCamera
    /// The camera within the current frame (frame coordinates).
    var viewCamera: Camera { frameCamera.camera }
    /// The frame the app opens in and returns to: the star.
    let homeFrame: BodyID
    /// The frame (the one being switched to, during a switch).
    var frameID: BodyID { frameCamera.frame }
    /// The selected body, if any (read by later tickets: impulses, frames).
    private(set) var selectedID: BodyID? {
        didSet {
            guard selectedID != oldValue else { return }
            if let drag = impulse.drag, drag.shipID != selectedID { impulse.cancel() }
            targetID = nil
            onSelectionChange?(selectedID)
        }
    }
    /// The body the selected ship is aimed at (0010): its coasting path and a
    /// small mark stay drawn. Only ever set while a ship is selected; any
    /// change of selection (including to nothing) clears it.
    private(set) var targetID: BodyID?
    /// Whether every planet's and ship's future path is drawn (0010).
    var showsAllFutures = false {
        didSet {
            guard showsAllFutures != oldValue else { return }
            onFuturesChange?(showsAllFutures)
        }
    }
    /// Called on the main actor whenever `showsAllFutures` changes.
    var onFuturesChange: ((Bool) -> Void)?
    /// Called when the labelled closest approach changes (nil: none), for the
    /// scene's accessibility value.
    var onApproachReadout: ((String?) -> Void)?
    private var approachReadout: String?
    /// Called on the main actor whenever `selectedID` changes.
    var onSelectionChange: ((BodyID?) -> Void)?

    private enum Look {
        static let background = SKColor(red: 0.010, green: 0.012, blue: 0.028, alpha: 1)
        /// Smallest drawn sizes (points), so bodies stay visible zoomed out.
        static let minStarRadius = 4.0
        static let minPlanetDiameter = 6.0
        static let minMoonDiameter = 4.0
        /// Star glow and corona, as multiples of the drawn star radius.
        static let glowScale = 6.5, coronaScale = 22.0
        static let minGlowDiameter = 70.0, minCoronaDiameter = 240.0
        /// Cap so a huge zoom doesn't build a 50 000-point sprite.
        static let maxGlowDiameter = 5000.0
        /// Ship marker size is fixed in points.
        static let shipMarkerLength = 11.0
        /// Exhaust while a ship burns (0013): a small warm plume opposite the
        /// thrust, length × width in points, flickering between two opacities.
        static let exhaustSize = (length: 24.0, width: 9.0)
        static let exhaustColor: Textures.RGB = (1.0, 0.80, 0.55)
        static let exhaustAlpha = (low: 0.75, high: 1.0)
        /// A preview that can't be committed yet (the ship's previous burn
        /// hasn't ended) is drawn at this opacity.
        static let blockedPreviewOpacity = 0.35
        /// Asteroids: a dim dot of fixed size (points) and opacity.
        static let asteroidDiameter = 2.0, asteroidAlpha = 0.55
        /// Trails: width in points, and opacity of the newest segment.
        static let planetTrail = (width: 1.5, alpha: 0.42)
        static let moonTrail = (width: 1.1, alpha: 0.38)
        static let shipTrail = (width: 1.1, alpha: 0.55)
        /// Selected object's trail is brightened by this factor.
        static let selectedTrailEmphasis = 1.7
        /// Selection ring: gap from the drawn edge and line width, in points.
        static let ringGap = 7.0, ringWidth = 1.0
        /// The opening view frames the whole system around the star.
        static let homeRadius = DemoSystem.systemExtent
        /// Pan inertia: velocity halves every ~0.12 s after a fling.
        static let inertiaDecay = 6.0
        /// A frame gap longer than this (seconds) cancels inertia.
        static let inertiaMaxGap = 0.25
        /// A drag starting within this many points of the selected ship's
        /// centre aims an impulse rather than panning (about a fingertip).
        static let grabRadius = 44.0
        /// After a commit, the preview fades out over this many seconds.
        static let afterglowSeconds = 0.6
        /// Frame name shown briefly after a switch: hold, then fade (seconds).
        static let frameLabelHold = 0.9, frameLabelFade = 0.8
    }

    // Per body, same indices as `world.bodies`.
    private var visuals: [BodyVisual] = []
    private var trails: [TrailRenderer?] = []
    private var screenPositions: [Vec2] = []
    private var screenRadii: [Double] = []
    private var starIndex: Int?

    /// One body's share of the frame origin this frame, resolved to an index.
    private struct OriginPart {
        let index: Int
        let weight: Double
        /// Its display position now.
        let now: Vec2
        /// Paths are drawn relative to its current position, not its
        /// position at each sample (it doesn't move, or its future is unknown).
        let held: Bool
    }
    /// The frame origin, resolved once per frame (capacity kept).
    private var originParts: [OriginPart] = []
    /// The frame origin at display time (world coordinates).
    private(set) var originNow = Vec2.zero
    /// Future positions of massive bodies, for predicted paths in their frames.
    private var ephemeris = Ephemeris()
    private let frameLabel = SKLabelNode(fontNamed: "HelveticaNeue-Light")

    private let starfield = Starfield()
    private let trailLayer = SKNode()
    private let bodyLayer = SKNode()
    private let selectionRing = SKShapeNode()
    /// Remaining Δv of the selected ship, and the aimed burn's cost (0014).
    private let fuelGauge = FuelGaugeNode()
    private(set) var fuelSpeech: String?
    /// Called when the spoken fuel readout of the selected ship changes.
    var onFuelSpeechChange: ((String?) -> Void)?
    private let prediction = PredictionRenderer()
    /// Closest-approach ticks and label (0015): on the burn preview, and on
    /// the selected ship's coasting path.
    private let approachMarks = ApproachMarks()
    private let futureApproachMarks = ApproachMarks()
    /// Coasting futures (0010): the model, and a fixed pool of quiet renderers
    /// (selected + target + every planet and ship, with room to spare).
    private let futures = BodyFutures()
    private var futureRenderers: [PredictionRenderer] = []
    private var futureShown: [Bool] = []
    private static let futureSlots = 12
    private let targetMark = SKShapeNode()
    /// Pull zones (0012): a pool of faint circles and the radius each path was built for.
    private var zoneNodes: [SKShapeNode] = []
    private var zoneRadii: [Double] = []
    private var zoneIDs: [BodyID] = []
    private var targetMarkRadius = 0.0
    /// How the current one-finger drag is being used (`none`: not at all,
    /// e.g. the rest of a drag whose impulse a second finger abandoned).
    private enum DragMode { case none, pan, impulse }
    private var dragMode = DragMode.none
    /// Whether the last touch-down landed on the selected ship, decided at
    /// touch-down before the ship can move away from under the finger. Nil
    /// when unknown (no single-touch touch-down seen for this drag).
    private var touchDownOnShip: Bool?
    private var ringRadius = 0.0

    private var lastUpdateTime: TimeInterval?
    private var homeScale = 1.0
    private var userMovedCamera = false
    private var panVelocity = Vec2.zero
    private var pinchState: (scale: CGFloat, centroid: Vec2)?
    private var recognizers: [UIGestureRecognizer] = []

    #if DEBUG
    private var frameStats = FrameStats()
    private let statsLabel = SKLabelNode(fontNamed: "Menlo")
    #endif

    private enum BodyVisual {
        case star(core: SKSpriteNode, glow: SKSpriteNode, corona: SKSpriteNode)
        case sphere(root: SKNode, rotor: SKNode, body: SKSpriteNode, halo: SKSpriteNode, minDiameter: Double)
        case ship(SKShapeNode, exhaust: SKSpriteNode)
        case asteroid(SKSpriteNode)
    }

    init(time: TimeControlsModel, trails: TrailRecorder, impulse: ImpulseController = ImpulseController(),
         size: CGSize = CGSize(width: 390, height: 844)) {
        self.time = time
        trailRecorder = trails
        self.impulse = impulse
        let world = time.clock.world
        homeFrame = DemoSystem.looks.first { $0.role == .star }?.id
            ?? world.bodies.first { !$0.isShip }?.id ?? world.bodies.first?.id ?? BodyID(0)
        frameCamera = FrameCamera(frame: homeFrame, camera: Camera(scale: 1))
        super.init(size: size)
        scaleMode = .resizeFill
        anchorPoint = CGPoint(x: 0.5, y: 0.5)
        backgroundColor = Look.background
        frameHome()
        build()
    }

    required init?(coder aDecoder: NSCoder) { fatalError("init(coder:) is not used") }

    // MARK: Building

    private func build() {
        starfield.node.zPosition = -10
        trailLayer.zPosition = 0
        prediction.node.zPosition = 5
        bodyLayer.zPosition = 10
        addChild(starfield.node)
        addChild(trailLayer)
        addChild(prediction.node)
        approachMarks.node.zPosition = 6
        futureApproachMarks.node.zPosition = 6
        addChild(approachMarks.node)
        addChild(futureApproachMarks.node)
        for _ in 0..<Self.futureSlots {
            let r = PredictionRenderer(appearance: .future)
            r.node.zPosition = 4
            addChild(r.node)
            futureRenderers.append(r)
            futureShown.append(false)
        }
        addChild(bodyLayer)
        starfield.layout(viewSize: size)

        let segment = Textures.trailSegment()
        let dot = Textures.dot()
        let exhaustTexture = Textures.glow(Look.exhaustColor, falloff: 1.4, size: 64)
        let bodies = time.clock.world.bodies
        screenPositions = Array(repeating: .zero, count: bodies.count)
        screenRadii = Array(repeating: 0, count: bodies.count)
        for (i, body) in bodies.enumerated() {
            let look = DemoSystem.look(body.id)
            let rgb: Textures.RGB = look?.color ?? (0.7, 0.7, 0.7)
            let color = SKColor(red: rgb.r, green: rgb.g, blue: rgb.b, alpha: 1)
            let role = look?.role ?? (body.isShip ? .ship : body.isParticle ? .asteroid : .planet)

            switch role {
            case .star:
                starIndex = i
                let corona = SKSpriteNode(texture: Textures.glow(rgb, falloff: 3.2))
                corona.blendMode = .add
                corona.alpha = 0.22
                let glow = SKSpriteNode(texture: Textures.glow(rgb, falloff: 2.0))
                glow.blendMode = .add
                glow.alpha = 0.85
                let core = SKSpriteNode(texture: Textures.starDisc(rgb))
                corona.zPosition = 0
                glow.zPosition = 0.1
                core.zPosition = 0.2
                [corona, glow, core].forEach(bodyLayer.addChild)
                // A slow, barely-there breathing of the glow.
                glow.run(.repeatForever(.sequence([.fadeAlpha(to: 0.7, duration: 3), .fadeAlpha(to: 0.85, duration: 3)])))
                visuals.append(.star(core: core, glow: glow, corona: corona))
            case .planet, .moon:
                let root = SKNode()
                let rotor = SKNode()
                let sphere = SKSpriteNode(texture: Textures.litSphere(rgb))
                let halo = SKSpriteNode(texture: Textures.halo(rgb))
                halo.blendMode = .add
                halo.zPosition = 0.1
                sphere.zPosition = 0
                rotor.addChild(sphere)
                rotor.addChild(halo)
                root.addChild(rotor)
                root.zPosition = role == .moon ? 2 : 1
                bodyLayer.addChild(root)
                visuals.append(.sphere(root: root, rotor: rotor, body: sphere, halo: halo,
                                       minDiameter: role == .moon ? Look.minMoonDiameter : Look.minPlanetDiameter))
            case .ship:
                let marker = Self.shipMarker(color: color, length: Look.shipMarkerLength)
                marker.zPosition = 3
                bodyLayer.addChild(marker)
                let exhaust = SKSpriteNode(texture: exhaustTexture)
                exhaust.size = CGSize(width: Look.exhaustSize.length, height: Look.exhaustSize.width)
                // Anchored near its inner end, so it trails from the ship.
                exhaust.anchorPoint = CGPoint(x: 0.1, y: 0.5)
                exhaust.blendMode = .add
                exhaust.zPosition = 2.9
                exhaust.isHidden = true
                exhaust.alpha = Look.exhaustAlpha.high
                exhaust.run(.repeatForever(.sequence([.fadeAlpha(to: Look.exhaustAlpha.low, duration: 0.09),
                                                      .fadeAlpha(to: Look.exhaustAlpha.high, duration: 0.13)])))
                bodyLayer.addChild(exhaust)
                visuals.append(.ship(marker, exhaust: exhaust))
            case .asteroid:
                // One shared texture: SpriteKit batches all of them into one draw.
                let sprite = SKSpriteNode(texture: dot)
                sprite.color = color
                sprite.colorBlendFactor = 1
                sprite.alpha = Look.asteroidAlpha
                sprite.size = CGSize(width: Look.asteroidDiameter, height: Look.asteroidDiameter)
                sprite.zPosition = 0.5
                bodyLayer.addChild(sprite)
                visuals.append(.asteroid(sprite))
            }

            if let look, look.trailSeconds > 0 {
                let style = role == .ship ? Look.shipTrail : role == .moon ? Look.moonTrail : Look.planetTrail
                let trail = TrailRenderer(capacity: TrailRecorder.capacity, color: color, texture: segment,
                                          peakAlpha: style.alpha, width: style.width)
                trailLayer.addChild(trail.node)
                trails.append(trail)
            } else {
                trails.append(nil)
            }
        }

        selectionRing.strokeColor = SKColor(white: 1, alpha: 0.7)
        selectionRing.fillColor = .clear
        selectionRing.lineWidth = Look.ringWidth
        selectionRing.isAntialiased = true
        selectionRing.zPosition = 20
        for _ in 0..<PullZoneTuning.slots {
            let z = SKShapeNode()
            z.strokeColor = .white
            z.fillColor = .clear
            z.lineWidth = PullZoneTuning.lineWidth
            z.isAntialiased = true
            z.zPosition = 3.5
            z.isHidden = true
            addChild(z)
            zoneNodes.append(z)
            zoneRadii.append(0)
        }
        zoneIDs.reserveCapacity(PullZoneTuning.slots)
        selectionRing.isHidden = true
        selectionRing.run(.repeatForever(.sequence([.fadeAlpha(to: 0.45, duration: 1.6),
                                                    .fadeAlpha(to: 0.9, duration: 1.6)])))
        addChild(selectionRing)
        addChild(fuelGauge)

        targetMark.strokeColor = PredictionRenderer.Look.pathColor
        targetMark.fillColor = .clear
        targetMark.lineWidth = Look.ringWidth
        targetMark.isAntialiased = true
        targetMark.alpha = 0.7
        targetMark.zPosition = 19
        targetMark.isHidden = true
        addChild(targetMark)

        frameLabel.fontSize = 13
        frameLabel.fontColor = SKColor(white: 1, alpha: 0.6)
        frameLabel.verticalAlignmentMode = .center
        frameLabel.zPosition = 90
        frameLabel.alpha = 0
        addChild(frameLabel)
        layoutFrameLabel()

        #if DEBUG
        statsLabel.fontSize = 10
        statsLabel.fontColor = SKColor(white: 1, alpha: 0.55)
        statsLabel.horizontalAlignmentMode = .left
        statsLabel.verticalAlignmentMode = .bottom
        statsLabel.zPosition = 100
        addChild(statsLabel)
        layoutStatsLabel()
        applyDebugLaunchArguments()
        #endif
    }

    /// A small, precise chevron pointing along +x (rotated to the velocity).
    private static func shipMarker(color: SKColor, length: Double) -> SKShapeNode {
        let l = CGFloat(length)
        let path = CGMutablePath()
        path.move(to: CGPoint(x: l * 0.55, y: 0))
        path.addLine(to: CGPoint(x: -l * 0.45, y: l * 0.36))
        path.addLine(to: CGPoint(x: -l * 0.2, y: 0))
        path.addLine(to: CGPoint(x: -l * 0.45, y: -l * 0.36))
        path.closeSubpath()
        let node = SKShapeNode(path: path)
        node.strokeColor = color
        node.fillColor = color.withAlphaComponent(0.28)
        node.lineWidth = 1
        node.lineJoin = .miter
        node.isAntialiased = true
        return node
    }

    /// Frames the opening view around the star.
    private func frameHome() {
        let home = homeCamera()
        frameCamera.set(homeFrame, camera: home)
        homeScale = home.scale
    }

    /// The whole system, centred on the star.
    private func homeCamera() -> Camera {
        Camera.fitting(radius: Look.homeRadius, viewSize: (Double(size.width), Double(size.height)))
    }

    /// How a frame frames its body on arrival: centred, at a zoom that suits it.
    private func arrivalCamera(for id: BodyID) -> Camera {
        guard id != homeFrame, let body = time.clock.world.body(id) else { return homeCamera() }
        let radius = FrameTuning.frameRadius(body, role: DemoSystem.look(id)?.role)
        return Camera.fitting(radius: radius, viewSize: (Double(size.width), Double(size.height)))
    }

    override func didChangeSize(_ oldSize: CGSize) {
        super.didChangeSize(oldSize)
        guard size.width > 0, size.height > 0, !visuals.isEmpty else { return }
        starfield.layout(viewSize: size)
        layoutFrameLabel()
        if userMovedCamera {
            homeScale = Camera.fitting(radius: Look.homeRadius,
                                       viewSize: (Double(size.width), Double(size.height))).scale
        } else {
            frameHome()
        }
        #if DEBUG
        layoutStatsLabel()
        #endif
    }

    // MARK: Gestures

    override func didMove(to view: SKView) {
        super.didMove(to: view)
        guard recognizers.isEmpty else { return }
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        pan.maximumNumberOfTouches = 1
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:)))
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        // Not `tap.require(toFail:)`: single taps select at once, and the
        // first tap of a double-tap selects what the second makes the frame.
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        for r in [pan, pinch, tap, doubleTap] as [UIGestureRecognizer] {
            r.delegate = self
            view.addGestureRecognizer(r)
        }
        recognizers = [pan, pinch, tap, doubleTap]
    }

    override func willMove(from view: SKView) {
        super.willMove(from: view)
        recognizers.forEach(view.removeGestureRecognizer)
        recognizers = []
    }

    func gestureRecognizer(_ g: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        true
    }

    private func scenePoint(_ r: UIGestureRecognizer) -> Vec2 {
        guard let view else { return .zero }
        let p = convertPoint(fromView: r.location(in: view))
        return Vec2(Double(p.x), Double(p.y))
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesBegan(touches, with: event)
        guard touches.count == 1, let touch = touches.first else {
            touchDownOnShip = nil
            return
        }
        let p = touch.location(in: self)
        noteTouchDown(at: Vec2(Double(p.x), Double(p.y)))
    }

    /// Records whether a single-finger touch-down at `point` is on the selected ship.
    func noteTouchDown(at point: Vec2) {
        touchDownOnShip = grabsSelectedShip(at: point)
    }

    /// Whether a drag that started at `start` aims an impulse: the decision
    /// made at touch-down when there was one (it wins, either way), else a
    /// hit test of `start` now. Consumes the touch-down decision.
    func dragAimsImpulse(startingAt start: Vec2) -> Bool {
        defer { touchDownOnShip = nil }
        return touchDownOnShip ?? grabsSelectedShip(at: start)
    }

    /// Whether a drag starting at `point` (scene coordinates) aims an impulse:
    /// a ship that can thrust is selected and the point is on or near it.
    func grabsSelectedShip(at point: Vec2) -> Bool {
        let world = time.clock.world
        guard let id = selectedID, ImpulseController.canThrust(id, in: world),
              let i = world.index(of: id), i < screenPositions.count else { return false }
        return (screenPositions[i] - point).length <= max(Look.grabRadius, screenRadii[i] + HitTest.slop)
    }

    @objc private func handlePan(_ r: UIPanGestureRecognizer) {
        guard let view else { return }
        // UIKit y points down, the scene's y points up.
        let t = r.translation(in: view)
        let translation = Vec2(Double(t.x), -Double(t.y))
        switch r.state {
        case .began:
            panVelocity = .zero
            time.wake()
            // Where the finger went down: the recognizer begins after some movement.
            let onShip = dragAimsImpulse(startingAt: scenePoint(r) - translation)
            if onShip, pinchState == nil, let id = selectedID, impulse.begin(shipID: id, in: time.clock.world) {
                dragMode = .impulse
                impulse.move(to: translation)
            } else {
                dragMode = .pan
                userMovedCamera = true
                if FrameTuning.panLeavesBodyFrame, frameID != homeFrame { leaveForFreeCamera() }
                r.setTranslation(.zero, in: view)
                frameCamera.pan(byScreen: translation)
            }
        case .changed:
            switch dragMode {
            case .impulse:
                impulse.move(to: translation)
            case .pan:
                r.setTranslation(.zero, in: view)
                frameCamera.pan(byScreen: translation)
            case .none:
                break
            }
        case .ended:
            if dragMode == .impulse {
                impulse.move(to: translation)
                impulse.end(time: time)
            } else if dragMode == .pan {
                let v = r.velocity(in: view)
                panVelocity = pinchState == nil ? Vec2(Double(v.x), -Double(v.y)) : .zero
            }
            dragMode = .none
        case .cancelled, .failed:
            if dragMode == .impulse { impulse.cancel() }
            dragMode = .none
        default:
            break
        }
    }

    @objc private func handlePinch(_ r: UIPinchGestureRecognizer) {
        switch r.state {
        case .began:
            panVelocity = .zero
            userMovedCamera = true
            time.wake()
            // A second finger abandons an aimed impulse: it becomes a zoom.
            if dragMode == .impulse {
                impulse.cancel()
                dragMode = .none
            }
            pinchState = (r.scale, scenePoint(r))
        case .changed:
            guard let state = pinchState, r.numberOfTouches >= 2 else { return }
            let centroid = scenePoint(r)
            let anchor = state.centroid
            if state.scale > 0 { frameCamera.zoom(by: Double(r.scale / state.scale), about: anchor) }
            // Two fingers moving together also pan.
            frameCamera.pan(byScreen: centroid - anchor)
            pinchState = (r.scale, centroid)
        default:
            pinchState = nil
        }
    }

    @objc private func handleTap(_ r: UITapGestureRecognizer) {
        guard r.state == .ended else { return }
        panVelocity = .zero
        select(at: scenePoint(r))
    }

    /// Selects the object under `point` (scene coordinates), or clears the
    /// selection when the tap hits empty space.
    ///
    /// While a ship is selected, a tap on a planet, moon or asteroid aims the
    /// ship at it instead (0010): the ship stays selected, so a burn in
    /// progress is kept. The star is not a target (owner-may-flip). Another
    /// ship is selected as usual; empty space clears selection and target.
    func select(at point: Vec2) {
        let hit = pickBody(at: point, includingAsteroids: true)
        if canTarget(hit) {
            targetID = hit
            return
        }
        selectedID = hit
    }

    /// Whether a tap on `id` aims the selected ship at it.
    private func canTarget(_ id: BodyID?) -> Bool {
        let world = time.clock.world
        guard let id, let selected = selectedID, world.body(selected)?.isShip == true,
              let body = world.body(id), !body.isShip, !(body.kind == .massive && body.pinned) else { return false }
        return true
    }

    /// The body under `point`. Asteroids come second (owner-may-flip: 200 dots
    /// would otherwise steal taps meant for the planets and ships among them):
    /// they are hit only where nothing else is.
    private func pickBody(at point: Vec2, includingAsteroids: Bool) -> BodyID? {
        if let id = HitTest.pick(point, among: tapTargets(asteroids: false)) { return id }
        return includingAsteroids ? HitTest.pick(point, among: tapTargets(asteroids: true)) : nil
    }

    /// What a tap can hit: the asteroids, or every other body.
    private func tapTargets(asteroids: Bool) -> [HitTest.Target] {
        var targets: [HitTest.Target] = []
        targets.reserveCapacity(asteroids ? screenPositions.count : 32)
        for (i, body) in time.clock.world.bodies.enumerated() where body.isParticle == asteroids {
            targets.append(HitTest.Target(id: body.id, position: screenPositions[i], radius: screenRadii[i]))
        }
        return targets
    }

    /// Toggles the show-all futures.
    func toggleFutures() { showsAllFutures.toggle() }

    /// Selects `id` directly (or clears with nil).
    func select(_ id: BodyID?) {
        selectedID = id.flatMap { time.clock.world.index(of: $0) != nil ? $0 : nil }
    }

    @objc private func handleDoubleTap(_ r: UITapGestureRecognizer) {
        guard r.state == .ended else { return }
        chooseFrame(at: scenePoint(r))
    }

    /// A double-tap at `point` (scene coordinates): the object there becomes
    /// the frame (and stays selected); empty space returns to the star.
    func chooseFrame(at point: Vec2) {
        if let id = pickBody(at: point, includingAsteroids: false) {
            // With a ship selected, a body becomes its target and the frame
            // (the ship stays selected, 0010).
            if canTarget(id) { targetID = id } else { selectedID = id }
            switchFrame(to: id)
        } else {
            switchFrame(to: homeFrame)
        }
    }

    /// Eases into `id`'s frame (centred, at its framing zoom). Again on the
    /// current frame, it re-centres and re-zooms. Asteroids can't be frames
    /// (trails keep no history of where they were).
    func switchFrame(to id: BodyID, animated: Bool = true) {
        guard let body = time.clock.world.body(id), !body.isParticle else { return }
        panVelocity = .zero
        time.wake()
        let target = arrivalCamera(for: id)
        if animated {
            frameCamera.switchTo(id, camera: target)
        } else {
            frameCamera.set(id, camera: target)
        }
        userMovedCamera = id != homeFrame
        showFrameLabel(for: id)
    }

    /// `panLeavesBodyFrame`: eases to the star frame with the camera holding
    /// the world point now at the centre, so the view stops following.
    private func leaveForFreeCamera() {
        let cam = viewCamera
        let starNow = starIndex.map { Self.displayPosition($0, time.clock) } ?? .zero
        frameCamera.switchTo(homeFrame, camera: Camera(center: originNow + cam.center - starNow, scale: cam.scale))
        showFrameLabel(for: homeFrame)
    }

    private func showFrameLabel(for id: BodyID) {
        frameLabel.removeAllActions()
        frameLabel.text = DemoSystem.look(id)?.name ?? "\(id)"
        frameLabel.alpha = 1
        frameLabel.run(.sequence([.wait(forDuration: Look.frameLabelHold),
                                  .fadeOut(withDuration: Look.frameLabelFade)]))
    }

    private func layoutFrameLabel() {
        // Below the status bar / Dynamic Island.
        frameLabel.position = CGPoint(x: 0, y: size.height / 2 - 72)
    }

    // MARK: Frame

    override func update(_ currentTime: TimeInterval) {
        let delta = lastUpdateTime.map { currentTime - $0 } ?? 0
        lastUpdateTime = currentTime
        time.frame(currentTime)
        // A local copy, gone by the end of the frame: holding it across frames
        // would force the clock's arrays to copy on its next step.
        let clock = time.clock
        trailRecorder.observe(clock.world, revision: clock.revision, undoCount: clock.undoCount, steps: clock.stepLog)
        // At most one preview request per frame, from the step just reached.
        impulse.frame(clock)

        // Pan inertia, frame-rate independent. A long gap (back from the
        // background) stops it before it moves anything.
        if delta > Look.inertiaMaxGap { panVelocity = .zero }
        if panVelocity != .zero {
            let dt = min(max(delta, 0), 0.05)
            frameCamera.pan(byScreen: panVelocity * dt)
            panVelocity = panVelocity * exp(-Look.inertiaDecay * dt)
            if panVelocity.length < 8 { panVelocity = .zero }
        }
        frameCamera.advance(to: currentTime)

        render(clock)
        renderPrediction(clock, now: currentTime)
        publishApproachReadout()
        // After the prediction latches this frame's preview (what a release commits).
        updateFuelGauge(clock)

        #if DEBUG
        let maxFPS = Double(view?.window?.windowScene?.screen.maximumFramesPerSecond ?? 60)
        let fps = min(maxFPS, Double(view?.preferredFramesPerSecond ?? 60))
        if let line = frameStats.record(delta: delta, now: currentTime, targetInterval: 1 / max(fps, 1)) {
            statsLabel.text = line
        }
        #endif
    }

    /// Where body `index` is drawn: between the previous and the current
    /// step at the clock's `alpha`.
    static func displayPosition(_ index: Int, _ clock: SimClock) -> Vec2 {
        Interpolation.lerp(clock.previousPositions[index], clock.world.bodies[index].position, clock.alpha)
    }

    /// How many of `trail`'s samples (oldest first) lie behind the drawn
    /// position. Bodies are drawn between steps n−1 and n, so a sample taken
    /// at step n is ahead of the marker; the head segment to the body covers
    /// that span instead. (After a rewind or undo the body is drawn exactly at
    /// step n, where such a sample would coincide with the head anyway.)
    static func trailSamplesBehind(_ trail: TrailBuffer, _ clock: SimClock) -> Int {
        let n = clock.world.step
        var count = trail.count
        while count > 0, trail.step(at: count - 1) >= n { count -= 1 }
        return count
    }

    /// Resolves the frame origin for this frame: each part's body index,
    /// weight and display position, and their weighted sum.
    private func resolveOrigin(_ clock: SimClock) {
        let world = clock.world
        originParts.removeAll(keepingCapacity: true)
        var origin = Vec2.zero
        for part in frameCamera.mix {
            guard let i = world.index(of: part.body) else { continue }
            let body = world.bodies[i]
            let now = Self.displayPosition(i, clock)
            originParts.append(OriginPart(index: i, weight: part.weight, now: now, held: body.kind != .massive || body.pinned))
            origin = origin + now * part.weight
        }
        originNow = origin
    }

    /// Where the frame origin was when sample `k` of trail `i` was taken.
    /// The trail's own body is held at its current position (see the type doc).
    private func trailOrigin(_ trail: TrailBuffer, sample k: Int, of i: Int) -> Vec2 {
        var o = Vec2.zero
        for part in originParts {
            o = o + (part.index == i ? part.now : trail.position(ofBody: part.index, atSample: k)) * part.weight
        }
        return o
    }

    /// Where the frame origin will be at `step`, for ship `shipIndex`'s
    /// predicted path; nil if the ephemeris doesn't reach that far yet.
    private func predictionOrigin(at step: Int, ship shipIndex: Int) -> Vec2? {
        var o = Vec2.zero
        for part in originParts {
            if part.held || part.index == shipIndex {
                o = o + part.now * part.weight
            } else if let p = ephemeris.position(part.index, at: step) {
                o = o + p * part.weight
            } else {
                return nil
            }
        }
        return o
    }

    /// Whether a predicted path may be drawn relative to a moving planet:
    /// then the ephemeris has to cover the preview horizon.
    /// A planet's or moon's own future path reads it whatever the frame.
    private func needsEphemeris(_ clock: SimClock, futures ids: [BodyID]) -> Bool {
        guard !clock.isRewinding else { return false }
        let world = clock.world
        if ids.contains(where: { world.body($0)?.kind == .massive }) { return true }
        guard originParts.contains(where: { !$0.held }) else { return false }
        let shipSelected = selectedID.flatMap { world.body($0) }?.isShip == true
        return shipSelected || !ids.isEmpty || impulse.drag != nil || impulse.afterglow != nil
    }

    /// The bodies whose coasting future is drawn this frame (0010): the
    /// selected body, a ship's target, and with show-all every planet and
    /// ship. The star never moves, so it has none; asteroids only when
    /// selected or targeted. The selected ship's own coast is left out while
    /// its burn is being aimed (the burn preview shows its future then).
    private func futureIDs(_ clock: SimClock) -> [BodyID] {
        if clock.isRewinding { return [] }
        let world = clock.world
        var ids: [BodyID] = []
        func add(_ id: BodyID?) {
            guard let id, !ids.contains(id), let b = world.body(id), !(b.kind == .massive && b.pinned) else { return }
            ids.append(id)
        }
        let aiming = impulse.drag != nil || impulse.afterglow != nil
        if let id = selectedID, !(aiming && world.body(id)?.isShip == true) { add(id) }
        add(targetID)
        if showsAllFutures {
            for body in world.bodies {
                if body.isShip { if body.id != selectedID || !aiming { add(body.id) } }
                else if body.kind == .massive {
                    let role = DemoSystem.look(body.id)?.role
                    if role == .planet || (role == .moon && FutureTuning.showAllIncludesMoons) { add(body.id) }
                }
            }
        }
        return ids.count > Self.futureSlots ? Array(ids.prefix(Self.futureSlots)) : ids
    }

    /// Places every node for the current interpolated state and camera.
    private func render(_ clock: SimClock) {
        resolveOrigin(clock)
        let futureIDs = futureIDs(clock)
        if needsEphemeris(clock, futures: futureIDs) { ephemeris.sync(to: clock.world) }
        let cam = viewCamera
        let origin = originNow
        let world = clock.world
        let count = world.bodies.count
        for i in 0..<count { screenPositions[i] = cam.worldToScreen(Self.displayPosition(i, clock) - origin) }
        let starScreen = starIndex.map { screenPositions[$0] } ?? cam.worldToScreen(.zero - origin)

        // The starfield drifts with the camera's motion through space, so a
        // body frame shows its body's travel against the stars.
        starfield.update(camera: Camera(center: cam.center + origin, scale: cam.scale), referenceScale: homeScale)

        for i in 0..<count {
            let body = world.bodies[i]
            let p = screenPositions[i]
            let point = CGPoint(x: p.x, y: p.y)
            switch visuals[i] {
            case let .star(core, glow, corona):
                let r = max(body.radius * cam.scale, Look.minStarRadius)
                screenRadii[i] = r
                core.position = point
                core.size = CGSize(width: 2 * r, height: 2 * r)
                let g = min(max(2 * r * Look.glowScale, Look.minGlowDiameter), Look.maxGlowDiameter)
                glow.position = point
                glow.size = CGSize(width: g, height: g)
                let c = min(max(2 * r * Look.coronaScale, Look.minCoronaDiameter), Look.maxGlowDiameter)
                corona.position = point
                corona.size = CGSize(width: c, height: c)
            case let .sphere(root, rotor, sphere, halo, minDiameter):
                let d = max(2 * body.radius * cam.scale, minDiameter)
                screenRadii[i] = d / 2
                root.position = point
                let toStar = starScreen - p
                rotor.zRotation = CGFloat(atan2(toStar.y, toStar.x))
                sphere.size = CGSize(width: d, height: d)
                let h = d * Textures.haloScale
                halo.size = CGSize(width: h, height: h)
            case let .ship(marker, exhaust):
                screenRadii[i] = Look.shipMarkerLength / 2
                marker.position = point
                let v = body.velocity
                if v != .zero { marker.zRotation = CGFloat(atan2(v.y, v.x)) }
                // Screen and world axes are parallel (no camera rotation).
                if let burn = world.activeBurn(for: body.id) {
                    exhaust.isHidden = false
                    exhaust.position = point
                    exhaust.zRotation = CGFloat(atan2(-burn.direction.y, -burn.direction.x))
                } else if !exhaust.isHidden {
                    exhaust.isHidden = true
                }
            case let .asteroid(sprite):
                screenRadii[i] = Look.asteroidDiameter / 2
                sprite.position = point
            }
        }

        for i in 0..<count {
            guard let renderer = trails[i] else { continue }
            let trail = trailRecorder.trails[i]
            renderer.update(sampleCount: Self.trailSamplesBehind(trail, clock),
                            point: { cam.worldToScreen(trail[$0] - self.trailOrigin(trail, sample: $0, of: i)) },
                            head: screenPositions[i],
                            emphasis: world.bodies[i].id == selectedID ? Look.selectedTrailEmphasis : 1)
        }

        renderFutures(clock, ids: futureIDs)
        renderPullZones(world)
        updateSelectionRing(world)
        updateTargetMark(world)
    }

    /// Draws the quiet coasting paths (0010), each in the current frame.
    private func renderFutures(_ clock: SimClock, ids: [BodyID]) {
        let world = clock.world
        let paths = futures.paths(for: ids, clock: clock, ephemeris: ephemeris)
        let cam = viewCamera
        var slot = 0
        var marked = false
        for (id, result) in paths {
            guard slot < futureRenderers.count, let i = world.index(of: id) else { continue }
            futureRenderers[slot].update(
                path: .init(result: result, currentStep: world.step, head: screenPositions[i]),
                tether: nil, viewSize: size) { p, step in
                    self.predictionOrigin(at: step, ship: i).map { cam.worldToScreen(p - $0) }
                }
            futureShown[slot] = true
            slot += 1
            if id == selectedID, world.body(id)?.isShip == true {
                marked = true
                updateApproachMarks(futureApproachMarks, result: result, world: world, opacity: 1, ship: i)
            }
        }
        if !marked { futureApproachMarks.hide() }
        for k in slot..<futureRenderers.count where futureShown[k] {
            futureRenderers[k].hide()
            futureShown[k] = false
        }
    }

    /// Draws the pull zones (0012): centred on the body's display position, so
    /// they follow it in every frame; radius from the live state, faded by zoom.
    private func renderPullZones(_ world: World) {
        let aiming = impulse.drag.map(\.shipID)
        PullZone.shown(selected: selectedID, aimingShip: aiming, showAll: showsAllFutures, in: world, into: &zoneIDs)
        var slot = 0
        for id in zoneIDs {
            guard let i = world.index(of: id), let h = PullZone.hillRadius(of: id, in: world) else { continue }
            let r = h * viewCamera.scale
            let alpha = PullZone.fade(screenRadius: r)
            guard alpha > 0, r <= PullZoneTuning.maxScreenRadius else { continue }
            let node = zoneNodes[slot]
            if abs(r - zoneRadii[slot]) > 0.5 || node.path == nil {
                zoneRadii[slot] = r
                node.path = CGPath(ellipseIn: CGRect(x: -r, y: -r, width: 2 * r, height: 2 * r), transform: nil)
            }
            node.position = CGPoint(x: screenPositions[i].x, y: screenPositions[i].y)
            node.alpha = CGFloat(alpha * PullZoneTuning.alpha)
            node.isHidden = false
            slot += 1
        }
        for k in slot..<zoneNodes.count where !zoneNodes[k].isHidden { zoneNodes[k].isHidden = true }
    }

    private func updateTargetMark(_ world: World) {
        guard let id = targetID, selectedID != nil, let i = world.index(of: id) else {
            if !targetMark.isHidden { targetMark.isHidden = true }
            return
        }
        targetMark.isHidden = false
        let r = screenRadii[i] + Look.ringGap
        if abs(r - targetMarkRadius) > 0.5 {
            targetMarkRadius = r
            let path = CGMutablePath()
            path.move(to: CGPoint(x: 0, y: r)); path.addLine(to: CGPoint(x: r, y: 0))
            path.addLine(to: CGPoint(x: 0, y: -r)); path.addLine(to: CGPoint(x: -r, y: 0))
            path.closeSubpath()
            targetMark.path = path
        }
        targetMark.position = CGPoint(x: screenPositions[i].x, y: screenPositions[i].y)
    }

    /// The live preview while aiming; after a commit, the last preview fading out.
    private func renderPrediction(_ clock: SimClock, now: TimeInterval) {
        let world = clock.world
        var path: PredictionRenderer.Path?
        var tether: (from: Vec2, offset: Vec2, strength: Double)?
        var shipIndex = -1
        if let drag = impulse.drag, let i = world.index(of: drag.shipID) {
            shipIndex = i
            if let result = impulse.drawPreview(for: clock) {
                // Dimmed while the ship's last burn is still pending or running:
                // releasing now commits nothing (0013).
                path = .init(result: result, currentStep: world.step, head: screenPositions[i],
                             opacity: impulse.isBlocked(result, clock) ? Look.blockedPreviewOpacity : 1)
            }
            tether = (screenPositions[i], drag.offset, ThrustMapping.curve(drag.offset.length))
        } else if let glow = impulse.afterglow {
            impulse.startAfterglow(at: now)
            let age = now - (glow.since ?? now)
            if age < Look.afterglowSeconds, glow.result.revision == clock.revision,
               let i = world.index(of: glow.result.shipID) {
                shipIndex = i
                path = .init(result: glow.result, currentStep: world.step, head: screenPositions[i],
                             opacity: 1 - age / Look.afterglowSeconds)
            } else {
                impulse.clearAfterglow()
            }
        }
        // Drawn in the frame: each sample relative to the origin at its step.
        let cam = viewCamera
        prediction.update(path: path, tether: tether, viewSize: size) { p, step in
            self.predictionOrigin(at: step, ship: shipIndex).map { cam.worldToScreen(p - $0) }
        }
        if let path {
            updateApproachMarks(approachMarks, result: path.result, world: world, opacity: path.opacity, ship: shipIndex)
        } else {
            approachMarks.hide()
        }
    }

    /// Tells the accessibility layer when the labelled encounter changes.
    private func publishApproachReadout() {
        let readout = approachMarks.readout ?? futureApproachMarks.readout
        guard readout != approachReadout else { return }
        approachReadout = readout
        onApproachReadout?(readout)
    }

    /// Ticks and the label for `result`'s closest approaches, in the current frame.
    private func updateApproachMarks(_ marks: ApproachMarks, result: PreviewResult, world: World, opacity: Double,
                                     ship shipIndex: Int) {
        let cam = viewCamera
        marks.update(
            result: result, currentStep: world.step, opacity: opacity, target: targetID, viewSize: size,
            pointsPerUnit: cam.scale,
            name: { DemoSystem.look($0)?.name },
            zone: { id in world.index(of: id).map { ClosestApproach.zoneRadius(ofBodyAt: $0, in: world) } },
            radius: { world.body($0)?.radius }) { p, step in
                self.predictionOrigin(at: step, ship: shipIndex).map { cam.worldToScreen(p - $0) }
            }
    }

    /// The selected ship's Δv arc; while aiming, with this drag's cost.
    private func updateFuelGauge(_ clock: SimClock) {
        let world = clock.world
        guard let id = selectedID, let i = world.index(of: id), world.bodies[i].isShip,
              world.bodies[i].crash == nil else {
            fuelGauge.update(nil, center: .zero, ringRadius: 0, aiming: false)
            setFuelSpeech(nil)
            return
        }
        let aiming = impulse.drag?.shipID == id
        let readout = aiming ? impulse.fuelReadout(for: clock) : clock.timeline.fuelReadout(for: id)
        fuelGauge.update(readout, center: CGPoint(x: screenPositions[i].x, y: screenPositions[i].y),
                         ringRadius: screenRadii[i] + Look.ringGap, aiming: aiming)
        setFuelSpeech(readout?.spoken(aiming: aiming))
    }

    /// The gauge in words for VoiceOver (the host view's accessibility value);
    /// reported only when it changes.
    private func setFuelSpeech(_ text: String?) {
        guard text != fuelSpeech else { return }
        fuelSpeech = text
        onFuelSpeechChange?(text)
    }

    private func updateSelectionRing(_ world: World) {
        guard let id = selectedID, let i = world.index(of: id) else {
            selectionRing.isHidden = true
            return
        }
        selectionRing.isHidden = false
        let r = screenRadii[i] + Look.ringGap
        if abs(r - ringRadius) > 0.5 {
            ringRadius = r
            selectionRing.path = CGPath(ellipseIn: CGRect(x: -r, y: -r, width: 2 * r, height: 2 * r), transform: nil)
        }
        selectionRing.position = CGPoint(x: screenPositions[i].x, y: screenPositions[i].y)
    }

    // MARK: Debug

    #if DEBUG
    private func layoutStatsLabel() {
        statsLabel.position = CGPoint(x: -size.width / 2 + 12, y: -size.height / 2 + 30)
    }

    /// Screenshot hooks: `-SBFocus <name>` (or `-SBFrame <name>`) makes a body
    /// the frame, `-SBScale <pt per unit>` sets the zoom, `-SBSelect <name>` selects a body,
    /// `-SBHideStats YES` hides the frame overlay, `-SBPause YES` starts
    /// paused, `-SBThrust direct|slingshot` picks the gesture, `-SBAim dx,dy`
    /// holds an impulse drag on the selected ship, `-SBBurn dx,dy[,seconds]`
    /// commits that drag's burn on the selected ship and plays `seconds`
    /// (default 0.5) of game time, for mid-burn screenshots.
    private func applyDebugLaunchArguments() {
        let defaults = UserDefaults.standard
        func id(named key: String) -> BodyID? {
            guard let name = defaults.string(forKey: key) else { return nil }
            return DemoSystem.looks.first { $0.name.lowercased() == name.lowercased() }?.id
        }
        if let frame = id(named: "SBFrame") ?? id(named: "SBFocus") { switchFrame(to: frame, animated: false) }
        let scale = defaults.double(forKey: "SBScale")
        if scale > 0 {
            frameCamera.setCamera(Camera(center: viewCamera.center, scale: scale))
            userMovedCamera = true
        }
        selectedID = id(named: "SBSelect")
        // `-SBTarget <name>` aims the selected ship at a body; `-SBFutures YES` shows all futures.
        if let target = id(named: "SBTarget"), canTarget(target) { targetID = target }
        showsAllFutures = defaults.bool(forKey: "SBFutures")
        statsLabel.isHidden = defaults.bool(forKey: "SBHideStats")
        if let burn = defaults.string(forKey: "SBBurn"), let id = selectedID {
            let parts = burn.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            if parts.count >= 2 {
                let deltaV = ThrustMapping.deltaV(forDrag: Vec2(parts[0], parts[1]), style: impulse.style)
                if (try? time.commit(shipID: id, deltaV: deltaV, thrust: ThrustTuning.burn)) != nil {
                    let seconds = parts.count > 2 ? parts[2] : 0.5
                    var t = 0.0
                    time.frame(t)
                    while t < seconds - 1e-9 {
                        t += min(0.05, seconds - t)
                        time.frame(t)
                    }
                }
            }
        }
        if defaults.bool(forKey: "SBPause") { time.togglePause() }
        if let name = defaults.string(forKey: "SBThrust"), let style = ThrustStyle(rawValue: name) {
            impulse.style = style
        }
        // `-SBAim "dx,dy"`: hold an impulse drag on the selected ship with this
        // offset (points, y up), for mid-drag screenshots.
        if let aim = defaults.string(forKey: "SBAim"), let id = selectedID {
            let parts = aim.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            if parts.count == 2, impulse.begin(shipID: id, in: time.clock.world) {
                impulse.move(to: Vec2(parts[0], parts[1]))
            }
        }
    }

    /// Test hooks.
    var screenPositionsForTesting: [Vec2] { screenPositions }
    func setCameraForTesting(_ camera: Camera) { frameCamera.setCamera(camera) }
    var trailScreenPointsForTesting: [[Vec2]] {
        let clock = time.clock
        resolveOrigin(clock)
        return trailRecorder.trails.enumerated().map { i, trail in
            (0..<Self.trailSamplesBehind(trail, clock)).map {
                viewCamera.worldToScreen(trail[$0] - trailOrigin(trail, sample: $0, of: i))
            }
        }
    }
    var ephemerisForTesting: Ephemeris { ephemeris }
    func setPanVelocityForTesting(_ v: Vec2) { panVelocity = v }
    func renderForTesting() { render(time.clock); updateFuelGauge(time.clock) }
    var predictionDotsForTesting: [Vec2] { prediction.dotPositions }
    var predictionBurnDotCountForTesting: Int { prediction.burnDotCount }
    /// Screen dots of each drawn future path (0010), in slot order, after a render.
    var futureDotsForTesting: [[Vec2]] {
        zip(futureRenderers, futureShown).filter { $0.1 }.map { $0.0.dotPositions }
    }
    /// The target mark's screen position, if showing (after a render).
    var targetMarkPositionForTesting: Vec2? {
        targetMark.isHidden ? nil : Vec2(Double(targetMark.position.x), Double(targetMark.position.y))
    }
    /// Pull-zone circles showing (after a render): screen centre and radius.
    var pullZonesForTesting: [(center: Vec2, radius: Double, alpha: Double)] {
        zoneNodes.filter { !$0.isHidden }.map {
            // The radius is read off the drawn path itself.
            (Vec2(Double($0.position.x), Double($0.position.y)),
             Double($0.path?.boundingBox.width ?? 0) / 2, Double($0.alpha))
        }
    }
    func setTargetForTesting(_ id: BodyID?) { targetID = id }
    /// The fuel gauge's readout text while aiming, and whether it is showing (after a render).
    var fuelGaugeTextForTesting: String? { fuelGauge.labelText }
    var fuelGaugeVisibleForTesting: Bool { !fuelGauge.isHidden }
    var futuresComputingForTesting: Bool { futures.isComputing }
    /// Whether ship `id`'s exhaust is showing (after a render).
    func exhaustVisibleForTesting(_ id: BodyID) -> Bool {
        guard let i = time.clock.world.index(of: id), case let .ship(_, exhaust) = visuals[i] else { return false }
        return !exhaust.isHidden
    }
    #endif
}
