import CyclerCore
import SlingCore
import SpriteKit
import UIKit

/// What VoiceOver finds in cycler: the pill's buttons while it is up, each
/// probe, Tide, and the scene behind them. (Of two under a finger, the first
/// in the list is found.) The list is made again only when what is in it changes,
/// and an element stays the same one for as long as its probe is there.
@MainActor
final class CyclerVoice {
    private weak var scene: CyclerScene?
    private weak var view: SKView?
    private let tide: LiveElement, whole: LiveElement
    private let buttons: [LiveElement]
    private var probes: [(id: BodyID, element: LiveElement)] = []
    private var isPicked = false, isListed = false

    init(_ scene: CyclerScene, in view: SKView) {
        self.scene = scene
        self.view = view
        tide = LiveElement(in: view)
        whole = LiveElement(in: view)
        buttons = CyclerPill.Button.allCases.map { _ in LiveElement(in: view) }

        tide.accessibilityLabel = "Tide"
        tide.accessibilityHint = "Home. Double-tap and hold, then pull back and let go to fling a probe the other way."
        tide.accessibilityTraits = .button
        tide.value = { [weak scene] in
            guard let state = scene?.game.state else { return nil }
            return "\(state.slotsReady) of \(state.slots) probes ready"
        }
        tide.frame = { [weak self] in self?.box(round: self?.scene?.screenPoint(of: Cycler.tide), CyclerTouch.on * 0.7) ?? .null }

        whole.accessibilityLabel = "Cycler"
        whole.accessibilityHint = "A star, three planets and belts of ore. Probes flung from Tide skim the belts and bring the ore home. "
            + "Drag to look around, pinch to zoom, double-tap a planet or a probe to follow it."
        whole.value = { [weak scene] in
            guard let n = scene?.game.state.probes.count else { return nil }
            return n == 0 ? "No probes flying" : n == 1 ? "1 probe flying" : "\(n) probes flying"
        }
        whole.frame = { [weak view] in view?.bounds ?? .null }

        for (button, element) in zip(CyclerPill.Button.allCases, buttons) {
            element.accessibilityTraits = .button
            element.frame = { [weak self] in self?.box(round: self?.scene?.pill.place(of: button), 26) ?? .null }
            switch button {
            case .letGo:
                element.accessibilityLabel = "Let go"
                element.accessibilityHint = "Stops steering the probe. It flies on."
                element.activate = { [weak scene] in
                    scene?.onTouch?()     // (VoiceOver's touches don't reach the scene)
                    scene?.game.unpick()
                }
            case .retire:
                element.accessibilityLabel = "Retire"
                element.accessibilityHint = "Gives the probe up for good, so that Tide can fling another. By touch, hold the button."
                element.activate = { [weak scene] in
                    scene?.onTouch?()
                    guard let game = scene?.game, let id = game.picked?.id else { return }
                    game.retire(id)
                }
            }
        }
    }

    /// VoiceOver is on the probe in hand or its pill: the pick doesn't lapse under it.
    var isOnPick: Bool {
        guard isPicked, UIAccessibility.isVoiceOverRunning else { return false }
        return buttons.contains { $0.accessibilityElementIsFocused() }
            || probes.contains { $0.id == scene?.game.picked?.id && $0.element.accessibilityElementIsFocused() }
    }

    /// Called every frame.
    func update() {
        guard let scene, let view else { return }
        let flying = scene.game.state.probes, picked = scene.game.picked != nil
        guard !isListed || picked != isPicked || !flying.elementsEqual(probes, by: { $0.id == $1.id }) else { return }
        isListed = true
        isPicked = picked
        probes = flying.map { probe in (probe.id, probes.first { $0.id == probe.id }?.element ?? element(for: probe, in: view)) }
        // On the scene and not only the view: SpriteKit asks the scene, and left
        // to itself offers every sprite of every pool.
        let elements = (picked ? buttons : []) + probes.map(\.element) + [tide, whole]
        scene.accessibilityElements = elements
        view.accessibilityElements = elements
        UIAccessibility.post(notification: .layoutChanged, argument: nil)
    }

    private func element(for probe: Probe, in view: SKView) -> LiveElement {
        let id = probe.id, element = LiveElement(in: view)
        element.accessibilityLabel = (probe.heavy ? "Heavy probe " : "Probe ") + String(id.rawValue - Cycler.firstProbe + 1)
        element.accessibilityHint = "Picks it. Then double-tap and hold, and pull back, to bend its orbit the other way."
        element.traits = { [weak scene] in scene?.game.picked?.id == id ? [.button, .selected] : .button }
        element.value = { [weak scene] in
            guard let state = scene?.game.state, let probe = state.probe(id) else { return nil }
            return Self.describe(probe, state.config)
        }
        element.frame = { [weak self] in self?.box(round: self?.scene?.screenPoint(of: id), 24) ?? .null }
        element.activate = { [weak scene] in
            scene?.onTouch?()
            scene?.game.pick(id)
        }
        return element
    }

    static func describe(_ probe: Probe, _ config: CyclerConfig) -> String {
        func percent(_ part: Double) -> String { "\(Int((100 * max(0, min(1, part))).rounded())) percent" }
        var words = ["hold \(percent(probe.cargo / probe.hold(config)))", "fuel \(percent(probe.fuel / probe.tank(config)))",
                     "\(Int(probe.brought.rounded())) brought home"]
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
