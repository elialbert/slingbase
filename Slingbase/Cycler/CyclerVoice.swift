import CyclerCore
import SlingCore
import SpriteKit
import UIKit

/// What VoiceOver finds in cycler: the pill's buttons while it is up, each
/// probe, station and ring, Tide, and the scene behind them. (Of two under a finger, the first
/// in the list is found.) The list is made again only when what is in it changes,
/// and an element stays the same one for as long as its probe is there.
@MainActor
final class CyclerVoice {
    private weak var scene: CyclerScene?
    private weak var view: SKView?
    private let tide: LiveElement, whole: LiveElement
    /// Every button there has been on the pill,
    private var buttons: [CyclerPill.Button: LiveElement] = [:]
    /// and those on it now, for `picked`.
    private var listed: [CyclerPill.Button] = []
    private var probes: [(id: BodyID, element: LiveElement)] = []
    private var stations: [(id: StationID, element: LiveElement)] = []
    private var rings: [(planet: BodyID, element: LiveElement)] = []
    private var picked: CyclerThing?, isListed = false
    /// The game's end has been asked for once, and is waiting to be asked for again, from and until then.
    private var asked: ClosedRange<ContinuousClock.Instant>?
    /// The time that goes on whatever the game's does, and while the phone sleeps. Tests have their own.
    var now: () -> ContinuousClock.Instant = { .now }

    init(_ scene: CyclerScene, in view: SKView) {
        self.scene = scene
        self.view = view
        tide = LiveElement(in: view)
        whole = LiveElement(in: view)

        tide.accessibilityLabel = scene.game.system.home.name
        tide.accessibilityHint = "Home. Picks it, to see and choose what it flings. Then double-tap and hold, pull back and let go to fling that the other way."
        tide.traits = { [weak scene] in scene?.game.picked?.thing == .tide ? [.button, .selected] : .button }
        tide.value = { [weak scene] in
            guard let game = scene?.game else { return nil }
            let ready = "\(game.state.slotsReady) of \(game.state.slots) probes ready"
            // (as on screen: a number only while its pill is up)
            return game.picked?.thing == .tide ? ready + ", taking in \(Int(showing: game.state.flow.rate)) a minute" : ready
        }
        tide.activate = { [weak scene] in
            scene?.onTouch?()
            scene?.game.pick(.tide)
        }
        tide.frame = { [weak self] in self?.box(round: self?.scene?.screenPoint(of: Cycler.tide), CyclerTouch.on * 0.7) ?? .null }

        whole.accessibilityLabel = "Cycler"
        whole.accessibilityHint = "A star, \(Self.count(scene.game.system.planets.count)) planets and belts of ore. Probes flung from Tide skim the belts and bring the ore home. "
            + "Drag to look around, pinch to zoom, double-tap a planet or a probe to follow it."
        whole.value = { [weak scene] in
            guard let n = scene?.game.state.probes.count(where: { !$0.isBuilder }) else { return nil }
            return n == 0 ? "No probes flying" : n == 1 ? "1 probe flying" : "\(n) probes flying"
        }
        whole.frame = { [weak view] in view?.bounds ?? .null }
    }

    /// VoiceOver is on what is in hand or its pill: the pick doesn't lapse under it.
    var isOnPick: Bool {
        guard let picked, UIAccessibility.isVoiceOverRunning else { return false }
        func isOn(_ element: LiveElement) -> Bool { element.accessibilityElementIsFocused() }
        return listed.contains { buttons[$0].map(isOn) == true } || probes.contains { .probe($0.id) == picked && isOn($0.element) }
            || stations.contains { .station($0.id) == picked && isOn($0.element) } || (picked == .tide && isOn(tide))
    }

