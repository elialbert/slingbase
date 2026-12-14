import SwiftUI

/// Translucent time controls at the trailing edge. Fades out when idle and
/// returns on touch (`wake`). Press-and-hold on rewind scrubs back.
/// The only number shown is the current speed.
struct TimeControlsView: View {
    @Bindable var model: TimeControlsModel

    var body: some View {
        VStack(spacing: 18) {
            // Not a Button: a touch-down/up hold. VoiceOver gets a one-shot jump instead.
            Image(systemName: "backward.end.fill")
                .font(.body).frame(width: 34, height: 34)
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
            VStack(spacing: 6) {
                button("plus", "Faster") { model.faster() }
                Text(model.speedLabel)
                    .font(.caption.monospacedDigit())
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
            Image(systemName: symbol).font(.body).frame(width: 34, height: 34)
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
