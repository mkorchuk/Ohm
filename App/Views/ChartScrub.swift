import SwiftUI
#if os(iOS)
import UIKit
#endif

extension View {
    /// Reports a finger (or mouse) sliding along a chart, in this view's own coordinates.
    ///
    /// On iOS the drag only starts when it begins mostly sideways, so a vertical swipe that
    /// starts on the chart still scrolls the page (and pull-to-refresh still works).
    func chartScrub(onChanged: @escaping (CGPoint) -> Void, onEnded: @escaping () -> Void) -> some View {
        #if os(iOS)
        gesture(HorizontalPanGesture(onChanged: onChanged, onEnded: onEnded))
        #else
        gesture(
            DragGesture(minimumDistance: 2)
                .onChanged { onChanged($0.location) }
                .onEnded { _ in onEnded() }
        )
        #endif
    }
}

#if os(iOS)
/// A pan that refuses to begin unless it starts horizontally, leaving vertical swipes to the scroll view.
private struct HorizontalPanGesture: UIGestureRecognizerRepresentable {
    let onChanged: (CGPoint) -> Void
    let onEnded: () -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        return pan
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        switch recognizer.state {
        case .began, .changed: onChanged(context.converter.localLocation)
        case .ended, .cancelled, .failed: onEnded()
        default: break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
            let velocity = pan.velocity(in: pan.view)
            return abs(velocity.x) > abs(velocity.y)
        }
    }
}
#endif