    /// Called every frame.
    func update() {
        guard let scene, let view else { return }
        // (the game is ending: there is nothing to do to it)
        guard !scene.isEnding else {
            if isListed {
                isListed = false
                scene.accessibilityElements = []
                view.accessibilityElements = []
                UIAccessibility.post(notification: .layoutChanged, argument: nil)
            }
            return
        }
        let state = scene.game.state, thing = scene.game.picked?.thing, now = thing.map { CyclerPill.buttons(for: $0, in: state) } ?? []
        guard !isListed || thing != picked || now != listed || !state.probes.elementsEqual(probes, by: { $0.id == $1.id })
            || !state.stations.elementsEqual(stations, by: { $0.id == $1.id }) || !state.rings.elementsEqual(rings, by: { $0.planet == $1.planet }) else { return }
        isListed = true
        if thing != picked { asked = nil }
        picked = thing
        listed = now
        probes = state.probes.map { probe in (probe.id, probes.first { $0.id == probe.id }?.element ?? element(for: probe, in: view)) }
        stations = state.stations.map { station in
            // (a slot can be another station's later)
            let old = stations.first { $0.id == station.id }?.element, name = Self.name(station, among: state.stations)
            return (station.id, old?.accessibilityLabel == name ? old! : element(for: station, name, in: view))
        }
        rings = state.rings.map { ring in (ring.planet, rings.first { $0.planet == ring.planet }?.element ?? element(for: ring, in: view)) }
        // On the scene and not only the view: SpriteKit asks the scene, and left
        // to itself offers every sprite of every pool.
        let elements = now.map { button(for: $0, in: view) } + probes.map(\.element) + stations.map(\.element) + [tide] + rings.map(\.element) + [whole]
        scene.accessibilityElements = elements
        view.accessibilityElements = elements
        UIAccessibility.post(notification: .layoutChanged, argument: nil)
    }

    /// The element of one of the pill's buttons, saying what it does to what is in hand.
    private func button(for button: CyclerPill.Button, in view: SKView) -> LiveElement {
        let element = buttons[button] ?? LiveElement(in: view)
        buttons[button] = element
        // (what is held by touch acts at once here)
        element.activate = { [weak scene] in
            scene?.onTouch?()
            scene?.act(button)
        }
        element.frame = { [weak self] in self?.box(round: self?.scene?.pill.place(of: button), 24) ?? .null }
        element.accessibilityTraits = .button
        let isSeed = listed.contains(.unfold), isBuilder = picked?.probe.flatMap { scene?.game.state.probe($0) }?.isBuilder == true
        let name = isSeed ? "seed" : isBuilder ? "builder" : "probe"
        switch button {
        case .letGo:
            element.accessibilityLabel = "Let go"
            element.accessibilityHint = picked?.probe == nil ? "Puts this away." : "Stops steering the \(name). It flies on."
        case .retire:
            element.accessibilityLabel = isSeed || isBuilder ? "Call home" : "Retire"
            element.accessibilityHint = (isSeed || isBuilder ? "Calls the \(name) back to Tide, to be flung again." : "Gives the probe up for good, so that Tide can fling another.")
                + " By touch, hold the button."
        case .unfold:
            element.accessibilityLabel = "Unfold"
            element.accessibilityHint = "Hold to unfold the seed into a station"
            element.value = { [weak scene] in
                guard let game = scene?.game, let id = game.picked?.probe else { return nil }
                guard let track = game.track(for: id) else { return "Can't settle here" }
                guard let snap = track.snap, let planet = game.system.planet(snap.planet) else { return "Can settle here" }
                return "Settles \(snap.side == .ahead ? "ahead of" : "behind") \(planet.name)"
            }
        case .foldUp:
            element.accessibilityLabel = "Fold up"
            element.accessibilityHint = "Hold to fold the station up. Its seed comes back to Tide."
        case .dart:
            element.accessibilityLabel = "Probe"
            element.accessibilityHint = "Tide flings a probe next. Again, when a heavy one is due: heavy or light."
            element.value = { [weak scene] in
                guard let game = scene?.game else { return nil }
                return (game.load == .heavy ? "Heavy, " : "Light, ") + "\(max(0, game.probesReady)) ready"
            }
            element.traits = { [weak scene] in scene?.game.chosen == nil ? [.button, .selected] : .button }
        case let .seed(kind):
            element.accessibilityLabel = kind == .gate ? "Gate seed" : "Relay seed"
            element.accessibilityHint = kind == .gate ? "Tide flings it next. Unfolded, it is a gate that pushes whatever goes through it."
                : "Tide flings it next. Unfolded, it is a station that takes ore and recharges probes, far from home."
            element.value = { [weak scene] in scene.map { "\(max(0, $0.game.seedsReady(kind))) at home" } }
            element.traits = { [weak scene] in scene?.game.chosen == .seed(kind) ? [.button, .selected] : .button }
        case .builder:
            element.accessibilityLabel = "Builder"
            element.accessibilityHint = "Tide flings it next. The first planet it touches becomes the hub of a panel, that ore grows into a ring round the star."
            element.value = { [weak scene] in
                guard let game = scene?.game else { return nil }
                return game.isBuilderReady ? "At home" : game.state.builderBack != nil ? "On its way back" : "Away"
            }
            element.traits = { [weak scene] in scene?.game.chosen == .builder ? [.button, .selected] : .button }
        case .startOver:
            element.accessibilityLabel = "Start over"
            element.accessibilityHint = "Hold to end this game and begin in a new system"
            // (the one button here that asks first: by touch, the long hold does)
            element.value = { [weak self] in self?.isAsked == true ? Self.question : nil }
            element.activate = { [weak self] in self?.askToStartOver() }
        }
        return element
    }

