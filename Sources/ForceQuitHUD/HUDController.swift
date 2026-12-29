import AppKit
import ForceQuitHUDCore
import SwiftUI

/// What the SwiftUI content draws: one surface that is either the ball or the panel,
/// pinned to a corner of the window and offset from it.
struct MorphLayout: Equatable {
    var alignment: Alignment
    var ballOffset: CGSize
    var panelOffset: CGSize
    var showsBall: Bool

    var currentOffset: CGSize { showsBall ? ballOffset : panelOffset }

    static func idle(collapsed: Bool, alignment: Alignment = .topLeading) -> MorphLayout {
        MorphLayout(
            alignment: alignment,
            ballOffset: .zero,
            panelOffset: .zero,
            showsBall: collapsed
        )
    }

    init(alignment: Alignment, ballOffset: CGSize, panelOffset: CGSize, showsBall: Bool) {
        self.alignment = alignment
        self.ballOffset = ballOffset
        self.panelOffset = panelOffset
        self.showsBall = showsBall
    }

    init(plan: PanelGeometry.MorphPlan, showsBall: Bool) {
        func offset(_ inset: CGSize) -> CGSize {
            CGSize(
                width: plan.anchorRight ? -inset.width : inset.width,
                height: plan.anchorTop ? inset.height : -inset.height
            )
        }
        self.init(
            alignment: Alignment(
                horizontal: plan.anchorRight ? .trailing : .leading,
                vertical: plan.anchorTop ? .top : .bottom
            ),
            ballOffset: offset(plan.ballInset),
            panelOffset: offset(plan.panelInset),
            showsBall: showsBall
        )
    }
}

enum HUDTab: String, Equatable {
    case running
    case apps
}

@MainActor
final class HUDController: ObservableObject {
    @Published var isCollapsed: Bool
    @Published private(set) var morph: MorphLayout
    @Published var isPanelVisible: Bool
    @Published var launchAtLogin: Bool
    @Published var launchError: String?
    @Published var activeTab: HUDTab = .running

    let monitor = AppMonitor()
    let launcher = AppLauncher()
    let loginItems = LoginItemsManager()
    let metrics = SystemMetricsMonitor()
    lazy var launchpad = LaunchpadController(launcher: launcher, monitor: monitor)
    let updater = UpdateManager()
    private let launchManager = LaunchAgentManager()
    private let defaults = UserDefaults.standard
    private var panel: FloatingPanel?
    private var reopenFollowUpTask: Task<Void, Never>?
    private(set) var lastHideInstant: ContinuousClock.Instant?

    /// Where the collapsed ball was before the panel expanded, plus the expanded origin it opened at,
    /// so collapsing returns the ball to its original spot instead of a corner of the panel.
    private struct CollapseRestore {
        var ballOrigin: CGPoint
        var expandedOrigin: CGPoint
    }
    private var collapseRestore: CollapseRestore?

    /// The morph currently running, if any.
    private var activePlan: PanelGeometry.MorphPlan?
    private var morphTask: Task<Void, Never>?
    /// Critically damped springs: fast, no overshoot (an overshoot would be clipped by the window).
    private static func morphAnimation(collapsing: Bool) -> Animation {
        collapsing ? .smooth(duration: 0.2) : .smooth(duration: 0.24)
    }
    /// By ~1.5x its duration the spring is within a fraction of a point of its target.
    private static func morphSettleDelay(collapsing: Bool) -> Duration {
        collapsing ? .milliseconds(300) : .milliseconds(360)
    }

    private enum Keys {
        static let originX = "ForceQuitHUD.originX"
        static let originY = "ForceQuitHUD.originY"
        static let hasSavedOrigin = "ForceQuitHUD.hasSavedOrigin"
        static let isCollapsed = "ForceQuitHUD.isCollapsed"
        static let hasCollapseRestore = "ForceQuitHUD.hasCollapseRestore"
        static let restoreBallX = "ForceQuitHUD.restoreBallX"
        static let restoreBallY = "ForceQuitHUD.restoreBallY"
        static let restoreExpandedX = "ForceQuitHUD.restoreExpandedX"
        static let restoreExpandedY = "ForceQuitHUD.restoreExpandedY"
    }

