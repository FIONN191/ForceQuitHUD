import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let controller = HUDController()
    private var statusItem: NSStatusItem?
    private var ipcObservers: [NSObjectProtocol] = []
    private var hasFinishedLaunching = false
    private var lastStatusItemClickInstant: ContinuousClock.Instant?

    private static let showNotificationName = Notification.Name("com.local.ForceQuitHUD.showPanel")
    private static let hideNotificationName = Notification.Name("com.local.ForceQuitHUD.hidePanel")
    private static let collapseNotificationName = Notification.Name("com.local.ForceQuitHUD.collapsePanel")

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let previousPID = Self.relaunchAfterPID() {
            // Started by the updater: let the old version quit before taking over.
            Task { @MainActor in
                await Self.waitForExit(of: previousPID, timeout: .seconds(5))
                if self.terminateIfDuplicateRunning(ignoring: previousPID) {
                    return
                }
                self.finishLaunching()
            }
            return
        }

        if terminateIfDuplicateRunning() {
            return
        }
        finishLaunching()
    }

    private func finishLaunching() {
        NSApp.setActivationPolicy(.accessory)
        setupStatusItem()
        controller.setupPanel()
        observeRemoteShowNotification()
        hasFinishedLaunching = true
        controller.updater.startAutomaticChecks()
    }

    private static func relaunchAfterPID() -> pid_t? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "--relaunch-after"),
              index + 1 < arguments.count,
              let pid = pid_t(arguments[index + 1]) else { return nil }
        return pid
    }

    private static func waitForExit(of pid: pid_t, timeout: Duration) async {
        let deadline = ContinuousClock.now + timeout
        while kill(pid, 0) == 0, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        controller.handleUserReopen()
        return true
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        guard hasFinishedLaunching else { return }
        if let lastClick = lastStatusItemClickInstant,
           ContinuousClock.now - lastClick < .milliseconds(400) {
            return
        }
        if let lastHide = controller.lastHideInstant,
           ContinuousClock.now - lastHide < .milliseconds(400) {
            return
        }
        if !controller.isPanelVisible {
            controller.handleUserReopen()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        let dnc = DistributedNotificationCenter.default()
        for obs in ipcObservers {
            dnc.removeObserver(obs)
        }
        ipcObservers.removeAll()
        controller.metrics.stop()
        controller.monitor.stopObserving()
    }

    private func terminateIfDuplicateRunning(ignoring ignoredPID: pid_t? = nil) -> Bool {
        let bundleID = Bundle.main.bundleIdentifier ?? "com.local.ForceQuitHUD"
        let currentPID = ProcessInfo.processInfo.processIdentifier
        let duplicates = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .filter { $0.processIdentifier != currentPID && $0.processIdentifier != ignoredPID && !$0.isTerminated }

        guard !duplicates.isEmpty else { return false }

        DistributedNotificationCenter.default().postNotificationName(
            Self.showNotificationName,
            object: nil,
            userInfo: nil,
            deliverImmediately: true
        )
        NSApp.terminate(nil)
        return true
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            let image = NSImage(
                systemSymbolName: "bolt.circle",
                accessibilityDescription: "ForceQuitHUD"
            )
            image?.isTemplate = true
            button.image = image
            button.toolTip = "左键显示/隐藏悬浮窗，右键打开菜单"
            button.target = self
            button.action = #selector(statusBarClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        statusItem = item
    }

    @objc private func statusBarClicked(_ sender: NSStatusBarButton) {
        lastStatusItemClickInstant = ContinuousClock.now
        guard let event = NSApp.currentEvent else {
            controller.toggleVisibility()
            return
        }

        let isRightClick = event.type == .rightMouseUp
            || (event.type == .leftMouseUp && event.modifierFlags.contains(.control))

        if isRightClick, let item = statusItem {
            let menu = controller.buildContextMenu()
            item.menu = menu
            sender.performClick(nil)
            item.menu = nil
        } else {
            controller.toggleVisibility()
        }
    }

    private func observeRemoteShowNotification() {
        let dnc = DistributedNotificationCenter.default()
        ipcObservers.append(
            dnc.addObserver(forName: Self.showNotificationName, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.controller.handleUserReopen()
                }
            }
        )
        ipcObservers.append(
            dnc.addObserver(forName: Self.hideNotificationName, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.controller.hidePanel()
                }
            }
        )
        ipcObservers.append(
            dnc.addObserver(forName: Self.collapseNotificationName, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.controller.setCollapsed(true)
                }
            }
        )
    }
}
