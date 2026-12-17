import AppKit
import ForceQuitHUDCore
import SwiftUI

/// Frosted macOS HUD surface backed by NSVisualEffectView.
struct VisualEffectBackground: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .hudWindow
    var blendingMode: NSVisualEffectView.BlendingMode = .behindWindow

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.state = .active
    }
}

/// Transparent drag surface for moving the expanded panel via its header bar.
struct WindowDragArea: NSViewRepresentable {
    let onMoveEnded: (CGPoint) -> Void

    func makeNSView(context: Context) -> DragHostView {
        let view = DragHostView()
        view.onMoveEnded = onMoveEnded
        return view
    }

    func updateNSView(_ nsView: DragHostView, context: Context) {
        nsView.onMoveEnded = onMoveEnded
    }

    final class DragHostView: NSView {
        var onMoveEnded: ((CGPoint) -> Void)?
        private var startMouseScreen: CGPoint?
        private var startWindowOrigin: CGPoint?

        override func mouseDown(with event: NSEvent) {
            startMouseScreen = NSEvent.mouseLocation
            startWindowOrigin = window?.frame.origin
        }

        override func mouseDragged(with event: NSEvent) {
            guard let window,
                  let startMouseScreen,
                  let startWindowOrigin else { return }

            let currentMouse = NSEvent.mouseLocation
            let proposed = CGPoint(
                x: startWindowOrigin.x + (currentMouse.x - startMouseScreen.x),
                y: startWindowOrigin.y + (currentMouse.y - startMouseScreen.y)
            )
            let visible = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? window.frame
            let clamped = PanelGeometry.clampOrigin(proposed, size: window.frame.size, within: visible)
            window.setFrameOrigin(clamped)
        }

        override func mouseUp(with event: NSEvent) {
            if let origin = window?.frame.origin {
                onMoveEnded?(origin)
            }
            startMouseScreen = nil
            startWindowOrigin = nil
        }
    }
}

/// Interactive overlay for the collapsed floating ball: distinguishes tap vs drag cleanly,
/// tracks hover state, and presents a native right-click menu.
struct FloatingBallInteractiveOverlay: NSViewRepresentable {
    @Binding var isHovered: Bool
    @Binding var isPressed: Bool
    let onTap: () -> Void
    let onMoveEnded: (CGPoint) -> Void
    let contextMenuProvider: () -> NSMenu

    func makeCoordinator() -> Coordinator {
        Coordinator(isHovered: $isHovered, isPressed: $isPressed)
    }

    func makeNSView(context: Context) -> BallInteractiveNSView {
        let view = BallInteractiveNSView()
        updateCallbacks(view, coordinator: context.coordinator)
        return view
    }

    func updateNSView(_ nsView: BallInteractiveNSView, context: Context) {
        context.coordinator.isHovered = $isHovered
        context.coordinator.isPressed = $isPressed
        updateCallbacks(nsView, coordinator: context.coordinator)
    }

    private func updateCallbacks(_ view: BallInteractiveNSView, coordinator: Coordinator) {
        view.onHoverChanged = { [weak coordinator] hovering in
            Task { @MainActor in
                guard let coordinator else { return }
                if coordinator.isHovered.wrappedValue != hovering {
                    coordinator.isHovered.wrappedValue = hovering
                }
            }
        }
        view.onPressChanged = { [weak coordinator] pressed in
            guard let coordinator, coordinator.isPressed.wrappedValue != pressed else { return }
            // Immediate feedback on mouse-down, before the tap is recognised on mouse-up.
            withAnimation(.spring(duration: 0.16, bounce: 0.2)) {
                coordinator.isPressed.wrappedValue = pressed
            }
        }
        view.onTap = onTap
        view.onMoveEnded = onMoveEnded
        view.contextMenuProvider = contextMenuProvider
    }

    @MainActor
    final class Coordinator {
        var isHovered: Binding<Bool>
        var isPressed: Binding<Bool>
        init(isHovered: Binding<Bool>, isPressed: Binding<Bool>) {
            self.isHovered = isHovered
            self.isPressed = isPressed
        }
    }

    final class BallInteractiveNSView: NSView {
        var onHoverChanged: ((Bool) -> Void)?
        var onPressChanged: (@MainActor (Bool) -> Void)?
        var onTap: (() -> Void)?
        var onMoveEnded: ((CGPoint) -> Void)?
        var contextMenuProvider: (() -> NSMenu)?

        private var startMouseScreen: CGPoint?
        private var startWindowOrigin: CGPoint?
        private var didDrag = false
        private var trackingArea: NSTrackingArea?

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let trackingArea {
                removeTrackingArea(trackingArea)
            }
            let area = NSTrackingArea(
                rect: bounds,
                options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                owner: self,
                userInfo: nil
            )
            addTrackingArea(area)
            trackingArea = area
        }

        override func mouseEntered(with event: NSEvent) {
            onHoverChanged?(true)
        }

        override func mouseExited(with event: NSEvent) {
            onHoverChanged?(false)
        }

        override func mouseDown(with event: NSEvent) {
            startMouseScreen = NSEvent.mouseLocation
            startWindowOrigin = window?.frame.origin
            didDrag = false
            onPressChanged?(true)
        }

        override func mouseDragged(with event: NSEvent) {
            guard let window,
                  let startMouseScreen,
                  let startWindowOrigin else { return }

            let currentMouse = NSEvent.mouseLocation
            let dx = currentMouse.x - startMouseScreen.x
            let dy = currentMouse.y - startMouseScreen.y

            if !didDrag && hypot(dx, dy) > 3.5 {
                didDrag = true
                onPressChanged?(false)
            }
            guard didDrag else { return }

            let proposed = CGPoint(
                x: startWindowOrigin.x + dx,
                y: startWindowOrigin.y + dy
            )
            let visible = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? window.frame
            let clamped = PanelGeometry.clampOrigin(proposed, size: window.frame.size, within: visible)
            window.setFrameOrigin(clamped)
        }

        override func mouseUp(with event: NSEvent) {
            onPressChanged?(false)
            if didDrag {
                if let origin = window?.frame.origin {
                    onMoveEnded?(origin)
                }
            } else {
                onTap?()
            }
            startMouseScreen = nil
            startWindowOrigin = nil
            didDrag = false
        }

        override func menu(for event: NSEvent) -> NSMenu? {
            contextMenuProvider?()
        }
    }
}
