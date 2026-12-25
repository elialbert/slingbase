import Foundation
import SlingCore

/// What the active camera wants (0024): while something is picked or aimed, the
/// view that holds it and its road, above the pill. No SpriteKit and no game:
/// it is given a box to hold and the camera as it is, and gives the camera for
/// this frame. Places are in the coordinates of the camera's frame.
///
/// It is a held camera, not a nervous one. Nothing moves while the box is in
/// view and not much smaller than it; then one ease to a fresh fit. Whether the
/// box is in view is asked of the camera it is heading for, so a road that
/// wobbles or shortens on the way there changes nothing.
///
/// And it comes back (0025). Home is the view the player last chose. It goes out
/// at once, for a reason; when the reason is gone it waits a moment, in case
/// another follows, and eases home, or to a nearer fit of what is still in hand.
struct CyclerFraming {
    /// Every number of the active camera.
    enum Tuning {
        /// Points between a fitted box and the edges of the room for it, and how
        /// near the edges it may come before it is fitted again.
        static let fitMargin = 28.0, keepMargin = 10.0
        /// A view this many times wider than the fit of what it holds closes in on it.
        static let wide = 1.5
        /// It never closes in further than this, points per world unit: a short
        /// road keeps its neighbourhood round it.
        static let closest = 1.4
        /// A box smaller than the view is moved this far in from the edges (part
        /// of the room), and no further.
        static let comfort = 0.2
        /// An ease is all but done after this long, s; with a finger pulling;
        /// and either with Reduce Motion on.
        static let ease = 0.7, pullEase = 1.1, reducedEase = 0.4
        /// So is one that comes back: home, or closer in.
        static let backEase = 1.2
        /// The reason to come back has to last this long first, s.
        static let dwell = 0.4
        /// A launch with nothing to hold after it is watched this long once its road is in view, s.
        static let look = 2.0
        /// With a finger pulling, what it pulls may slide this far, points,
        /// before the view widens more than it has to instead,
        static let slide = 40.0
        /// down to this part of the scale that would do.
        static let extraWide = 0.75
        /// It holds nothing further from the star than this, in system extents:
        /// a road that leaves runs off the edge of the view (0031).
        static let edge = 1.06
    }

    /// The least box round some points.
    struct Box: Equatable {
        private(set) var low = Vec2(.infinity, .infinity), high = Vec2(-.infinity, -.infinity)

        var isEmpty: Bool { low.x > high.x }

        mutating func add(_ p: Vec2, radius: Double = 0) {
            guard p.x.isFinite, p.y.isFinite else { return }
            low = Vec2(min(low.x, p.x - radius), min(low.y, p.y - radius))
            high = Vec2(max(high.x, p.x + radius), max(high.y, p.y + radius))
        }
    }

    /// The part of the screen a box can be seen in, scene points: inside the safe area, above the pill.
    struct Room: Equatable {
        var low: Vec2, high: Vec2

        init(low: Vec2, high: Vec2) { (self.low, self.high) = (low, high) }

        /// `pillTop`: the y of the pill's upper edge.
        init(width: Double, height: Double, top: Double = 0, left: Double = 0, right: Double = 0, pillTop: Double) {
            low = Vec2(-width / 2 + left, pillTop)
            high = Vec2(width / 2 - right, height / 2 - top)
        }

        func inset(_ dx: Double, _ dy: Double) -> Room {
            Room(low: Vec2(low.x + dx, low.y + dy), high: Vec2(high.x - dx, high.y - dy))
        }
        func inset(_ d: Double) -> Room { inset(d, d) }

        var width: Double { max(1, high.x - low.x) }
        var height: Double { max(1, high.y - low.y) }
    }

    /// What there is to hold this frame.
    struct Subject {
        var box = Box()
        /// Where the thing a finger is pulling is; nil without one. The view then only widens.
        var pulled: Vec2?
        /// Held from home: the view is home if that shows it, and else no nearer than home is.
        var isFromHome = false
    }