    init() {
        let savedCollapsed = defaults.bool(forKey: Keys.isCollapsed)
        self.isCollapsed = savedCollapsed
        self.morph = .idle(collapsed: savedCollapsed)
        self.isPanelVisible = true
        self.launchAtLogin = launchManager.isEnabled

        if !savedCollapsed && defaults.bool(forKey: Keys.hasCollapseRestore) {
            self.collapseRestore = CollapseRestore(
                ballOrigin: CGPoint(
                    x: defaults.double(forKey: Keys.restoreBallX),
                    y: defaults.double(forKey: Keys.restoreBallY)
                ),
                expandedOrigin: CGPoint(
                    x: defaults.double(forKey: Keys.restoreExpandedX),
                    y: defaults.double(forKey: Keys.restoreExpandedY)
                )
            )
        }

        syncLaunchAgentPathIfNeeded()

        // Installing restarts the app, so only do it unattended while nobody is using the panel.
        updater.canInstallUnattended = { [weak self] in
            guard let self else { return false }
            return self.activePlan == nil && (self.isCollapsed || !self.isPanelVisible)
        }
    }

    func setupPanel() {
        let initialSize = isCollapsed ? PanelGeometry.collapsedSize : PanelGeometry.expandedSize
        let visibleFrame = NSScreen.main?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1280, height: 800)
        let origin = initialOrigin(size: initialSize, in: visibleFrame)

        let panel = FloatingPanel(contentRect: CGRect(origin: origin, size: initialSize))
        let rootView = HUDContentView(
            controller: self,
            monitor: monitor,
            launcher: launcher,
            loginItems: loginItems,
            metrics: metrics,
            updater: updater
        )
        let hostingView = FirstMouseHostingView(rootView: rootView)
        hostingView.sizingOptions = []
        hostingView.autoresizingMask = [.width, .height]
        hostingView.frame = CGRect(origin: .zero, size: initialSize)
        panel.contentView = hostingView
        self.panel = panel

        if isPanelVisible {
            panel.orderFrontRegardless()
        }
        syncMetricsPolling()

