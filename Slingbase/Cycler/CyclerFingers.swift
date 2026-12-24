import Foundation
import SlingCore

/// What fingers can do to the scene. Points are scene points (y up).
@MainActor
protocol CyclerHands: AnyObject {
    /// A finger came down: true takes it (`drag`, then `lift` or `callOff`, follow); false leaves it to the camera.
    func grab(at point: Vec2) -> Bool
    func drag(to point: Vec2)
    func lift()
    /// The finger turned into something else: undo, don't act.
    func callOff()
    func pan(by delta: Vec2)
    func zoom(by factor: Double, about point: Vec2)
    /// A finger came and went (after its `lift`, if it was taken). False: it was for something
    /// that is done with it, and can't be the first half of a double tap.
    func tap(at point: Vec2) -> Bool
    func doubleTap(at point: Vec2)
}

/// Tells pulls, pans, pinches and taps apart (web/src/app/toyshell.ts). Raw
/// touches and not gesture recognizers: a hand on something has to be known
/// the moment it lands, before that something has moved on.
@MainActor
final class CyclerFingers {
    private enum Mode { case none, grab, pan, pinch }

    weak var hands: CyclerHands?
    private var mode = Mode.none
    private var fingers: [(id: ObjectIdentifier, at: Vec2)] = []
    private var downAt = Vec2.zero, downTime = 0.0
    /// The furthest this finger has been from where it came down.
    private var slip = 0.0
    private var pinch: (span: Double, middle: Vec2)?
    private var lastTap: (time: Double, at: Vec2)?
    /// When the last finger of a pinch lifted.
    private var pinchEnd = -Double.infinity

    /// Fingers are moving the camera, or two are down and about to.
    var hasCamera: Bool { mode == .pinch || (mode == .pan && slip > CyclerTouch.panSlip) }

    /// Any finger is on the glass.
    var areDown: Bool { !fingers.isEmpty }

    func down(_ id: ObjectIdentifier, at point: Vec2, time: Double) {
        // (one that never said it lifted)
        fingers.removeAll { $0.id == id }
        fingers.append((id, point))
        if fingers.count == 1 {
            downAt = point
            downTime = time
            slip = 0
            // The hand is still settling after a pinch: this one means nothing (a second makes it a pinch again).
            guard !(0..<CyclerTouch.settleSeconds).contains(time - pinchEnd) else {
                mode = .none
                return
            }
            mode = hands?.grab(at: point) == true ? .grab : .pan
            return
        }
        if mode == .grab { hands?.callOff() }
        mode = .pinch
        pinch = nil
        // (a tap before a pinch and one after it are not a double tap)
        lastTap = nil
    }

    func move(_ id: ObjectIdentifier, to point: Vec2) {
        guard let k = fingers.firstIndex(where: { $0.id == id }) else { return }
        let before = fingers[k].at
        fingers[k].at = point
        slip = max(slip, (point - downAt).length)
        switch mode {
        case .grab: hands?.drag(to: point)
        case .pan: if slip > CyclerTouch.panSlip { hands?.pan(by: point - before) }
        case .pinch:
            guard fingers.count >= 2 else { return }
            let a = fingers[0].at, b = fingers[1].at, span = (a - b).length, middle = (a + b) * 0.5
            if let pinch, pinch.span > 0, span > 0 {
                hands?.pan(by: middle - pinch.middle)
                hands?.zoom(by: span / pinch.span, about: middle)
            }
            pinch = (span, middle)
        case .none: break
        }
    }

    func up(_ id: ObjectIdentifier, at point: Vec2, time: Double, cancelled: Bool = false) {
        guard let k = fingers.firstIndex(where: { $0.id == id }) else { return }
        if !cancelled, mode == .grab { move(id, to: point) }
        fingers.remove(at: k)
        if mode == .pinch {
            // (what is left of a pinch does nothing until every finger is up)
            pinch = nil
            if fingers.isEmpty {
                mode = .none
                pinchEnd = time
            }
            return
        }
        guard fingers.isEmpty else { return }
        let was = mode
        mode = .none
        guard was != .none else { return }
        if cancelled {
            if was == .grab { hands?.callOff() }
            return
        }
        if was == .grab { hands?.lift() }
        guard slip <= CyclerTouch.tapSlip, time - downTime <= CyclerTouch.tapSeconds else { return }
        if let tap = lastTap, time - tap.time < CyclerTouch.doubleTapSeconds, (point - tap.at).length < CyclerTouch.doubleTapReach {
            lastTap = nil
            hands?.doubleTap(at: point)
        } else {
            lastTap = hands?.tap(at: point) == true ? (time, point) : nil
        }
    }

    /// No finger is down any more, whatever was said last (a locked phone sends no lift).
    func drop() {
        if mode == .grab { hands?.callOff() }
        fingers.removeAll(keepingCapacity: true)
        mode = .none
        pinch = nil
    }
}