    /// A view, in the coordinates of the frame of a body.
    struct Home: Equatable {
        var frame: BodyID
        var view: Camera
    }

    /// The camera is this one's to move, and not the player's.
    private(set) var isActive = false
    /// The player's hand put the view where it is, and nothing has come to hand and no pull has begun since. It is
    /// still theirs once what was in hand is let go of.
    private var isTheirs = false
    /// A launch was let go of: its road is fitted once, and watched for a while. Or the builder has arrived, and the planet is (`behold`).
    private(set) var isLastLook = false
    /// How much of that is left, s, and whether its road has been fitted.
    private var look = (left: 0.0, isFitted: false)
    /// Nothing is left to hold, and it is on its way home.
    private(set) var isComingHome = false
    /// For how long there has been a reason to come back, s.
    private var waited = 0.0

    /// The view the player last chose in the star's frame; the opening view until then,
    private var starHome: Home
    private var hasChosen = false
    /// and the one chosen since in the frame of a body that is followed.
    private var followed: Home?
    /// Where it comes back to: the view the player last chose.
    var home: Home { followed ?? starHome }

    private var pick: CyclerThing?
    /// What is held has changed, or a pull on it is over: its view is looked at afresh.
    private var isFresh = false
    /// The pull there is: whether the player had the camera when it began, and the view then.
    private var pull: (wasByHand: Bool, wasTheirs: Bool, view: Camera?)?
    /// It did something.
    private var hasActed = false
    /// The view before a pull that was called off, until it is back there.
    private var before: Camera?

    /// Where the camera is heading. Nil: nowhere.
    private(set) var goal: Camera?
    /// It is heading back there, and not out.
    private var isGoingBack = false
    private var isPulling = false
    /// How fast the middle moves, and the world units in a point grow, a second.
    private var velocity = (middle: Vec2.zero, unit: 0.0)
    private let limits: ClosedRange<Double>

    /// `limits`: of the scale, points per world unit. `opening`: home, until the player chooses another view.
    init(limits: ClosedRange<Double>, opening: Home) { (self.limits, starHome) = (limits, opening) }

    /// What to go back to in another launch: the view the player chose in the
    /// star's frame, if they did, and the one since in the frame of a body that is followed.
    var kept: (home: Home?, followed: Home?) { (hasChosen ? starHome : nil, followed) }

    /// Goes on with what was `kept`.
    mutating func restore(home: Home?, followed: Home?) {
        if let home { (starHome, hasChosen) = (home, true) }
        // (it opens at the view they chose)
        isTheirs = home != nil || followed != nil
        self.followed = followed
    }

    // MARK: Whose camera it is

    /// What is in hand, whether a pull is out of its dead zone, and whether any
    /// finger is down at all. A new pick or a pull takes the camera; with
    /// neither, it goes home.
    mutating func attend(pick now: CyclerThing?, isPulling: Bool, isTouching: Bool? = nil) {
        let isTouching = isTouching ?? isPulling, isNew = now != nil && now != pick
        if isPulling, pull == nil { (pull, before) = ((!isActive && now != nil && !isNew, isTheirs, nil), nil) }
        if isPulling || isNew { (isActive, isTheirs, isComingHome, waited) = (true, false, false, 0) }
        // (Tide in hand has nothing more to show than what it has just launched)
        if isPulling || (isNew && now != .tide) { isLastLook = false }
        if isNew { (isFresh, before) = (true, nil) }
        pick = now
        if isTouching {
            waited = 0
        } else {
            if let pull {
                isFresh = true
                if !hasActed { isTheirs = pull.wasTheirs }
                if !hasActed { if pull.wasByHand { isActive = false } else { before = pull.view } }
            }
            (pull, hasActed) = (nil, false)
        }
        if now == nil, !isPulling, !isLastLook { isActive = false }
    }

