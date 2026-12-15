import Foundation
import SlingCore

/// Reference-frame tuning (0006). Every constant for frames lives here.
enum FrameTuning {
    /// A frame switch (and its zoom) takes this long, real seconds.
    static let switchSeconds = 0.7
    /// Owner-may-flip: whether a one-finger pan in a body frame leaves it for
    /// the star frame (the camera then stays put in space while the body
    /// drifts away). Off: a pan only moves the view within the frame, so the
    /// body stays fixed on screen where the pan left it, and a double-tap on
    /// it centres it again. Zoomed in on a planet or ship, breaking the frame
    /// would send it off screen within a second or two.
    static let panLeavesBodyFrame = false
    /// What a body frame frames on arrival, in world units around the body:
    /// planets and moons `bodyRadii ×` their collision radius (Atlas then
    /// shows its moon's whole orbit, the moon frame zooms closer than
    /// Atlas's; 0009 shrank radii 3–5× and raised this from 5 to keep about
    /// the same framing); ships a fixed `shipRadius`, enough to see the
    /// neighbourhood of a flyby.
    static let bodyRadii = 18.0
    static let shipRadius = 30.0

    /// The radius to frame for `body` (the star frames the whole system).
    static func frameRadius(_ body: Body, role: DemoSystem.Role?) -> Double {
        switch role ?? (body.isShip ? .ship : body.isParticle ? .asteroid : .planet) {
        case .star: DemoSystem.systemExtent
        case .ship, .asteroid: shipRadius
        case .planet, .moon: max(body.radius * bodyRadii, 1)
        }
    }
}

/// Cubic ease-in-out on 0…1 (exact at both ends, symmetric, monotone).
enum Ease {
    static func inOut(_ t: Double) -> Double {
        let x = min(max(t, 0), 1)
        if x < 0.5 { return 4 * x * x * x }
        let y = 2 - 2 * x
        return 1 - y * y * y / 2
    }
}

/// One body's share of the frame origin.
struct FramePart: Equatable, Sendable {
    var body: BodyID
    var weight: Double
}

/// Which body the view is drawn relative to, the camera inside that frame,
/// and an in-progress switch between frames.
///
/// A frame is a body; its origin moves with the body (translation only, no
/// rotation). A point `p` sampled at step `s` is drawn at
/// `camera.worldToScreen(p − origin(s))`. The default frame is the star
/// (pinned at the world origin, so the star frame is plain world
/// coordinates, exactly as in 0003). "Free camera" is any frame with the
/// camera panned off its body; in the star frame that is 0003's camera.
///
/// A switch never jumps: for `switchSeconds` the origin is a weighted mix of
/// the old frame (itself possibly a mix, if a switch was interrupted) and
/// the new body, and the camera centre (in the mixed frame's coordinates)
/// and zoom ease from where they were to the new frame's framing. Both move
/// continuously, so every drawn point does.
///
/// Origin weight: with a plain eased weight `w`, a big zoom-in (log-blended
/// scale) would fling the target out of the screen before it settles,
/// because its offset shrinks linearly while the zoom grows exponentially.
/// The origin and centre therefore use `u = 1 − (1 − w)·s₀/s(w)` (for a
/// zoom in; `u = w` otherwise), which makes the target's on-screen offset
/// shrink exactly as `1 − w`.
struct FrameCamera: Equatable, Sendable {
    /// The frame shown (the one being switched to, during a switch).
    private(set) var frame: BodyID
    /// Centre (frame coordinates; mixed-frame coordinates during a switch) and zoom.
    private(set) var camera: Camera
    /// The origin now, as weights summing to 1: `[frame: 1]` when settled.
    private(set) var mix: [FramePart]
    private(set) var transition: Transition?

    struct Transition: Equatable, Sendable {
        /// The origin the switch started from.
        var from: [FramePart]
        /// Real time the switch started; set on the first `advance`.
        var start: TimeInterval?
        var duration: Double
        /// Target zoom / starting zoom: fixes the origin-weight curve.
        var zoomRatio: Double
        /// The camera animation; nil once a gesture took the camera over
        /// (the origin keeps blending on its own curve).
        var animation: Animation?
        /// Eased progress 0…1 as of the last `advance`.
        var progress = 0.0

        struct Animation: Equatable, Sendable {
            var from: Camera
            var to: Camera
        }
    }

    init(frame: BodyID, camera: Camera) {
        self.frame = frame
        self.camera = camera
        mix = [FramePart(body: frame, weight: 1)]
    }

    var isSwitching: Bool { transition != nil }

    /// Origin weight for eased progress `w` with zoom ratio `r` (see above).
    static func originWeight(_ w: Double, zoomRatio r: Double) -> Double {
        guard r > 1, r.isFinite else { return w }
        return max(w, 1 - (1 - w) * Foundation.pow(r, -w))
    }

    /// Starts switching to `body`, ending at `target` (its centre in the
    /// new frame's coordinates). From the current state, mid-switch or not.
    mutating func switchTo(_ body: BodyID, camera target: Camera,
                           duration: Double = FrameTuning.switchSeconds) {
        let ratio = target.scale / camera.scale
        frame = body
        transition = Transition(from: mix, start: nil, duration: max(duration, 1e-3), zoomRatio: ratio,
                                animation: .init(from: camera, to: target))
    }

    /// Jumps to `body` with no animation (launch, tests).
    mutating func set(_ body: BodyID, camera: Camera) {
        frame = body
        self.camera = camera
        transition = nil
        mix = [FramePart(body: body, weight: 1)]
    }

    /// A gesture takes the camera: its animation stops where it is (the
    /// origin, if switching, keeps blending to the new frame).
    mutating func takeOver() {
        transition?.animation = nil
    }

    /// Pans the view. During a switch the camera keeps easing to the new
    /// frame, offset by the pan: both ends of its animation move by the same
    /// world distance, which is exactly the pan at the current zoom.
    mutating func pan(byScreen delta: Vec2) {
        let shift = delta * (1 / camera.scale)
        camera.pan(byScreen: delta)
        if var a = transition?.animation {
            a.from.center = a.from.center - shift
            a.to.center = a.to.center - shift
            transition?.animation = a
        }
    }

    mutating func zoom(by factor: Double, about anchor: Vec2) {
        takeOver()
        camera.zoom(by: factor, about: anchor)
    }

    /// Replaces the camera within the current frame (no switch).
    mutating func setCamera(_ c: Camera) {
        takeOver()
        camera = c
    }

    /// Updates the switch for real time `now`: progress, origin mix, camera.
    mutating func advance(to now: TimeInterval) {
        guard var t = transition else { return }
        let start = t.start ?? now
        t.start = start
        let w = Ease.inOut((now - start) / t.duration)
        t.progress = w
        if w >= 1 {
            if let a = t.animation { camera = a.to }
            transition = nil
            mix.removeAll(keepingCapacity: true)
            mix.append(FramePart(body: frame, weight: 1))
            return
        }
        let u = Self.originWeight(w, zoomRatio: t.zoomRatio)
        mix.removeAll(keepingCapacity: true)
        var target = u
        for part in t.from {
            if part.body == frame {
                target += part.weight * (1 - u)
            } else if part.weight * (1 - u) > 0 {
                mix.append(FramePart(body: part.body, weight: part.weight * (1 - u)))
            }
        }
        mix.append(FramePart(body: frame, weight: target))
        if let a = t.animation {
            let center = Interpolation.lerp(a.from.center, a.to.center, u)
            let scale = a.from.scale * Foundation.pow(a.to.scale / a.from.scale, w)
            camera = Camera(center: center, scale: scale)
        }
        transition = t
    }
}