    static let question = "Double-tap again to end this game"
    /// How long the question stands, and how soon it can be answered, s.
    private static let askedFor = Duration.seconds(10), atOnce = Duration.seconds(0.4)

    private var isAsked: Bool {
        guard let asked else { return false }
        return now() <= asked.upperBound
    }

    /// The app has left the screen, or the like: what was asked before that is forgotten.
    func interrupt() { asked = nil }

    private func askToStartOver() {
        guard let scene else { return }
        scene.onTouch?()
        let time = now()
        if isAsked {
            guard let asked, time >= asked.lowerBound else { return }
            self.asked = nil
            scene.act(.startOver)
        } else {
            asked = time.advanced(by: Self.atOnce)...time.advanced(by: Self.askedFor)
            scene.game.keepPick()
            scene.onWindDown?()
            UIAccessibility.post(notification: .announcement, argument: Self.question)
        }
    }

    private static func count(_ n: Int) -> String { [2: "two", 3: "three", 4: "four", 5: "five"][n] ?? "\(n)" }

    private static func name(_ station: Station, among all: [Station]) -> String {
        let alike = all.filter { $0.kind == station.kind }, name = station.kind == .gate ? "Sling gate" : "Relay station"
        guard alike.count > 1, let k = alike.firstIndex(where: { $0.id == station.id }) else { return name }
        return "\(name) \(k + 1)"
    }

    private func element(for station: Station, _ name: String, in view: SKView) -> LiveElement {
        let id = station.id, element = LiveElement(in: view)
        element.accessibilityLabel = name
        element.accessibilityHint = station.kind == .gate ? "Picks it. Then double-tap and hold, and pull back, to turn it to push the other way."
            : "Picks it. Probes that pass it hand over their ore and recharge."
        element.traits = { [weak scene] in scene?.game.picked?.thing == .station(id) ? [.button, .selected] : .button }
        element.value = { [weak scene] in scene?.game.state.station(id).map(Self.describe) }
        element.frame = { [weak self] in self?.box(round: self?.scene?.screenPoint(of: id), 24) ?? .null }
        element.activate = { [weak scene] in
            scene?.onTouch?()
            scene?.game.pick(.station(id))
        }
        return element
    }

    static func describe(_ station: Station) -> String {
        guard station.kind == .gate else { return "\(Int(showing: station.relayed)) sent home" }
        // (counterclockwise from ahead; most orbits go that way round, so left is in)
        let quarter = Int(showing: station.turn / (.pi / 2)), inward = station.orbit.meanMotion < 0 ? "out" : "in", outward = station.orbit.meanMotion < 0 ? "in" : "out"
        return "Pushes " + ["ahead", inward, "back", outward][((quarter % 4) + 4) % 4]
    }