    /// The player's hand has the camera, and has put it at `home`: it is
    /// theirs until the pick is no longer `pick`, or a pull begins.
    mutating func letGo(pick now: CyclerThing?, at home: Home) {
        pick = now
        (isActive, isTheirs, isLastLook, isComingHome, waited) = (false, true, false, false, 0)
        (pull, before) = (nil, nil)
        stop()
        if home.frame == starHome.frame {
            (starHome, followed, hasChosen) = (home, nil, true)
        } else {
            followed = home
        }
    }

    /// The opening view is another one now (the screen was turned): so is home, unless the player has chosen one.
    mutating func open(at view: Camera) {
        if !hasChosen { starHome.view = view }
    }

    /// There is no frame of `body` any more: home is the view last chosen in the star's.
    mutating func lost(_ body: BodyID) {
        if followed?.frame == body { followed = nil }
    }

    /// The pull that has just ended did something: it wasn't called off.
    mutating func acted() { hasActed = true }

    /// It launched something. Unless that comes to hand its road is fitted, once, and watched.
    mutating func launched() {
        acted()
        guard isActive else { return }
        isLastLook = true
        look = (Tuning.look, false)
    }

    /// What was in hand is gone, and what it became is worth a look, for as long as the road of a launch
    /// is. Not if the player has moved the camera, or has something else in hand. True: it will look, at what it is given while `isLastLook`.
    mutating func behold(after gone: CyclerThing) -> Bool {
        guard !isTheirs, pick == nil || (pick == gone && isActive), pull == nil else { return false }
        (isActive, isLastLook, isComingHome, waited) = (true, true, false, 0)
        look = (Tuning.look, false)
        return true
    }

    /// The camera's coordinates are other ones now.
    mutating func stop() {
        goal = nil
        velocity = (.zero, 0)
    }

    // MARK: Fits

    /// The scale at which `box` just fits.
    private func fitting(_ box: Box, _ room: Room) -> Double {
        let inside = room.inset(Tuning.fitMargin), size = box.high - box.low
        let scale = min(inside.width / max(size.x, 1e-9), inside.height / max(size.y, 1e-9))
        return min(max(scale, limits.lowerBound), min(Tuning.closest, limits.upperBound))
    }

    static func holds(_ box: Box, _ camera: Camera, in room: Room) -> Bool {
        let low = camera.worldToScreen(box.low), high = camera.worldToScreen(box.high), slack = 1e-6
        return low.x >= room.low.x - slack && low.y >= room.low.y - slack && high.x <= room.high.x + slack && high.y <= room.high.y + slack
    }

    /// The middle nearest `want` with `box` inside `room` at `scale`; if it is too big for that, in the middle of it.
    private static func middle(nearest want: Vec2, holding box: Box, in room: Room, scale: Double) -> Vec2 {
        func along(_ want: Double, _ low: Double, _ high: Double, _ from: Double, _ to: Double) -> Double {
            let least = high - to / scale, most = low - from / scale
            return least > most ? (least + most) / 2 : min(max(want, least), most)
        }
        return Vec2(along(want.x, box.low.x, box.high.x, room.low.x, room.high.x),
                    along(want.y, box.low.y, box.high.y, room.low.y, room.high.y))
    }

    /// A fresh fit: a big box in the middle, a small one only well clear of the edges.
    func fit(_ box: Box, from camera: Camera, in room: Room, mayCloseIn: Bool = true) -> Camera {
        let fitted = fitting(box, room), scale = mayCloseIn ? fitted : min(camera.scale, fitted)
        let inside = room.inset(Tuning.fitMargin).inset(Tuning.comfort * room.width, Tuning.comfort * room.height)
        return Camera(center: Self.middle(nearest: camera.center, holding: box, in: inside, scale: scale), scale: scale)
    }

