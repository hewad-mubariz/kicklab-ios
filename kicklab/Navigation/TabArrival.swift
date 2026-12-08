import SwiftUI

/// A tab slides a short way in from the side it was picked from, so switching reads as movement
/// instead of a cut. Reduce Motion keeps only the fade.
struct TabArrival: ViewModifier {
    let isSelected: Bool
    /// 1 when the new tab sits to the right of the old one, -1 when it sits to the left.
    let direction: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Frame {
        var x: CGFloat = 0
        var opacity: Double = 1
    }

    func body(content: Content) -> some View {
        let shift: CGFloat = isSelected && !reduceMotion ? direction * 36 : 0
        let fadeFrom: Double = isSelected ? 0.15 : 1
        content.keyframeAnimator(initialValue: Frame(), trigger: isSelected) { content, frame in
            content.offset(x: frame.x).opacity(frame.opacity)
        } keyframes: { _ in
            KeyframeTrack(\.x) {
                MoveKeyframe(shift)
                SpringKeyframe(0, duration: 0.4, spring: .smooth(duration: 0.4))
            }
            KeyframeTrack(\.opacity) {
                MoveKeyframe(fadeFrom)
                CubicKeyframe(1, duration: 0.22)
            }
        }
    }
}

extension View {
    func tabArrival(_ isSelected: Bool, from direction: CGFloat) -> some View {
        modifier(TabArrival(isSelected: isSelected, direction: direction))
    }
}
