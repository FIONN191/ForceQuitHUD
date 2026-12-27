import AppKit
import ForceQuitHUDCore
import SwiftUI

private final class LaunchpadPanel: NSPanel {
    init(contentRect: CGRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        level = .statusBar + 1
        isFloatingPanel = true
        hidesOnDeactivate = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovable = true
        isMovableByWindowBackground = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

@MainActor
final class LaunchpadController: ObservableObject {
    @Published var isVisible = false
    @Published var isFullScreen: Bool
    @Published var searchText = ""
    @Published var selectedCategory: AppCategory?
    @Published var currentPage = 0
    @Published var interactiveDragOffset: CGFloat = 0
    @Published private(set) var focusToken = 0

    var pageCountProvider: () -> Int = { 0 }

    private let launcher: AppLauncher
    private let monitor: AppMonitor
    private let defaults = UserDefaults.standard
    private var panel: LaunchpadPanel?
    private var keyMonitor: Any?
    private var scrollMonitor: Any?
    private var outsideClickMonitor: Any?
    private var trackpadDragOffset: CGFloat = 0
    private var scrollAxisLocked: Axis?
    private var lastWheelPageInstant: ContinuousClock.Instant?
    private var transitionGeneration = 0

    private enum Axis { case horizontal, vertical }
    private static let fullScreenKey = "ForceQuitHUD.launchpadFullScreen"

    init(launcher: AppLauncher, monitor: AppMonitor) {
        self.launcher = launcher
        self.monitor = monitor
        self.isFullScreen = defaults.bool(forKey: Self.fullScreenKey) // defaults to windowed mode
    }

    func toggle() {
        if isVisible {
            hide(deactivateApp: true)
        } else {
            show()
        }
    }

    func show() {
        transitionGeneration &+= 1
        let gen = transitionGeneration

        launcher.refreshIfNeeded()
        monitor.refresh()

        let screen = activeScreen()
        let frame = targetFrame(for: screen, fullScreen: isFullScreen)

        let window = ensurePanel(frame: frame)
        applyWindowChrome(window, fullScreen: isFullScreen)

        if !window.isVisible {
            window.setFrame(frame, display: false)
            window.alphaValue = 0
        } else if window.frame != frame {
            window.setFrame(frame, display: false)
        }

        searchText = ""
        currentPage = 0
        interactiveDragOffset = 0
        isVisible = true
        focusToken &+= 1

        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        installEventMonitors()

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.14
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            window.animator().alphaValue = 1.0
        } completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.transitionGeneration == gen else { return }
                window.alphaValue = 1.0
            }
        }
    }

    func toggleFullScreen() {
        isFullScreen.toggle()
        defaults.set(isFullScreen, forKey: Self.fullScreenKey)

        guard let panel else { return }
        transitionGeneration &+= 1
        let gen = transitionGeneration
        let target = targetFrame(for: panel.screen ?? activeScreen(), fullScreen: isFullScreen)

        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.08
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0.0
        }, completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.transitionGeneration == gen else { return }
                self.interactiveDragOffset = 0
                self.applyWindowChrome(panel, fullScreen: self.isFullScreen)
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                panel.setFrame(target, display: true, animate: false)
                CATransaction.commit()
                self.focusToken &+= 1

                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.13
                    ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    panel.animator().alphaValue = 1.0
                }
            }
        })
    }

    func hide(deactivateApp: Bool = false) {
        guard isVisible || panel?.isVisible == true else { return }
        transitionGeneration &+= 1
        let gen = transitionGeneration

        removeEventMonitors()
        interactiveDragOffset = 0
        isVisible = false

        guard let panel else {
            if deactivateApp { NSApp.deactivate() }
            return
        }

        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.10
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0.0
        }, completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.transitionGeneration == gen, !self.isVisible else { return }
                panel.orderOut(nil)
                panel.alphaValue = 1.0
                if deactivateApp {
                    NSApp.deactivate()
                }
            }
        })
    }

    func nextPage() {
        let count = pageCountProvider()
        guard count > 1, currentPage < count - 1 else {
            interactiveDragOffset = 0
            return
        }
        interactiveDragOffset = 0
        currentPage += 1
    }

    func previousPage() {
        guard currentPage > 0 else {
            interactiveDragOffset = 0
            return
        }
        interactiveDragOffset = 0
        currentPage -= 1
    }

    private func activeScreen() -> NSScreen {
        let mouseLocation = NSEvent.mouseLocation
        return NSScreen.screens.first(where: { $0.frame.contains(mouseLocation) })
            ?? NSScreen.main
            ?? NSScreen.screens[0]
    }

    private func targetFrame(for screen: NSScreen, fullScreen: Bool) -> CGRect {
        if fullScreen {
            return screen.frame
        }
        let visible = screen.visibleFrame
        // Tall enough so all 5 rows + 2-line titles fit cleanly with comfortable bottom breathing room.
        let width = min(max(820, visible.width - 140), 1040)
        let height = min(max(660, visible.height - 84), 720)
        let clampedW = min(width, visible.width - 24)
        let clampedH = min(height, visible.height - 24)
        let x = visible.midX - clampedW / 2
        let y = visible.midY - clampedH / 2
        return CGRect(x: round(x), y: round(y), width: round(clampedW), height: round(clampedH))
    }

    private func applyWindowChrome(_ window: LaunchpadPanel, fullScreen: Bool) {
        window.hasShadow = !fullScreen
        window.isMovable = !fullScreen
        window.isMovableByWindowBackground = !fullScreen
        if !fullScreen {
            window.invalidateShadow()
        }
    }

    private func ensurePanel(frame: CGRect) -> LaunchpadPanel {
        if let panel {
            return panel
        }
        let window = LaunchpadPanel(contentRect: frame)
        let rootView = LaunchpadView(launchpad: self, launcher: launcher, monitor: monitor)
        let hostingView = NSHostingView(rootView: rootView)
        hostingView.sizingOptions = []
        hostingView.autoresizingMask = [.width, .height]
        hostingView.frame = CGRect(origin: .zero, size: frame.size)
        window.contentView = hostingView
        self.panel = window
        return window
    }

    private func installEventMonitors() {
        removeEventMonitors()
        trackpadDragOffset = 0
        scrollAxisLocked = nil

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.isVisible else { return event }
            switch event.keyCode {
            case 53: // Escape
                if !self.searchText.isEmpty {
                    self.searchText = ""
                } else {
                    self.hide(deactivateApp: true)
                }
                return nil
            case 123: // Left arrow
                if self.searchText.isEmpty {
                    self.previousPage()
                    return nil
                }
                return event
            case 124: // Right arrow
                if self.searchText.isEmpty {
                    self.nextPage()
                    return nil
                }
                return event
            default:
                return event
            }
        }

        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            guard let self, self.isVisible else { return event }
            let count = self.pageCountProvider()
            guard count > 1 else { return event }

            // Trackpad two-finger gesture: 1:1 follow during drag, snap smoothly on release.
            if event.hasPreciseScrollingDeltas && event.momentumPhase == [] {
                if event.phase == .began {
                    self.trackpadDragOffset = 0
                    self.scrollAxisLocked = nil
                    return event
                }
                if event.phase == .changed {
                    let dx = event.scrollingDeltaX
                    let dy = event.scrollingDeltaY
                    if self.scrollAxisLocked == nil {
                        self.scrollAxisLocked = abs(dx) >= abs(dy) ? .horizontal : .vertical
                    }

                    let delta = (self.scrollAxisLocked == .horizontal) ? dx : dy
                    self.trackpadDragOffset += delta * 1.35

                    let atStart = self.currentPage == 0 && self.trackpadDragOffset > 0
                    let atEnd = self.currentPage == count - 1 && self.trackpadDragOffset < 0
                    let dampened = (atStart || atEnd) ? self.trackpadDragOffset * 0.25 : self.trackpadDragOffset
                    self.interactiveDragOffset = dampened
                    return nil
                }
                if event.phase == .ended || event.phase == .cancelled {
                    let offset = self.trackpadDragOffset
                    self.trackpadDragOffset = 0
                    self.scrollAxisLocked = nil
                    let threshold: CGFloat = 70
                    if offset <= -threshold && self.currentPage < count - 1 {
                        self.nextPage()
                    } else if offset >= threshold && self.currentPage > 0 {
                        self.previousPage()
                    } else {
                        self.interactiveDragOffset = 0
                    }
                    return nil
                }
                return event
            }

            // Mouse wheel fallback (ignore inertia momentum events so one flick = one page).
            if event.momentumPhase != [] {
                return nil
            }
            let now = ContinuousClock.now
            if let last = self.lastWheelPageInstant, now - last < .milliseconds(260) {
                return nil
            }
            let delta = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY)
                ? event.scrollingDeltaX
                : event.scrollingDeltaY
            if abs(delta) >= 0.5 {
                self.lastWheelPageInstant = now
                if delta < 0 {
                    self.nextPage()
                } else {
                    self.previousPage()
                }
                return nil
            }
            return event
        }

        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isVisible, !self.isFullScreen, let panel = self.panel else { return }
                let mouse = NSEvent.mouseLocation
                if !panel.frame.contains(mouse) {
                    self.hide(deactivateApp: false)
                }
            }
        }
    }

    private func removeEventMonitors() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        if let scrollMonitor {
            NSEvent.removeMonitor(scrollMonitor)
            self.scrollMonitor = nil
        }
        if let outsideClickMonitor {
            NSEvent.removeMonitor(outsideClickMonitor)
            self.outsideClickMonitor = nil
        }
    }
}
