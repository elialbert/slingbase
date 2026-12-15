import SwiftUI

/// The small switch that shows every planet's and ship's coasting future path
/// at once (0010). Always available, at the bottom-leading corner; it fades
/// with the time controls. One icon, no text.
struct FuturesToggle: View {
    let isOn: Bool
    let time: TimeControlsModel
    let toggle: () -> Void

    var body: some View {
        Button {
            time.wake()
            toggle()
        } label: {
            Image(systemName: "point.topleft.down.curvedto.point.bottomright.up")
                .font(.footnote)
                .frame(width: TapTarget.minHit, height: TapTarget.minHit)
                .contentShape(Rectangle())
                .reportHitFrame("futures")
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white.opacity(isOn ? 1 : 0.55))
        .background(isOn ? AnyShapeStyle(.white.opacity(0.22)) : AnyShapeStyle(.ultraThinMaterial), in: Circle())
        .accessibilityLabel("Show all future paths")
        .accessibilityValue(isOn ? "On" : "Off")
        .accessibilityAddTraits(.isButton)
    }
}
