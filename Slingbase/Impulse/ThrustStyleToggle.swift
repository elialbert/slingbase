import SwiftUI

/// The small switch between the two thrust gestures (direct / slingshot).
/// Shown only while a ship is selected, at the bottom-leading corner, and it
/// fades with the time controls. One icon, no text: the icon shows which way
/// the thrust goes relative to the drag.
struct ThrustStyleToggle: View {
    @Bindable var impulse: ImpulseController
    let time: TimeControlsModel

    var body: some View {
        Button {
            time.wake()
            impulse.style = impulse.style.toggled
        } label: {
            Image(systemName: impulse.style == .direct ? "arrow.up.right" : "arrow.down.left.and.arrow.up.right")
                .font(.footnote)
                .frame(width: TapTarget.minHit, height: TapTarget.minHit)
                .contentShape(Rectangle())
                .reportHitFrame("thrust")
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white.opacity(0.75))
        .background(.ultraThinMaterial, in: Circle())
        .accessibilityLabel("Thrust gesture")
        .accessibilityValue(impulse.style.label)
        .accessibilityHint(impulse.style == .direct
            ? "Drag from the ship in the direction to thrust. Double-tap for slingshot."
            : "Pull back from the ship; it thrusts the opposite way. Double-tap for direct.")
    }
}
