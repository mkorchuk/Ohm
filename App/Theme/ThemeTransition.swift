import QuartzCore
import SwiftUI

/// Theme switch with a circular reveal: freeze the current look in a snapshot laid over
/// the window, apply the new theme underneath, then grow a hole in the snapshot from
/// `origin` until the new theme fills the window. With Reduce Motion it crossfades instead.
///
/// The snapshot sits on the window itself, so it also covers sheets (e.g. Settings).
enum ThemeTransition {
    static let duration: CFTimeInterval = 0.75
    /// Slow start, quick middle, soft landing.
    static let timing = CAMediaTimingFunction(controlPoints: 0.7, 0, 0.25, 1)

    static func run(from origin: CGPoint?, reduceMotion: Bool, change: @escaping () -> Void) {
        #if os(iOS)
        guard let window = keyWindow(), let snapshot = window.snapshotView(afterScreenUpdates: false) else {
            change()
            return
        }
        snapshot.frame = window.bounds
        snapshot.isUserInteractionEnabled = false
        window.addSubview(snapshot)
        change()

        if reduceMotion {
            UIView.animate(withDuration: 0.3, animations: { snapshot.alpha = 0 }) { _ in snapshot.removeFromSuperview() }
            return
        }
        let center = origin ?? CGPoint(x: window.bounds.maxX - 44, y: window.safeAreaInsets.top + 22)
        reveal(layer: snapshot.layer, bounds: window.bounds, center: center) { snapshot.removeFromSuperview() }

        #elseif os(macOS)
        guard let window = NSApp.keyWindow, let content = window.contentView,
              let rep = content.bitmapImageRepForCachingDisplay(in: content.bounds) else {
            change()
            return
        }
        content.cacheDisplay(in: content.bounds, to: rep)
        let image = NSImage(size: content.bounds.size)
        image.addRepresentation(rep)
        let overlay = NSImageView(frame: content.bounds)
        overlay.image = image
        overlay.imageScaling = .scaleAxesIndependently
        overlay.wantsLayer = true
        content.addSubview(overlay)
        change()

        guard let layer = overlay.layer else { overlay.removeFromSuperview(); return }
        if reduceMotion {
            NSAnimationContext.runAnimationGroup { $0.duration = 0.3; overlay.animator().alphaValue = 0 } completionHandler: {
                MainActor.assumeIsolated { overlay.removeFromSuperview() }
            }
            return
        }
        // SwiftUI gives top-left coordinates; AppKit layers here are bottom-left.
        var center = origin ?? CGPoint(x: content.bounds.maxX - 44, y: 44)
        if !content.isFlipped { center.y = content.bounds.height - center.y }
        reveal(layer: layer, bounds: content.bounds, center: center) { overlay.removeFromSuperview() }
        #else
        change()
        #endif
    }

    /// Masks `layer` with "everything except a circle" and grows the circle to cover `bounds`.
    private static func reveal(layer: CALayer, bounds: CGRect, center: CGPoint, completion: @escaping () -> Void) {
        let corners = [
            CGPoint(x: bounds.minX, y: bounds.minY), CGPoint(x: bounds.maxX, y: bounds.minY),
            CGPoint(x: bounds.minX, y: bounds.maxY), CGPoint(x: bounds.maxX, y: bounds.maxY),
        ]
        let endRadius = corners.map { hypot($0.x - center.x, $0.y - center.y) }.max() ?? 1000

        let mask = CAShapeLayer()
        mask.frame = bounds
        mask.fillRule = .evenOdd
        let start = holePath(in: bounds, center: center, radius: 0.5)
        let end = holePath(in: bounds, center: center, radius: endRadius)
        mask.path = end
        layer.mask = mask

        CATransaction.begin()
        CATransaction.setCompletionBlock(completion)
        let animation = CABasicAnimation(keyPath: "path")
        animation.fromValue = start
        animation.toValue = end
        animation.duration = duration
        animation.timingFunction = timing
        mask.add(animation, forKey: "reveal")
        CATransaction.commit()
    }

    private static func holePath(in bounds: CGRect, center: CGPoint, radius: CGFloat) -> CGPath {
        let path = CGMutablePath()
        path.addRect(bounds)
        path.addEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        return path
    }

    #if os(iOS)
    private static func keyWindow() -> UIWindow? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)
    }
    #endif
}
