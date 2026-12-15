import SwiftUI

/// Translucent time controls at the trailing edge. Fades out when idle and
/// returns on touch (`wake`). Press-and-hold on rewind scrubs back.
/// The only number shown is the current speed.
/// Hit-area geometry for the time controls (and the thrust toggle). Glyphs stay
/// small; every control's tappable frame is at least `minHit` square (Apple HIG).
enum TapTarget {
    /// Minimum hit edge, pt.
    static let minHit: CGFloat = 44
    /// Gap between stacked controls' hit frames, pt. Keeps speed −/+ apart.
    static let spacing: CGFloat = 4
    /// Controls top to bottom: rewind, undo, pause, faster, minus.
    static let timeControlCount = 5
    /// Height of the speed readout between faster and slower, pt.
    static let speedLabelHeight: CGFloat = 20

    /// Hit frames of the time controls in the stack's local space, top to bottom
    /// (rewind, undo, pause, faster, slower). The speed label sits between the last two.
    static func timeControlFrames() -> [CGRect] {
        var y: CGFloat = 0
        var frames: [CGRect] = []
        for i in 0..<timeControlCount {
            frames.append(CGRect(x: 0, y: y, width: minHit, height: minHit))
            y += minHit + spacing
            if i == 3 { y += speedLabelHeight + spacing }
        }
        return frames
    }
}

struct TimeControlsView: View {
    @Bindable var model: TimeControlsModel

    var body: some View {
        VStack(spacing: TapTarget.spacing) {
            // Not a Button: a touch-down/up hold. VoiceOver gets a one-shot jump instead.
            Image(systemName: "backward.end.fill")
                .font(.body).frame(width: TapTarget.minHit, height: TapTarget.minHit)
                .foregroundStyle(.white.opacity(0.85))
                .contentShape(Rectangle())
                .modifier(HoldGesture(onBegin: model.beginRewind, onEnd: model.interrupt))
                .accessibilityElement()
                .accessibilityLabel("Rewind")
                .accessibilityHint("Hold to scrub back. Double-tap to jump back \(Int(TimeControlsModel.jumpBackSeconds)) seconds.")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { model.jumpBack() }
            button("arrow.uturn.backward", "Undo last impulse") { model.undo() }
                .disabled(!model.canUndo)
            button(model.isPaused ? "play.fill" : "pause.fill", model.isPaused ? "Resume" : "Pause") {
                model.togglePause()
            }
            VStack(spacing: TapTarget.spacing) {
                button("plus", "Faster") { model.faster() }
                Text(model.speedLabel)
                    .font(.caption.monospacedDigit())
                    .frame(height: TapTarget.speedLabelHeight)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Speed \(model.speedLabel)")
                button("minus", "Slower") { model.slower() }
            }
        }
        .padding(10)
        .background(.ultraThinMaterial, in: Capsule())
        .opacity(model.controlsVisible ? 1 : 0)
        .animation(.easeInOut(duration: 0.3), value: model.controlsVisible)
        .allowsHitTesting(model.controlsVisible)
        .padding(.trailing, 8)
    }

    private func button(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: { model.wake(); action() }) {
            Image(systemName: symbol).font(.body)
                .frame(width: TapTarget.minHit, height: TapTarget.minHit)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white.opacity(0.85))
        .accessibilityLabel(label)
    }
}

/// Reports press (begin) and release (end) of a touch on the view.
private struct HoldGesture: ViewModifier {
    let onBegin: () -> Void
    let onEnd: () -> Void
    @GestureState private var down = false

    func body(content: Content) -> some View {
        content.simultaneousGesture(
            DragGesture(minimumDistance: 0)
                .updating($down) { _, state, _ in state = true }
        )
        // `down` resets on end *and* on cancellation, unlike `.onEnded`.
        .onChange(of: down) { _, isDown in isDown ? onBegin() : onEnd() }
    }
}
