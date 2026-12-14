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
/// clears the selection.
@MainActor
final class SystemScene: SKScene, UIGestureRecognizerDelegate {
    /// The time source. The scene drives its frame loop (so stepping and
    /// drawing happen in one place each frame) but only reads its state.
    let time: TimeControlsModel
    /// Past trails, built from the worlds the clock reports.
    private(set) var trailRecorder: TrailRecorder

    /// The world-to-screen transform.
    private(set) var viewCamera: Camera
    /// The selected body, if any (read by later tickets: impulses, frames).
    private(set) var selectedID: BodyID? {
        didSet { if selectedID != oldValue { onSelectionChange?(selectedID) } }
    }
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
    }

    // Per body, same indices as `world.bodies`.
    private var visuals: [BodyVisual] = []
    private var trails: [TrailRenderer?] = []
    private var screenPositions: [Vec2] = []
    private var screenRadii: [Double] = []
    private var starIndex: Int?

    private let starfield = Starfield()
    private let trailLayer = SKNode()
    private let bodyLayer = SKNode()
    private let selectionRing = SKShapeNode()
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
    /// Screenshot hook: keep this body centred (launch argument `-SBFocus <name>`).
    private var debugFocus: BodyID?
    #endif

    private enum BodyVisual {
        case star(core: SKSpriteNode, glow: SKSpriteNode, corona: SKSpriteNode)
        case sphere(root: SKNode, rotor: SKNode, body: SKSpriteNode, halo: SKSpriteNode, minDiameter: Double)
        case ship(SKShapeNode)
    }

    init(time: TimeControlsModel, trails: TrailRecorder, size: CGSize = CGSize(width: 390, height: 844)) {
        self.time = time
        trailRecorder = trails
        viewCamera = Camera(scale: 1)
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
        bodyLayer.zPosition = 10
        addChild(starfield.node)
        addChild(trailLayer)
        addChild(bodyLayer)
        starfield.layout(viewSize: size)

        let segment = Textures.trailSegment()
        let bodies = time.clock.world.bodies
        screenPositions = Array(repeating: .zero, count: bodies.count)
        screenRadii = Array(repeating: 0, count: bodies.count)
        for (i, body) in bodies.enumerated() {
            let look = DemoSystem.look(body.id)
            let rgb: Textures.RGB = look?.color ?? (0.7, 0.7, 0.7)
            let color = SKColor(red: rgb.r, green: rgb.g, blue: rgb.b, alpha: 1)
            let role = look?.role ?? (body.isShip ? .ship : .planet)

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
                visuals.append(.ship(marker))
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
        selectionRing.isHidden = true
        selectionRing.run(.repeatForever(.sequence([.fadeAlpha(to: 0.45, duration: 1.6),
                                                    .fadeAlpha(to: 0.9, duration: 1.6)])))
        addChild(selectionRing)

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
        viewCamera = Camera.fitting(radius: Look.homeRadius,
                                    viewSize: (Double(size.width), Double(size.height)))
        homeScale = viewCamera.scale
    }

    override func didChangeSize(_ oldSize: CGSize) {
        super.didChangeSize(oldSize)
        guard size.width > 0, size.height > 0, !visuals.isEmpty else { return }
        starfield.layout(viewSize: size)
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
        for r in [pan, pinch, tap] as [UIGestureRecognizer] {
            r.delegate = self
            view.addGestureRecognizer(r)
        }
        recognizers = [pan, pinch, tap]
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

    @objc private func handlePan(_ r: UIPanGestureRecognizer) {
        guard let view else { return }
        switch r.state {
        case .began:
            panVelocity = .zero
            userMovedCamera = true
            clearDebugFocus()
            time.wake()
        case .changed:
            let t = r.translation(in: view)
            r.setTranslation(.zero, in: view)
            // UIKit y points down, the scene's y points up.
            viewCamera.pan(byScreen: Vec2(Double(t.x), -Double(t.y)))
        case .ended:
            let v = r.velocity(in: view)
            panVelocity = pinchState == nil ? Vec2(Double(v.x), -Double(v.y)) : .zero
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
            pinchState = (r.scale, scenePoint(r))
        case .changed:
            guard let state = pinchState, r.numberOfTouches >= 2 else { return }
            let centroid = scenePoint(r)
            let anchor = state.centroid
            if state.scale > 0 { viewCamera.zoom(by: Double(r.scale / state.scale), about: anchor) }
            // Two fingers moving together also pan.
            viewCamera.pan(byScreen: centroid - anchor)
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
    func select(at point: Vec2) {
        var targets: [HitTest.Target] = []
        targets.reserveCapacity(screenPositions.count)
        for (i, body) in time.clock.world.bodies.enumerated() {
            targets.append(HitTest.Target(id: body.id, position: screenPositions[i], radius: screenRadii[i]))
        }
        selectedID = HitTest.pick(point, among: targets)
    }

    /// Selects `id` directly (or clears with nil).
    func select(_ id: BodyID?) {
        selectedID = id.flatMap { time.clock.world.index(of: $0) != nil ? $0 : nil }
    }

    // MARK: Frame

    override func update(_ currentTime: TimeInterval) {
        let delta = lastUpdateTime.map { currentTime - $0 } ?? 0
        lastUpdateTime = currentTime
        time.frame(currentTime)
        // A local copy, gone by the end of the frame: holding it across frames
        // would force the clock's arrays to copy on its next step.
        let clock = time.clock
        trailRecorder.observe(clock.world, revision: clock.revision)

        // Pan inertia, frame-rate independent. A long gap (back from the
        // background) stops it before it moves anything.
        if delta > Look.inertiaMaxGap { panVelocity = .zero }
        if panVelocity != .zero {
            let dt = min(max(delta, 0), 0.05)
            viewCamera.pan(byScreen: panVelocity * dt)
            panVelocity = panVelocity * exp(-Look.inertiaDecay * dt)
            if panVelocity.length < 8 { panVelocity = .zero }
        }

        #if DEBUG
        if let focus = debugFocus, let i = clock.world.index(of: focus) {
            viewCamera.center = Self.displayPosition(i, clock)
        }
        #endif

        render(clock)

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

    /// Places every node for the current interpolated state and camera.
    private func render(_ clock: SimClock) {
        let cam = viewCamera
        let world = clock.world
        let count = world.bodies.count
        for i in 0..<count { screenPositions[i] = cam.worldToScreen(Self.displayPosition(i, clock)) }
        let starScreen = starIndex.map { screenPositions[$0] } ?? cam.worldToScreen(.zero)

        starfield.update(camera: cam, referenceScale: homeScale)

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
            case let .ship(marker):
                screenRadii[i] = Look.shipMarkerLength / 2
                marker.position = point
                let v = body.velocity
                if v != .zero { marker.zRotation = CGFloat(atan2(v.y, v.x)) }
            }
        }

        for i in 0..<count {
            guard let renderer = trails[i] else { continue }
            let trail = trailRecorder.trails[i]
            renderer.update(sampleCount: Self.trailSamplesBehind(trail, clock),
                            point: { cam.worldToScreen(trail[$0]) },
                            head: screenPositions[i],
                            emphasis: world.bodies[i].id == selectedID ? Look.selectedTrailEmphasis : 1)
        }

        updateSelectionRing(world)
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

    private func clearDebugFocus() {
        #if DEBUG
        debugFocus = nil
        #endif
    }

    #if DEBUG
    private func layoutStatsLabel() {
        statsLabel.position = CGPoint(x: -size.width / 2 + 12, y: -size.height / 2 + 30)
    }

    /// Screenshot hooks: `-SBFocus <name>` keeps a body centred, `-SBScale <pt
    /// per unit>` sets the zoom, `-SBSelect <name>` selects a body,
    /// `-SBHideStats YES` hides the frame overlay.
    private func applyDebugLaunchArguments() {
        let defaults = UserDefaults.standard
        func id(named key: String) -> BodyID? {
            guard let name = defaults.string(forKey: key) else { return nil }
            return DemoSystem.looks.first { $0.name.lowercased() == name.lowercased() }?.id
        }
        debugFocus = id(named: "SBFocus")
        let scale = defaults.double(forKey: "SBScale")
        if scale > 0 {
            viewCamera = Camera(center: viewCamera.center, scale: scale)
            userMovedCamera = true
        }
        selectedID = id(named: "SBSelect")
        statsLabel.isHidden = defaults.bool(forKey: "SBHideStats")
    }

    /// Test hooks.
    var screenPositionsForTesting: [Vec2] { screenPositions }
    func setCameraForTesting(_ camera: Camera) { viewCamera = camera }
    func setPanVelocityForTesting(_ v: Vec2) { panVelocity = v }
    func renderForTesting() { render(time.clock) }
    #endif
}
