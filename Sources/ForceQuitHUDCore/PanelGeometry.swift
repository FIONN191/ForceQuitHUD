import CoreGraphics
import Foundation

/// Pure geometry helpers for positioning and resizing the floating HUD panel and collapsed ball.
public enum PanelGeometry {
    public static let expandedSize = CGSize(width: 310, height: 390)
    public static let collapsedSize = CGSize(width: 48, height: 48)
    public static let screenMargin: CGFloat = 12

    /// Default origin placed in the top-right corner of the visible screen frame.
    public static func defaultOrigin(in visibleFrame: CGRect, for size: CGSize) -> CGPoint {
        let x = visibleFrame.maxX - size.width - 18
        let y = visibleFrame.maxY - size.height - 18
        return clampOrigin(CGPoint(x: x, y: y), size: size, within: visibleFrame)
    }

    /// Clamps a window origin so the full window stays inside `visibleFrame` with `margin` padding.
    public static func clampOrigin(
        _ origin: CGPoint,
        size: CGSize,
        within visibleFrame: CGRect,
        margin: CGFloat = screenMargin
    ) -> CGPoint {
        let minX = visibleFrame.minX + margin
        let maxX = max(minX, visibleFrame.maxX - size.width - margin)
        let minY = visibleFrame.minY + margin
        let maxY = max(minY, visibleFrame.maxY - size.height - margin)

        let clampedX = min(max(origin.x, minX), maxX)
        let clampedY = min(max(origin.y, minY), maxY)
        return CGPoint(x: clampedX, y: clampedY)
    }

    /// Computes a new frame when switching between collapsed ball and expanded panel.
    /// Anchors to the nearest horizontal/vertical edge relative to the current frame so
    /// expanding near the right or bottom edge does not push the panel off-screen.
    public static func transitionedFrame(
        from currentFrame: CGRect,
        to targetSize: CGSize,
        within visibleFrame: CGRect,
        margin: CGFloat = screenMargin
    ) -> CGRect {
        let anchorRight = currentFrame.midX >= visibleFrame.midX
        let anchorTop = currentFrame.midY >= visibleFrame.midY

        let x = anchorRight
            ? currentFrame.maxX - targetSize.width
            : currentFrame.minX
        let y = anchorTop
            ? currentFrame.maxY - targetSize.height
            : currentFrame.minY

        let clamped = clampOrigin(CGPoint(x: x, y: y), size: targetSize, within: visibleFrame, margin: margin)
        return CGRect(origin: clamped, size: targetSize)
    }

    /// Geometry for morphing between the ball and the panel inside one window.
    /// The window covers `bounds` for the whole animation, and both shapes are pinned to the
    /// corner of `bounds` the ball touches, so resizing the window never moves what is on screen.
    public struct MorphPlan: Equatable, Sendable {
        public var bounds: CGRect
        public var anchorRight: Bool
        public var anchorTop: Bool
        /// Distance of each shape's anchored corner from the anchored corner of `bounds`.
        public var ballInset: CGSize
        public var panelInset: CGSize
    }

    public static func morphPlan(ball: CGRect, panel: CGRect) -> MorphPlan {
        let bounds = ball.union(panel)
        let anchorRight = (bounds.maxX - ball.maxX) <= (ball.minX - bounds.minX)
        let anchorTop = (bounds.maxY - ball.maxY) <= (ball.minY - bounds.minY)

        func inset(of rect: CGRect) -> CGSize {
            CGSize(
                width: anchorRight ? bounds.maxX - rect.maxX : rect.minX - bounds.minX,
                height: anchorTop ? bounds.maxY - rect.maxY : rect.minY - bounds.minY
            )
        }

        return MorphPlan(
            bounds: bounds,
            anchorRight: anchorRight,
            anchorTop: anchorTop,
            ballInset: inset(of: ball),
            panelInset: inset(of: panel)
        )
    }

    /// Screen frame of a shape of `size` placed at `inset` from the anchored corner of `bounds`.
    public static func frame(
        size: CGSize,
        inset: CGSize,
        anchorRight: Bool,
        anchorTop: Bool,
        in bounds: CGRect
    ) -> CGRect {
        let x = anchorRight ? bounds.maxX - inset.width - size.width : bounds.minX + inset.width
        let y = anchorTop ? bounds.maxY - inset.height - size.height : bounds.minY + inset.height
        return CGRect(x: x, y: y, width: size.width, height: size.height)
    }

    /// Frame for the collapsed ball when folding the expanded panel back.
    /// Returns the ball to where it sat before expanding; if the expanded panel was moved
    /// in the meantime, the ball follows by the same offset.
    public static func restoredCollapsedFrame(
        ballOrigin: CGPoint,
        expandedOriginAtOpen: CGPoint,
        currentExpandedOrigin: CGPoint,
        size: CGSize = collapsedSize,
        within visibleFrame: CGRect,
        margin: CGFloat = screenMargin
    ) -> CGRect {
        let target = CGPoint(
            x: ballOrigin.x + (currentExpandedOrigin.x - expandedOriginAtOpen.x),
            y: ballOrigin.y + (currentExpandedOrigin.y - expandedOriginAtOpen.y)
        )
        let clamped = clampOrigin(target, size: size, within: visibleFrame, margin: margin)
        return CGRect(origin: clamped, size: size)
    }
}