    /// Wide enough for `box`, about the thing at `pulled`, which slides as little as may be. Never nearer than `most`.
    func widened(_ box: Box, about pulled: Vec2, from camera: Camera, most: Double, in room: Room) -> Camera {
        let inside = room.inset(Tuning.fitMargin), at = camera.worldToScreen(pulled), least = min(most, fitting(box, room))
        var scale = least
        func side(_ space: Double, _ reach: Double) {
            if reach > 0 { scale = min(scale, max(0, space + Tuning.slide) / reach) }
        }
        side(inside.high.x - at.x, box.high.x - pulled.x)
        side(at.x - inside.low.x, pulled.x - box.low.x)
        side(inside.high.y - at.y, box.high.y - pulled.y)
        side(at.y - inside.low.y, pulled.y - box.low.y)
        scale = min(least, max(scale, least * Tuning.extraWide, limits.lowerBound))
        return Camera(center: Self.middle(nearest: pulled - at * (1 / scale), holding: box, in: inside, scale: scale), scale: scale)
    }

    // MARK: Frames

    /// A frame, `seconds` long. `subject`: nil when there is nothing to go by
    /// (its road isn't worked out yet, a finger has only just landed): it glides
    /// to a stop. `isStill`: it stops at once, whatever it was doing, and goes on
    /// from there when that is over. `isHomeElsewhere`: home
    /// is in another frame than the camera, and it is for the caller to go
    /// there once `isComingHome`. Gives the camera, if it moves.
    mutating func frame(_ seconds: Double, _ camera: Camera, subject: Subject?, in room: Room, isStill: Bool = false,
                        isHomeElsewhere: Bool = false, reducesMotion: Bool = false) -> Camera? {
        if isStill {
            pause(seconds)
            return nil
        }
        let hasPull = subject?.pulled != nil
        if hasPull, !isPulling {
            if pull?.view == nil { pull?.view = camera }
            // (what it was heading for may be nearer, or slide the thing from under the finger)
            goal = nil
            velocity.unit = max(0, velocity.unit)
        }
        isPulling = hasPull
        if isLastLook, !isPulling {
            watch(seconds, camera, subject, room)
        } else if isActive {
            hold(seconds, camera, subject, room, isHomeElsewhere)
        } else {
            comeHome(seconds, camera, isHomeElsewhere)
        }
        return ease(seconds, camera, reducesMotion)
    }

    private mutating func pause(_ seconds: Double) {
        if isLastLook {
            if goal != nil { look.isFitted = false }
        } else if isActive {
            // (half way back is no place to stay)
            if let goal, isGoingBack { (isFresh, before) = (true, goal) }
        } else {
            waited += seconds
        }
        (isPulling, isComingHome) = (false, false)
        stop()
    }

    private mutating func head(for view: Camera, isBack: Bool) {
        (goal, isGoingBack, waited) = (view, isBack, 0)
        (isFresh, before) = (false, nil)
    }

    /// The road of a launch: brought into view if it isn't, never closed in on (the next launch may be a long one again).
    private mutating func watch(_ seconds: Double, _ camera: Camera, _ subject: Subject?, _ room: Room) {
        if !look.isFitted {
            if let box = subject?.box, !box.isEmpty {
                if !Self.holds(box, goal ?? camera, in: room.inset(Tuning.keepMargin)) {
                    head(for: fit(box, from: camera, in: room, mayCloseIn: false), isBack: false)
                }
                look = (Tuning.look + (goal == nil ? 0 : Tuning.ease), true)
            } else {
                goal = nil
            }
        }
        look.left -= seconds
        guard look.left <= 0 else { return }
        // (it has waited long enough)
        (isLastLook, isFresh, waited) = (false, true, Tuning.dwell)
        if pick == nil { isActive = false }
    }