        // Warm the Launchpad catalog and first-page thumbnails shortly after launch so opening feels instant.
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(900))
            self?.launcher.refreshIfNeeded()
        }
    }

    func toggleVisibility() {
        if isPanelVisible {
            hidePanel()
        } else {
            showPanel()
        }
    }

    func showPanel(preferActiveScreen: Bool = false) {
        guard let panel else { return }
        monitor.refresh()
        loginItems.refresh()
        isPanelVisible = true
        syncMetricsPolling()
        clampPanelIntoScreen(preferActiveScreen: preferActiveScreen)
        panel.orderFrontRegardless()
    }

    func showAndExpand() {
        if isCollapsed {
            setCollapsed(false, animated: false)
        }
        showPanel(preferActiveScreen: true)
    }

    /// Invoked when the user clicks the app icon in Launchpad, Finder, Spotlight, or Dock.
    func handleUserReopen() {
        reopenFollowUpTask?.cancel()
        showAndExpand()

        // Re-assert window ordering after Launchpad / Spotlight transition finishes over Full Screen Spaces.
        reopenFollowUpTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(260))
            guard !Task.isCancelled, let self, self.isPanelVisible else { return }
            self.clampPanelIntoScreen(preferActiveScreen: true)
            self.panel?.orderFrontRegardless()
            NSApp.deactivate()
        }
    }

    func hidePanel() {
        reopenFollowUpTask?.cancel()
        lastHideInstant = ContinuousClock.now
        isPanelVisible = false
        syncMetricsPolling()
        panel?.orderOut(nil)
        NSApp.deactivate()
        updater.installIfAllowedUnattended()
    }

    func setCollapsed(_ collapsed: Bool, animated: Bool = true) {
        guard isCollapsed != collapsed else { return }
        isCollapsed = collapsed
        defaults.set(collapsed, forKey: Keys.isCollapsed)
        syncMetricsPolling()

        guard let panel else { return }
        let visible = panel.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? panel.frame
        let ballFrame: CGRect
        let panelFrame: CGRect
        if let plan = activePlan {
            // Toggled again mid-animation: reverse along the same geometry.
            ballFrame = PanelGeometry.frame(
                size: PanelGeometry.collapsedSize, inset: plan.ballInset,
                anchorRight: plan.anchorRight, anchorTop: plan.anchorTop, in: panel.frame
            )
            panelFrame = PanelGeometry.frame(
                size: PanelGeometry.expandedSize, inset: plan.panelInset,
                anchorRight: plan.anchorRight, anchorTop: plan.anchorTop, in: panel.frame
            )
        } else if collapsed {
            panelFrame = panel.frame
            if let restore = collapseRestore {
                // Put the ball back where it was before expanding (following any drag of the panel).
                ballFrame = PanelGeometry.restoredCollapsedFrame(
                    ballOrigin: restore.ballOrigin,
                    expandedOriginAtOpen: restore.expandedOrigin,
                    currentExpandedOrigin: panel.frame.origin,
                    within: visible
                )
            } else {
                ballFrame = PanelGeometry.transitionedFrame(
                    from: panel.frame, to: PanelGeometry.collapsedSize, within: visible
                )
            }
        } else {
            ballFrame = panel.frame
            panelFrame = PanelGeometry.transitionedFrame(
                from: panel.frame, to: PanelGeometry.expandedSize, within: visible
            )
        }

        if collapsed {
            setCollapseRestore(nil)
            // The panel's controls stay mounted while hidden; don't let the search field keep typing focus.
            panel.makeFirstResponder(nil)
        } else {
            setCollapseRestore(CollapseRestore(ballOrigin: ballFrame.origin, expandedOrigin: panelFrame.origin))
            monitor.refresh()
        }

        let target = collapsed ? ballFrame : panelFrame
        saveOrigin(target.origin)

        if animated && panel.isVisible {
            runMorph(collapsed: collapsed, ball: ballFrame, panel: panelFrame)
        } else {
            cancelMorph()
            setMorph(.idle(collapsed: collapsed, alignment: morph.alignment))
            setPanelFrame(target)
            if collapsed { updater.installIfAllowedUnattended() }
        }
    }

    /// Morph between ball and panel without resizing the window while it animates:
    /// 1. pin the content to the corner the ball and panel share (nothing visibly moves),
    /// 2. grow the window to cover both shapes and start the SwiftUI animation,
    /// 3. once it settles, shrink the window to the final shape.
    /// Step 2 waits one frame only when step 1 actually changed the layout.
    private func runMorph(collapsed: Bool, ball: CGRect, panel panelFrame: CGRect) {
        if let plan = activePlan, let window = self.panel {
            // Already morphing on this geometry: just head the other way.
            if window.frame.size != plan.bounds.size {
                setPanelFrame(plan.bounds)
            }
            withAnimation(Self.morphAnimation(collapsing: collapsed)) { morph.showsBall = collapsed }
            scheduleMorphSettle(collapsed: collapsed)
            return
        }

        let plan = PanelGeometry.morphPlan(ball: ball, panel: panelFrame)
        activePlan = plan
        startShadowTracking()

        let pinned = MorphLayout(plan: plan, showsBall: !collapsed)
        let start: () -> Void = { [weak self] in
            guard let self else { return }
            self.setPanelFrame(plan.bounds)
            withAnimation(Self.morphAnimation(collapsing: collapsed)) { self.morph.showsBall = collapsed }
            self.scheduleMorphSettle(collapsed: collapsed)
        }

        morphTask?.cancel()
        if pinned == morph {
            start()
        } else {
            setMorph(pinned)
            morphTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(16))
                guard !Task.isCancelled else { return }
                start()
            }
        }
    }

    private func scheduleMorphSettle(collapsed: Bool) {
        morphTask?.cancel()
        morphTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.morphSettleDelay(collapsing: collapsed))
            guard let self, !Task.isCancelled else { return }
            self.settleMorph(collapsed: collapsed)
        }
    }

    /// Shrinks the window to the finished shape. Content is pinned to the shared corner,
    /// so this does not move anything on screen.
    private func settleMorph(collapsed: Bool) {
        guard let panel, let plan = activePlan else { return }
        let final = PanelGeometry.frame(
            size: collapsed ? PanelGeometry.collapsedSize : PanelGeometry.expandedSize,
            inset: collapsed ? plan.ballInset : plan.panelInset,
            anchorRight: plan.anchorRight,
            anchorTop: plan.anchorTop,
            in: panel.frame
        )
        activePlan = nil
        morphTask = nil
        setMorph(.idle(collapsed: collapsed, alignment: morph.alignment))
        setPanelFrame(final)
        saveOrigin(final.origin)
        stopShadowTracking()
        if collapsed { updater.installIfAllowedUnattended() }
    }

    /// Ends any running morph right away, leaving the window at its final shape.
    private func finishMorphNow() {
        guard activePlan != nil else { return }
        morphTask?.cancel()
        settleMorph(collapsed: isCollapsed)
    }

    private func cancelMorph() {
        morphTask?.cancel()
        morphTask = nil
        activePlan = nil
        stopShadowTracking()
    }

    private func setMorph(_ layout: MorphLayout) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { morph = layout }
    }

    private func setPanelFrame(_ frame: CGRect) {
        guard let panel, panel.frame != frame else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        panel.setFrame(frame, display: true, animate: false)
        CATransaction.commit()
    }

    /// The window shadow is computed from the drawn shape by the window server; recomputing it
    /// every frame stutters, so leave it off while the shape morphs and restore it once at the end.
    private func startShadowTracking() {
        panel?.hasShadow = false
    }

    private func stopShadowTracking() {
        guard let panel, !panel.hasShadow else { return }
        panel.hasShadow = true
        panel.invalidateShadow()
    }

    func resetPosition() {
        guard let panel else { return }
        finishMorphNow()
        let targetSize = isCollapsed ? PanelGeometry.collapsedSize : PanelGeometry.expandedSize
        let visible = NSScreen.main?.visibleFrame ?? panel.screen?.visibleFrame ?? panel.frame
        let origin = PanelGeometry.defaultOrigin(in: visible, for: targetSize)
        setCollapseRestore(nil)
        panel.setFrameOrigin(origin)
        saveOrigin(origin)
        if !isPanelVisible {
            showPanel()
        }
    }

    func saveOrigin(_ origin: CGPoint) {
        defaults.set(true, forKey: Keys.hasSavedOrigin)
        defaults.set(Double(origin.x), forKey: Keys.originX)
        defaults.set(Double(origin.y), forKey: Keys.originY)
    }

    private func setCollapseRestore(_ restore: CollapseRestore?) {
        collapseRestore = restore
        if let restore {
            defaults.set(true, forKey: Keys.hasCollapseRestore)
            defaults.set(Double(restore.ballOrigin.x), forKey: Keys.restoreBallX)
            defaults.set(Double(restore.ballOrigin.y), forKey: Keys.restoreBallY)
            defaults.set(Double(restore.expandedOrigin.x), forKey: Keys.restoreExpandedX)
            defaults.set(Double(restore.expandedOrigin.y), forKey: Keys.restoreExpandedY)
        } else {
            defaults.set(false, forKey: Keys.hasCollapseRestore)
        }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        guard let execPath = currentExecutablePath else {
            launchError = "无法定位可执行文件路径"
            return
        }
        do {
            try launchManager.setEnabled(enabled, executablePath: execPath)
            launchAtLogin = enabled
            launchError = nil
        } catch {
            launchAtLogin = launchManager.isEnabled
            launchError = "开机自启设置失败: \(error.localizedDescription)"
        }
    }

    func openActivityMonitor() {
        let url = URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app")
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    func switchTab(_ tab: HUDTab) {
        activeTab = tab
        if tab == .apps {
            launcher.refreshIfNeeded()
        } else {
            monitor.refresh()
        }
    }

    func toggleAppsTab() {
        if activeTab == .apps {
            switchTab(.running)
        } else {
            switchTab(.apps)
        }
    }

    func openAppFolder(_ folder: AppFolderShortcut) {
        launcher.openFolder(folder) { [weak self] message, isError in
            self?.monitor.showBanner(message, isError: isError)
        }
    }

    func openChromeAppsFolder() {
        launcher.openChromeAppsFolder { [weak self] message, isError in
            self?.monitor.showBanner(message, isError: isError)
        }
    }

    func openApplicationsFolder() {
        launcher.openApplicationsFolder { [weak self] message, isError in
            self?.monitor.showBanner(message, isError: isError)
        }
    }

    func toggleLaunchpad() {
        launchpad.toggle()
    }

    func showLaunchpad() {
        launchpad.show()
    }

    func quitApp() {
        launchpad.hide()
        metrics.stop()
        monitor.stopObserving()
        NSApp.terminate(nil)
    }

    private func syncMetricsPolling() {
        metrics.setActive(isPanelVisible && !isCollapsed)
    }

    func buildContextMenu() -> NSMenu {
        let menu = NSMenu()

        if let release = updater.availableRelease {
            let updateItem = NSMenuItem(
                title: "更新到 \(release.tagName)",
                action: #selector(menuInstallUpdate),
                keyEquivalent: ""
            )
            updateItem.target = self
            menu.addItem(updateItem)
            menu.addItem(.separator())
        } else if let release = updater.installingRelease {
            menu.addItem(NSMenuItem(title: "正在更新到 \(release.tagName)…", action: nil, keyEquivalent: ""))
            menu.addItem(.separator())
        }

        let visibilityTitle = isPanelVisible ? "隐藏悬浮窗" : "显示悬浮窗"
        let visibilityItem = NSMenuItem(
            title: visibilityTitle,
            action: #selector(menuToggleVisibility),
            keyEquivalent: ""
        )
        visibilityItem.target = self
        menu.addItem(visibilityItem)

        let collapseTitle = isCollapsed ? "展开应用列表" : "折叠为悬浮球"
        let collapseItem = NSMenuItem(
            title: collapseTitle,
            action: #selector(menuToggleCollapse),
            keyEquivalent: ""
        )
        collapseItem.target = self
        menu.addItem(collapseItem)

        let resetItem = NSMenuItem(
            title: "重置悬浮窗位置",
            action: #selector(menuResetPosition),
            keyEquivalent: ""
        )
        resetItem.target = self
        menu.addItem(resetItem)

        menu.addItem(.separator())

        menu.addItem(makeBulkQuitMenuItem(scope: .allApps, count: monitor.allAppTargets.count))
        menu.addItem(makeBulkQuitMenuItem(scope: .allWeb, count: monitor.allWebTargets.count))
        menu.addItem(makeBulkQuitMenuItem(scope: .aiApps, count: monitor.allAITargets.count))
        menu.addItem(makeBulkQuitMenuItem(scope: .everything, count: monitor.allAppTargets.count))
        let closeFinderWindowsItem = NSMenuItem(
            title: "关闭所有 Finder 窗口",
            action: #selector(menuCloseAllFinderWindows),
            keyEquivalent: ""
        )
        closeFinderWindowsItem.target = self
        menu.addItem(closeFinderWindowsItem)
        if !monitor.lockedKeys.isEmpty {
            let unlockItem = NSMenuItem(
                title: "解锁全部锁定项 (\(monitor.lockedKeys.count))",
                action: #selector(menuUnlockAll),
                keyEquivalent: ""
            )
            unlockItem.target = self
            menu.addItem(unlockItem)
        }

        menu.addItem(.separator())

        let launchpadItem = NSMenuItem(
            title: "打开 Launchpad",
            action: #selector(menuToggleLaunchpad),
            keyEquivalent: ""
        )
        launchpadItem.target = self
        menu.addItem(launchpadItem)

        let browseAppsItem = NSMenuItem(
            title: "浏览 Apps / Chrome Apps…",
            action: #selector(menuOpenAppsTab),
            keyEquivalent: ""
        )
        browseAppsItem.target = self
        menu.addItem(browseAppsItem)

        let foldersMenu = NSMenu()
        launcher.refreshFoldersOnly()
        for folder in launcher.folders {
            let folderItem = NSMenuItem(
                title: "\(folder.title) (\(folder.appCount))",
                action: #selector(menuOpenAppFolder(_:)),
                keyEquivalent: ""
            )
            folderItem.target = self
            folderItem.representedObject = folder.url.path
            foldersMenu.addItem(folderItem)
        }
        let openFoldersItem = NSMenuItem(title: "打开 Apps 文件夹", action: nil, keyEquivalent: "")
        openFoldersItem.submenu = foldersMenu
        menu.addItem(openFoldersItem)

        menu.addItem(.separator())

        let loginItem = NSMenuItem(
            title: "开机自启",
            action: #selector(menuToggleLaunchAtLogin),
            keyEquivalent: ""
        )
        loginItem.target = self
        loginItem.state = launchAtLogin ? .on : .off
        menu.addItem(loginItem)

        let amItem = NSMenuItem(
            title: "打开活动监视器",
            action: #selector(menuOpenActivityMonitor),
            keyEquivalent: ""
        )
        amItem.target = self
        menu.addItem(amItem)

        menu.addItem(.separator())

        let checkItem = NSMenuItem(
            title: "检查更新…",
            action: #selector(menuCheckForUpdates),
            keyEquivalent: ""
        )
        checkItem.target = self
        menu.addItem(checkItem)

        let autoUpdateItem = NSMenuItem(
            title: "自动安装更新",
            action: #selector(menuToggleAutoInstall),
            keyEquivalent: ""
        )
        autoUpdateItem.target = self
        autoUpdateItem.state = updater.autoInstall ? .on : .off
        menu.addItem(autoUpdateItem)

        let versionItem = NSMenuItem(title: "当前版本 v\(updater.currentVersion)", action: nil, keyEquivalent: "")
        versionItem.isEnabled = false
        menu.addItem(versionItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(
            title: "退出 ForceQuitHUD",
            action: #selector(menuQuit),
            keyEquivalent: "q"
        )
        quitItem.target = self
        menu.addItem(quitItem)

        return menu
    }

    @objc private func menuToggleVisibility() {
        toggleVisibility()
    }

    @objc private func menuToggleCollapse() {
        if !isPanelVisible {
            showPanel()
        }
        setCollapsed(!isCollapsed)
    }

    @objc private func menuResetPosition() {
        resetPosition()
    }

    @objc private func menuToggleLaunchAtLogin() {
        setLaunchAtLogin(!launchAtLogin)
    }

    @objc private func menuOpenActivityMonitor() {
        openActivityMonitor()
    }

    @objc private func menuOpenAppsTab() {
        if !isPanelVisible {
            showPanel()
        }
        if isCollapsed {
            setCollapsed(false)
        }
        switchTab(.apps)
    }

    @objc private func menuToggleLaunchpad() {
        toggleLaunchpad()
    }

    @objc private func menuOpenAppFolder(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String else { return }
        if let folder = launcher.folders.first(where: { $0.url.path == path }) {
            openAppFolder(folder)
        }
    }

    @objc private func menuInstallUpdate() {
        updater.installAvailableUpdate()
    }

    @objc private func menuCheckForUpdates() {
        if !isPanelVisible {
            showPanel()
        }
        if isCollapsed {
            setCollapsed(false)
        }
        Task { await updater.check(userInitiated: true) }
    }

    @objc private func menuToggleAutoInstall() {
        updater.autoInstall.toggle()
    }

    @objc private func menuQuit() {
        quitApp()
    }

    private func makeBulkQuitMenuItem(scope: BulkQuitScope, count: Int) -> NSMenuItem {
        let forceAction: Selector
        let title: String
        let enabled: Bool
        switch scope {
        case .allApps:
            forceAction = #selector(menuQuitAllAppsForce)
            title = "强制退出\(scope.shortTitle) (\(count))"
            enabled = count > 0 && !monitor.isBatchTerminating
        case .allWeb:
            forceAction = #selector(menuQuitAllWebForce)
            title = "强制退出\(scope.shortTitle) (\(count))"
            enabled = count > 0 && !monitor.isBatchTerminating
        case .aiApps:
            forceAction = #selector(menuQuitAllAIForce)
            title = "强制退出\(scope.shortTitle) (\(count))"
            enabled = count > 0 && !monitor.isBatchTerminating
        case .everything:
            forceAction = #selector(menuQuitEverythingForce)
            title = "一键全关：软件 / 网页 / Finder 窗口 (\(count))"
            enabled = !monitor.isBatchTerminating
        }
        let item = NSMenuItem(
            title: title,
            action: enabled ? forceAction : nil,
            keyEquivalent: ""
        )
        item.target = self
        item.isEnabled = enabled
        return item
    }

    @objc private func menuQuitAllAppsForce() {
        monitor.terminateAll(scope: .allApps, force: true)
    }

    @objc private func menuQuitAllWebForce() {
        monitor.terminateAll(scope: .allWeb, force: true)
    }

    @objc private func menuQuitAllAIForce() {
        monitor.terminateAll(scope: .aiApps, force: true)
    }

    @objc private func menuQuitEverythingForce() {
        monitor.terminateAll(scope: .everything, force: true)
    }

    @objc private func menuUnlockAll() {
        monitor.unlockAll()
    }

    @objc private func menuCloseAllFinderWindows() {
        monitor.closeAllFinderWindows()
    }

    func uninstallApp(name: String, bundleURL: URL, runningPID: pid_t? = nil) {
        launcher.confirmAndUninstall(
            name: name,
            bundleURL: bundleURL,
            runningPID: runningPID,
            beforeTrash: { [weak self] in
                await self?.loginItems.removeIfEnabled(bundleURL: bundleURL)
            },
            onResult: { [weak self] message, isError in
                self?.monitor.showBanner(message, isError: isError)
            },
            onCompleted: { [weak self] succeeded in
                guard succeeded else { return }
                self?.monitor.refresh()
                self?.launcher.refresh()
            }
        )
    }

    private var currentExecutablePath: String? {
        Bundle.main.executableURL?.path ?? ProcessInfo.processInfo.arguments.first
    }

    private func syncLaunchAgentPathIfNeeded() {
        guard let execPath = currentExecutablePath else { return }
        try? launchManager.syncPathIfEnabled(executablePath: execPath)
    }

    private func initialOrigin(size: CGSize, in visibleFrame: CGRect) -> CGPoint {
        if defaults.bool(forKey: Keys.hasSavedOrigin) {
            let x = defaults.double(forKey: Keys.originX)
            let y = defaults.double(forKey: Keys.originY)
            return PanelGeometry.clampOrigin(CGPoint(x: x, y: y), size: size, within: visibleFrame)
        }
        return PanelGeometry.defaultOrigin(in: visibleFrame, for: size)
    }

    private func clampPanelIntoScreen(preferActiveScreen: Bool = false) {
        guard let panel else { return }
        let visible: CGRect
        if preferActiveScreen {
            visible = NSScreen.main?.visibleFrame ?? panel.screen?.visibleFrame ?? panel.frame
        } else {
            visible = panel.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? panel.frame
        }
        let clamped = PanelGeometry.clampOrigin(panel.frame.origin, size: panel.frame.size, within: visible)
        if clamped != panel.frame.origin {
            panel.setFrameOrigin(clamped)
            saveOrigin(clamped)
        }
    }
}