    /// A ring is only looked at: where its hub is, and how much of it there is.
    private func element(for ring: Ring, in view: SKView) -> LiveElement {
        let id = ring.planet, element = LiveElement(in: view)
        element.accessibilityLabel = "\(scene?.game.system.planet(id)?.name ?? "A planet")'s ring"
        element.accessibilityHint = "Panel round the star, that takes ore and recharges probes. Ore brought home, anywhere, grows it."
        element.accessibilityTraits = .staticText
        element.value = { [weak scene] in scene?.game.state.rings[id].map(Self.describe) }
        element.frame = { [weak self] in self?.box(round: self?.scene?.screenPoint(of: id), 24) ?? .null }
        return element
    }

    static func describe(_ ring: Ring) -> String {
        // (not a hundred before it is)
        ring.isClosed ? "Closed" : "\(Int(showing: (100 * ring.built / ring.length).rounded(.down), in: 0...99)) percent"
    }

    private func element(for probe: Probe, in view: SKView) -> LiveElement {
        let id = probe.id, element = LiveElement(in: view)
        element.accessibilityLabel = switch probe.seed {
        case .gate: "Gate seed in flight"
        case .relay: "Relay seed in flight"
        case nil where probe.isBuilder: "Builder in flight"
        case nil: (probe.heavy ? "Heavy probe " : "Probe ") + String(id.rawValue - Cycler.firstProbe + 1)
        }
        element.accessibilityHint = (probe.isBuilder ? "Converts the first planet it touches. " : "") + "Picks it. Then double-tap and hold, and pull back, to bend its orbit the other way."
        element.traits = { [weak scene] in scene?.game.picked?.probe == id ? [.button, .selected] : .button }
        element.value = { [weak scene] in
            guard let state = scene?.game.state, let probe = state.probe(id) else { return nil }
            return Self.describe(probe, state.config)
        }
        element.frame = { [weak self] in self?.box(round: self?.scene?.screenPoint(of: id), 24) ?? .null }
        element.activate = { [weak scene] in
            scene?.onTouch?()     // (VoiceOver's touches don't reach the scene)
            scene?.game.pick(.probe(id))
        }
        return element
    }

    static func describe(_ probe: Probe, _ config: CyclerConfig) -> String {
        func percent(_ part: Double) -> String { "\(Int(showing: 100 * part, in: 0...100)) percent" }
        guard probe.isProbe else { return "fuel \(percent(probe.fuel / probe.tank(config)))" }
        var words = ["hold \(percent(probe.cargo / probe.hold(config)))", "fuel \(percent(probe.fuel / probe.tank(config)))",
                     "\(Int(showing: probe.brought)) brought home"]
        if probe.isAttuned(config) { words.append("attuned") }
        return words.joined(separator: ", ")
    }

    /// A box `reach` points either side of a place on the scene, in the view's coordinates.
    private func box(round place: Vec2?, _ reach: Double) -> CGRect {
        guard let place, let scene, let view else { return .null }
        let p = view.convert(CGPoint(place), from: scene)
        return CGRect(x: p.x - reach, y: p.y - reach, width: 2 * reach, height: 2 * reach)
    }
}

/// An element that is asked where it is and how it is doing, so it is right
/// however fast that changes.
final class LiveElement: UIAccessibilityElement {
    /// (not `accessibilityContainer`: SpriteKit makes itself that)
    private weak var view: UIView?

    init(in view: UIView) {
        self.view = view
        super.init(accessibilityContainer: view)
    }

    /// In the view's coordinates.
    var frame: () -> CGRect = { .null }
    var value: () -> String? = { nil }
    /// Nil: as last set.
    var traits: (() -> UIAccessibilityTraits)?
    /// Nil: a double tap goes to the scene as a touch.
    var activate: (() -> Void)?

    override var accessibilityFrame: CGRect {
        get {
            guard let view else { return .null }
            return UIAccessibility.convertToScreenCoordinates(frame(), in: view)
        }
        set {}
    }
    override var accessibilityValue: String? {
        get { value() }
        set {}
    }
    override var accessibilityTraits: UIAccessibilityTraits {
        get { traits?() ?? super.accessibilityTraits }
        set { super.accessibilityTraits = newValue }
    }
    override func accessibilityActivate() -> Bool {
        guard let activate else { return false }
        activate()
        return true
    }
}