    /// What is in hand or pulled: out at once when it leaves the view, back in once that has been too wide for a moment.
    private mutating func hold(_ seconds: Double, _ camera: Camera, _ subject: Subject?, _ room: Room, _ isHomeElsewhere: Bool) {
        guard let subject, !subject.box.isEmpty else {
            goal = nil
            return
        }
        let box = subject.box, at = goal ?? camera, near = room.inset(Tuning.keepMargin), isHeld = Self.holds(box, at, in: near)
        if let pulled = subject.pulled {
            if !isHeld { head(for: widened(box, about: pulled, from: camera, most: min(at.scale, camera.scale), in: room), isBack: false) }
            return
        }
        let back: Camera, isTooWide: Bool
        if subject.isFromHome {
            // (seen from another frame, home is only a scale)
            let base = isHomeElsewhere ? Camera(center: camera.center, scale: home.view.scale) : home.view
            let isShown = Self.holds(box, base, in: near)
            back = isShown ? base : fit(box, from: base, in: room, mayCloseIn: false)
            if isShown, !isHomeElsewhere {
                // (further in than where it leaves: at the very edge it doesn't go to and fro)
                isTooWide = at != base && (isFresh || Self.holds(box, base, in: room.inset(Tuning.fitMargin)))
            } else {
                isTooWide = at.scale * (isFresh ? 1.05 : Tuning.wide) < back.scale
            }
        } else {
            let fitted = fitting(box, room)
            if let before {
                back = Self.holds(box, before, in: near) && before.scale * Tuning.wide >= fitted ? before : fit(box, from: before, in: room)
                isTooWide = at != back
            } else {
                back = fit(box, from: camera, in: room)
                isTooWide = at.scale * Tuning.wide < fitted
            }
        }
        if !isHeld {
            head(for: back, isBack: false)
        } else if isTooWide {
            waited += seconds
            if waited >= Tuning.dwell { head(for: back, isBack: true) }
        } else {
            (waited, isFresh, before) = (0, false, nil)
        }
    }

    /// Nothing to hold. At home it never moves.
    private mutating func comeHome(_ seconds: Double, _ camera: Camera, _ isHomeElsewhere: Bool) {
        guard isHomeElsewhere || camera != home.view else {
            (goal, isComingHome, waited) = (nil, false, 0)
            return
        }
        waited += seconds
        isComingHome = waited >= Tuning.dwell
        goal = isComingHome && !isHomeElsewhere ? home.view : nil
        isGoingBack = true
    }

    /// Critically damped, in the middle and in world units a point: the edges
    /// of the view then move as one, and what is in view at both ends of an
    /// ease is in view all the way. A new goal bends it; it never jumps.
    private mutating func ease(_ seconds: Double, _ camera: Camera, _ reducesMotion: Bool) -> Camera? {
        guard goal != nil || velocity.unit != 0 || velocity.middle != .zero, seconds > 0 else { return nil }
        // (5.8: 98% of the way there)
        let rate = 5.8 / (reducesMotion ? Tuning.reducedEase : isPulling ? Tuning.pullEase : goal != nil && isGoingBack ? Tuning.backEase : Tuning.ease)
        let unit = 1 / camera.scale, range = (1 / limits.upperBound)...(1 / limits.lowerBound)
        // With nowhere to go, to where it would glide to a stop.
        let to = goal?.center ?? camera.center + velocity.middle * (1 / rate)
        let toUnit = min(max(goal.map { 1 / $0.scale } ?? unit + velocity.unit / rate, range.lowerBound), range.upperBound)
        let decay = exp(-rate * seconds)
        let off = camera.center - to, push = velocity.middle + off * rate
        let offUnit = unit - toUnit, pushUnit = velocity.unit + offUnit * rate
        let middle = to + (off + push * seconds) * decay
        let next = min(max(toUnit + (offUnit + pushUnit * seconds) * decay, range.lowerBound), range.upperBound)
        velocity = ((push - (off + push * seconds) * rate) * decay, (pushUnit - (offUnit + pushUnit * seconds) * rate) * decay)
        // There, to a twentieth of a point, and all but still.
        let isThere = (middle - to).length < 0.05 * next && abs(next - toUnit) < 1e-4 * next
        if isThere, velocity.middle.length < next, abs(velocity.unit) < 2e-3 * next {
            defer { stop() }
            return goal ?? Camera(center: to, scale: 1 / toUnit)
        }
        return Camera(center: middle, scale: 1 / next)
    }
}
