import AppKit
import ForceQuitHUDCore
import SwiftUI

struct HUDContentView: View {
    @ObservedObject var controller: HUDController
    @ObservedObject var monitor: AppMonitor
    @ObservedObject var launcher: AppLauncher
    @ObservedObject var loginItems: LoginItemsManager
    @ObservedObject var metrics: SystemMetricsMonitor
    @ObservedObject var updater: UpdateManager
    private enum AppsViewMode {
        case grid
        case list
    }

    @State private var searchText = ""
    @State private var selectedAppCategory: AppCategory? = nil
    @State private var appsViewMode: AppsViewMode = .list
    @State private var pendingBulkQuit: BulkQuitScope?
    @State private var draggingAppKey: String?
    @State private var dragStartIndex: Int?
    @State private var dragTargetIndex: Int?
    @State private var dragOffsetY: CGFloat = 0
    @State private var dragRowPitch: CGFloat = 36
    @State private var rowFrames: [String: CGRect] = [:]
    @State private var isBallHovered = false
    @State private var isBallPressed = false

    private var trimmedSearchText: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var filteredItems: [AppItem] {
        AppItem.filter(monitor.items, query: searchText)
    }

    private var matchingUnrunningInstalledApps: [InstalledAppItem] {
        guard !trimmedSearchText.isEmpty else { return [] }
        let runningPaths = monitor.runningBundlePaths
        return InstalledAppItem.filter(launcher.items, category: nil, query: trimmedSearchText)
            .filter { !runningPaths.contains($0.id) }
    }

    private var filteredInstalledApps: [InstalledAppItem] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        // When typing a search query, search across all categories so Chrome Apps and regular Apps are always found.
        let category = query.isEmpty ? selectedAppCategory : nil
        return InstalledAppItem.filter(launcher.items, category: category, query: query)
    }

    private var allAppTargets: [AppItem] {
        monitor.allAppTargets
    }

    private var allWebTargets: [AppItem] {
        monitor.allWebTargets
    }

    private var allAITargets: [AppItem] {
        monitor.allAITargets
    }

    private static let ballRadius = PanelGeometry.collapsedSize.width / 2
    private static let panelRadius: CGFloat = 14

    var body: some View {
        let morph = controller.morph
        let showsBall = morph.showsBall
        let size = showsBall ? PanelGeometry.collapsedSize : PanelGeometry.expandedSize
        let shape = RoundedRectangle(
            cornerRadius: showsBall ? Self.ballRadius : Self.panelRadius,
            style: .continuous
        )
        let offset = morph.currentOffset

        surface(shape: shape, showsBall: showsBall)
            .frame(width: size.width, height: size.height)
            .overlay(alignment: morph.alignment) {
                // Always mounted (just hidden while collapsed), so expanding never pays to build the list.
                expandedPanelContent
                    .frame(
                        width: PanelGeometry.expandedSize.width,
                        height: PanelGeometry.expandedSize.height
                    )
                    .opacity(showsBall ? 0 : 1)
                    .animation(
                        showsBall ? .easeIn(duration: 0.07) : .easeOut(duration: 0.14).delay(0.04),
                        value: showsBall
                    )
                    // Keep the controls still on screen while the surface around them resizes.
                    .offset(
                        x: morph.panelOffset.width - offset.width,
                        y: morph.panelOffset.height - offset.height
                    )
                    .allowsHitTesting(!showsBall)
                    .accessibilityHidden(showsBall)
            }
            .overlay {
                ballGlyph
                    .opacity(showsBall ? 1 : 0)
                    .animation(
                        showsBall ? .easeOut(duration: 0.1).delay(0.07) : .easeIn(duration: 0.06),
                        value: showsBall
                    )
                    .allowsHitTesting(false)
            }
            .clipShape(shape)
            .scaleEffect(showsBall && isBallPressed ? 0.94 : 1)
            .overlay {
                if showsBall {
                    FloatingBallInteractiveOverlay(
                        isHovered: $isBallHovered,
                        isPressed: $isBallPressed,
                        onTap: {
                            controller.setCollapsed(false)
                        },
                        onMoveEnded: { origin in
                            controller.saveOrigin(origin)
                        },
                        contextMenuProvider: {
                            controller.buildContextMenu()
                        }
                    )
                    .help("点击展开强制退出列表，拖动可移动位置，右键打开菜单")
                }
            }
            .offset(offset)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: morph.alignment)
            .onChange(of: showsBall) { _, isBall in
                if !isBall {
                    isBallHovered = false
                    isBallPressed = false
                } else {
                    pendingBulkQuit = nil
                }
            }
            .onChange(of: monitor.items) { _, _ in
                if let scope = pendingBulkQuit,
                   scope != .everything,
                   AppItem.targets(for: scope, in: monitor.items, excluding: monitor.lockedKeys).isEmpty {
                    pendingBulkQuit = nil
                }
            }
            .onChange(of: monitor.lockedKeys) { _, _ in
                if let scope = pendingBulkQuit,
                   scope != .everything,
                   AppItem.targets(for: scope, in: monitor.items, excluding: monitor.lockedKeys).isEmpty {
                    pendingBulkQuit = nil
                }
            }
            .onChange(of: searchText) { _, newValue in
                if !newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    launcher.refreshIfNeeded()
                }
            }
    }

    /// The frosted surface shared by the ball and the panel; only its size and corner radius change.
    private func surface(shape: RoundedRectangle, showsBall: Bool) -> some View {
        ZStack {
            VisualEffectBackground(material: .hudWindow, blendingMode: .behindWindow)
                .clipShape(shape)

            shape.fill(Color.white.opacity(showsBall ? (isBallHovered ? 0.12 : 0.04) : 0))

            shape.strokeBorder(
                Color.white.opacity(showsBall ? (isBallHovered ? 0.36 : 0.18) : 0.16),
                lineWidth: 1
            )
        }
    }

    private var ballGlyph: some View {
        VStack(spacing: 1) {
            Image(systemName: "bolt.circle.fill")
                .symbolRenderingMode(.monochrome)
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(.primary.opacity(0.92))
            Text("\(monitor.items.count)")
                .font(.system(size: 9, weight: .bold, design: .rounded))
                .foregroundStyle(.secondary)
        }
        .scaleEffect(isBallHovered ? 1.06 : 1.0)
        .animation(.easeOut(duration: 0.14), value: isBallHovered)
        .frame(width: PanelGeometry.collapsedSize.width, height: PanelGeometry.collapsedSize.height)
        .overlay(alignment: .topTrailing) {
            if updater.availableRelease != nil {
                Circle()
                    .fill(Color.accentColor)
                    .frame(width: 7, height: 7)
                    .offset(x: -7, y: 7)
                    .help("有新版本可以更新")
            }
        }
    }

    @ViewBuilder
    private var updateStrip: some View {
        if let release = updater.installingRelease {
            HStack(spacing: 6) {
                ProgressView()
                    .controlSize(.mini)
                Text("正在下载并安装 \(release.tagName)…")
                    .font(.system(size: 11))
                Spacer()
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(Color.accentColor.opacity(0.12))
        } else if let release = updater.availableRelease {
            HStack(spacing: 6) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.accentColor)
                Text("发现新版本 \(release.tagName)")
                    .font(.system(size: 11, weight: .medium))
                Spacer()
                Button("更新") {
                    updater.installAvailableUpdate()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.mini)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
            .background(Color.accentColor.opacity(0.12))
        } else if let message = updater.message {
            HStack(spacing: 6) {
                Image(systemName: updater.isMessageError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                    .font(.system(size: 10))
                Text(message)
                    .font(.system(size: 11))
                    .lineLimit(1)
                Spacer()
            }
            .foregroundStyle(updater.isMessageError ? Color.orange : Color.secondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(Color.primary.opacity(0.06))
        } else if updater.phase == .checking {
            HStack(spacing: 6) {
                ProgressView()
                    .controlSize(.mini)
                Text("正在检查更新…")
                    .font(.system(size: 11))
                Spacer()
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
        }
    }

    private var expandedPanelContent: some View {
        VStack(spacing: 0) {
            headerBar
            Divider().opacity(0.35)
            metricsStrip
            searchBar
            if controller.activeTab == .running {
                bulkActionBar
                appListSection
            } else {
                appsToolbarSection
                installedAppListSection
            }
            updateStrip
            statusStrip
            Divider().opacity(0.35)
            footerBar
        }
    }

    private var metricsStrip: some View {
        let snapshot = metrics.snapshot
        return HStack(spacing: 5) {
            SystemMetricPill(
                systemName: "cpu",
                label: "CPU",
                value: snapshot.cpuText,
                level: metricLevel(for: snapshot.cpuPercent, warnAt: 75, criticalAt: 90),
                helpText: snapshot.cpuTooltip,
                action: controller.openActivityMonitor
            )
            SystemMetricPill(
                systemName: "memorychip",
                label: "显存",
                value: snapshot.vramText,
                level: metricLevel(for: snapshot.vramPercent, warnAt: 75, criticalAt: 90),
                helpText: snapshot.vramTooltip,
                action: controller.openActivityMonitor
            )
            SystemMetricPill(
                systemName: temperatureIcon(for: snapshot.temperatureCelsius),
                label: "温度",
                value: snapshot.temperatureText,
                level: metricLevel(for: snapshot.temperatureCelsius, warnAt: 75, criticalAt: 90),
                helpText: snapshot.temperatureTooltip,
                action: controller.openActivityMonitor
            )
        }
        .padding(.horizontal, 10)
        .padding(.top, 7)
    }

    private func metricLevel(for value: Double?, warnAt: Double, criticalAt: Double) -> SystemMetricPill.Level {
        guard let value else { return .normal }
        if value >= criticalAt { return .critical }
        if value >= warnAt { return .warning }
        return .normal
    }

    private func temperatureIcon(for celsius: Double?) -> String {
        guard let celsius else { return "thermometer.medium" }
        if celsius >= 85 { return "thermometer.high" }
        if celsius <= 45 { return "thermometer.low" }
        return "thermometer.medium"
    }

    private var headerBar: some View {
        ZStack {
            WindowDragArea { origin in
                controller.saveOrigin(origin)
            }

            HStack(spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: controller.activeTab == .running ? "bolt.circle.fill" : "square.grid.2x2.fill")
                        .symbolRenderingMode(.monochrome)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.primary.opacity(0.92))

                    Text(controller.activeTab == .running ? "强制退出" : "Launchpad")
                        .font(.system(size: 13, weight: .semibold))

                    let headerCount = controller.activeTab == .running
                        ? monitor.items.count
                        : filteredInstalledApps.count
                    Text("\(headerCount)")
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Color.primary.opacity(0.10))
                        .clipShape(Capsule())

                    Text("v\(updater.currentVersion)")
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary.opacity(0.85))
                }
                .allowsHitTesting(false)

                Spacer()

                if controller.activeTab == .apps {
                    HeaderIconButton(
                        systemName: "arrow.up.left.and.arrow.down.right",
                        helpText: "全屏打开 Launchpad"
                    ) {
                        controller.showLaunchpad()
                    }
                    HeaderIconButton(
                        systemName: "arrow.clockwise",
                        helpText: "重新扫描 Apps 与 Chrome Apps"
                    ) {
                        launcher.refresh()
                    }
                }

                HeaderIconButton(
                    systemName: "circle.inset.filled",
                    helpText: "折叠为悬浮球"
                ) {
                    controller.setCollapsed(true)
                }

                HeaderIconButton(
                    systemName: "xmark",
                    helpText: "隐藏到菜单栏"
                ) {
                    controller.hidePanel()
                }
            }
            .padding(.horizontal, 12)
        }
        .frame(height: 38)
    }

    private var searchBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)

            TextField(
                controller.activeTab == .running ? "筛选或搜索打开应用..." : "搜索 Apps / Chrome Apps...",
                text: $searchText
            )
            .textFieldStyle(.plain)
            .font(.system(size: 12))
            .onSubmit {
                if controller.activeTab == .running {
                    if let first = filteredItems.first {
                        monitor.activate(first)
                    } else if let firstInstalled = matchingUnrunningInstalledApps.first {
                        launcher.openApp(firstInstalled) { message, isError in
                            monitor.showBanner(message, isError: isError)
                        }
                    }
                } else {
                    if let first = filteredInstalledApps.first {
                        launcher.openApp(first) { message, isError in
                            monitor.showBanner(message, isError: isError)
                        }
                    }
                }
            }

            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Color.primary.opacity(0.07))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
    }

    private var appsToolbarSection: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                BulkQuitPillButton(
                    title: "Chrome Apps",
                    count: launcher.count(for: .chromeApps),
                    systemName: "globe",
                    tint: .accentColor,
                    isEnabled: true,
                    helpText: "在 Finder 中打开 Chrome Apps 文件夹"
                ) {
                    controller.openChromeAppsFolder()
                }

                BulkQuitPillButton(
                    title: "Applications",
                    count: launcher.count(for: .applications),
                    systemName: "folder.fill",
                    tint: .primary,
                    isEnabled: true,
                    helpText: "在 Finder 中打开 /Applications 文件夹"
                ) {
                    controller.openApplicationsFolder()
                }
            }

            HStack(spacing: 4) {
                CategoryChipButton(
                    title: "Chrome Apps",
                    isSelected: selectedAppCategory == .chromeApps
                ) {
                    selectedAppCategory = .chromeApps
                }
                CategoryChipButton(
                    title: "其他网页",
                    isSelected: selectedAppCategory == .webApps
                ) {
                    selectedAppCategory = .webApps
                }
                CategoryChipButton(
                    title: "Apps",
                    isSelected: selectedAppCategory == .applications
                ) {
                    selectedAppCategory = .applications
                }
                CategoryChipButton(
                    title: "全部",
                    isSelected: selectedAppCategory == nil
                ) {
                    selectedAppCategory = nil
                }
                Spacer(minLength: 0)
                HeaderIconButton(
                    systemName: appsViewMode == .grid ? "list.bullet" : "square.grid.2x2",
                    helpText: appsViewMode == .grid ? "切换为列表视图" : "切换为网格视图"
                ) {
                    appsViewMode = (appsViewMode == .grid) ? .list : .grid
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 6)
    }

    private var installedAppListSection: some View {
        Group {
            if launcher.isScanning && launcher.items.isEmpty {
                VStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("正在扫描 Apps 与 Chrome Apps…")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if filteredInstalledApps.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "square.grid.2x2")
                        .font(.system(size: 22))
                        .foregroundStyle(.secondary)
                    Text(searchText.isEmpty ? "该分类下暂无应用" : "未找到匹配的 App")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                let _ = launcher.iconRevision
                let runningPaths = monitor.runningBundlePaths
                ScrollView {
                    if appsViewMode == .grid {
                        let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 4)
                        LazyVGrid(columns: columns, spacing: 10) {
                            ForEach(filteredInstalledApps) { item in
                                let canToggleLogin = AppLoginItemsHelper.canToggleLoginItem(bundleURL: item.url)
                                let canUninstall = AppLoginItemsHelper.canUninstall(bundleURL: item.url)
                                InstalledAppGridTile(
                                    item: item,
                                    icon: launcher.icon(for: item),
                                    isRunning: runningPaths.contains(item.id),
                                    isLoginItemEnabled: loginItems.isEnabled(for: item.url),
                                    isLoginItemPending: loginItems.isPending(for: item.url),
                                    canToggleLoginItem: canToggleLogin,
                                    canUninstall: canUninstall,
                                    onOpen: {
                                        launcher.openApp(item) { message, isError in
                                            monitor.showBanner(message, isError: isError)
                                        }
                                    },
                                    onToggleLoginItem: {
                                        loginItems.toggle(bundleURL: item.url, name: item.name) { message, isError in
                                            monitor.showBanner(message, isError: isError)
                                        }
                                    },
                                    onRevealInFinder: {
                                        launcher.revealInFinder(item) { message, isError in
                                            monitor.showBanner(message, isError: isError)
                                        }
                                    },
                                    onCopyPath: {
                                        launcher.copyPath(item) { message, isError in
                                            monitor.showBanner(message, isError: isError)
                                        }
                                    },
                                    onUninstall: {
                                        let runningPID = monitor.items.first(where: { $0.bundleURL?.standardizedFileURL == item.url.standardizedFileURL })?.pid
                                        controller.uninstallApp(name: item.name, bundleURL: item.url, runningPID: runningPID)
                                    }
                                )
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.top, 4)
                        .padding(.bottom, 8)
                    } else {
                        LazyVStack(spacing: 3) {
                            ForEach(filteredInstalledApps) { item in
                                let canToggleLogin = AppLoginItemsHelper.canToggleLoginItem(bundleURL: item.url)
                                let canUninstall = AppLoginItemsHelper.canUninstall(bundleURL: item.url)
                                InstalledAppRowView(
                                    item: item,
                                    icon: launcher.icon(for: item),
                                    isRunning: runningPaths.contains(item.id),
                                    isLoginItemEnabled: loginItems.isEnabled(for: item.url),
                                    isLoginItemPending: loginItems.isPending(for: item.url),
                                    canToggleLoginItem: canToggleLogin,
                                    canUninstall: canUninstall,
                                    onOpen: {
                                        launcher.openApp(item) { message, isError in
                                            monitor.showBanner(message, isError: isError)
                                        }
                                    },
                                    onToggleLoginItem: {
                                        loginItems.toggle(bundleURL: item.url, name: item.name) { message, isError in
                                            monitor.showBanner(message, isError: isError)
                                        }
                                    },
                                    onRevealInFinder: {
                                        launcher.revealInFinder(item) { message, isError in
                                            monitor.showBanner(message, isError: isError)
                                        }
                                    },
                                    onCopyPath: {
                                        launcher.copyPath(item) { message, isError in
                                            monitor.showBanner(message, isError: isError)
                                        }
                                    },
                                    onUninstall: {
                                        let runningPID = monitor.items.first(where: { $0.bundleURL?.standardizedFileURL == item.url.standardizedFileURL })?.pid
                                        controller.uninstallApp(name: item.name, bundleURL: item.url, runningPID: runningPID)
                                    }
                                )
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.bottom, 6)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var bulkActionBar: some View {
        Group {
            if let scope = pendingBulkQuit {
                let targets = AppItem.targets(for: scope, in: monitor.items, excluding: monitor.lockedKeys)
                let skippedLocked = monitor.lockedCount(for: scope)
                VStack(alignment: .leading, spacing: 6) {
                    let isRedScope = (scope == .allApps || scope == .everything)
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(isRedScope ? Color.red : Color.accentColor)
                        Text(
                            scope == .everything
                                ? (targets.isEmpty
                                    ? "关闭全部 Finder 窗口？"
                                    : "退出 \(targets.count) 个软件/网页并关 Finder 窗口？")
                                : "退出全部 \(targets.count) 个\(scope.unitName)？"
                        )
                            .font(.system(size: 11, weight: .semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.9)
                        Spacer()
                        if skippedLocked > 0 {
                            HStack(spacing: 2.5) {
                                Image(systemName: "lock.fill")
                                    .font(.system(size: 8.5))
                                Text("跳过 \(skippedLocked)")
                                    .font(.system(size: 9.5, weight: .medium))
                            }
                            .foregroundStyle(Color.orange)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(Color.orange.opacity(0.14))
                            .clipShape(Capsule())
                        }
                    }

                    if !targets.isEmpty && (scope == .allWeb || scope == .aiApps || targets.count <= 3) {
                        let preview = targets.prefix(4).map(\.name).joined(separator: "、")
                        let suffix = targets.count > 4 ? " 等" : ""
                        Text("\(preview)\(suffix)")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }

                    HStack(spacing: 6) {
                        Button("取消") {
                            pendingBulkQuit = nil
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Color.primary.opacity(0.08))
                        )

                        Spacer()

                        Button("强制退出") {
                            pendingBulkQuit = nil
                            monitor.terminateAll(scope: scope, force: true)
                        }
                        .buttonStyle(.plain)
                        .keyboardShortcut(.defaultAction)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Color.red.opacity(0.84))
                        )
                        .help("立即强制结束全部目标进程")
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.primary.opacity(0.07))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(
                                    ((scope == .allApps || scope == .everything) ? Color.red : Color.accentColor).opacity(0.32),
                                    lineWidth: 0.75
                                )
                        )
                )
            } else {
                let lockedApps = monitor.lockedCount(for: .allApps)
                let lockedWeb = monitor.lockedCount(for: .allWeb)
                let lockedAI = monitor.lockedCount(for: .aiApps)
                VStack(spacing: 5) {
                    HStack(spacing: 5) {
                        BulkQuitPillButton(
                            title: "全部软件",
                            count: allAppTargets.count,
                            systemName: "square.stack.3d.up.slash",
                            tint: .red,
                            isEnabled: !allAppTargets.isEmpty && !monitor.isBatchTerminating,
                            helpText: lockedApps > 0
                                ? "批量退出除 Finder 和 \(lockedApps) 个锁定项外的全部运行中应用"
                                : "批量退出除 Finder 外的全部运行中应用"
                        ) {
                            pendingBulkQuit = .allApps
                        }

                        BulkQuitPillButton(
                            title: "全部网页",
                            count: allWebTargets.count,
                            systemName: "globe",
                            tint: .accentColor,
                            isEnabled: !allWebTargets.isEmpty && !monitor.isBatchTerminating,
                            helpText: lockedWeb > 0
                                ? "批量退出除 \(lockedWeb) 个锁定项外的全部浏览器及独立网页应用"
                                : "批量退出全部浏览器及独立网页应用"
                        ) {
                            pendingBulkQuit = .allWeb
                        }

                        BulkQuitPillButton(
                            title: "全部 AI",
                            count: allAITargets.count,
                            systemName: "sparkles",
                            tint: .purple,
                            isEnabled: !allAITargets.isEmpty && !monitor.isBatchTerminating,
                            helpText: lockedAI > 0
                                ? "批量退出除 \(lockedAI) 个锁定项外的 Antigravity、ChatGPT、Claude、Orca、Muse 等 AI 应用"
                                : "批量退出 Antigravity、ChatGPT、Claude、Orca、Muse 等 AI 应用"
                        ) {
                            pendingBulkQuit = .aiApps
                        }
                    }

                    BulkQuitPillButton(
                        title: "关闭全部 App / 网页 / Finder 窗口",
                        count: allAppTargets.count,
                        systemName: "xmark.square.fill",
                        tint: .red,
                        isEnabled: !monitor.isBatchTerminating,
                        helpText: lockedApps > 0
                            ? "一键强制退出除 Finder 和 \(lockedApps) 个锁定项外的全部软件与网页应用，并关闭所有 Finder 窗口"
                            : "一键强制退出除 Finder 外的全部软件与网页应用，并关闭所有 Finder 窗口"
                    ) {
                        pendingBulkQuit = .everything
                    }
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 6)
        .animation(.easeOut(duration: 0.14), value: pendingBulkQuit)
    }

    private var appListSection: some View {
        let _ = launcher.iconRevision
        let unrunningMatches = matchingUnrunningInstalledApps
        return Group {
            if filteredItems.isEmpty && unrunningMatches.isEmpty {
                VStack(spacing: 6) {
                    if !trimmedSearchText.isEmpty && launcher.isScanning {
                        ProgressView()
                            .controlSize(.small)
                        Text("正在搜索已安装应用…")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    } else {
                        Image(systemName: "app.dashed")
                            .font(.system(size: 22))
                            .foregroundStyle(.secondary)
                        Text(searchText.isEmpty ? "没有可退出的桌面应用" : "未找到匹配应用")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    let currentItems = filteredItems
                    LazyVStack(spacing: 3) {
                        ForEach(Array(currentItems.enumerated()), id: \.element.id) { index, item in
                            let canToggleLogin = AppLoginItemsHelper.canToggleLoginItem(bundleURL: item.bundleURL)
                            let canUninstall = !item.isFinder && AppLoginItemsHelper.canUninstall(bundleURL: item.bundleURL)
                            let isPinned = monitor.isPinned(item)
                            let allowDragReorder = trimmedSearchText.isEmpty
                            let isDragging = draggingAppKey == item.lockKey
                            let rowOffsetY = visualDragOffset(for: item, at: index)
                            AppRowView(
                                item: item,
                                icon: monitor.icon(for: item),
                                isTerminating: monitor.terminatingPIDs.contains(item.pid),
                                isLocked: monitor.isLocked(item),
                                isPinned: isPinned,
                                isDragging: isDragging,
                                allowDragReorder: allowDragReorder,
                                isLoginItemEnabled: loginItems.isEnabled(for: item.bundleURL),
                                isLoginItemPending: loginItems.isPending(for: item.bundleURL),
                                canToggleLoginItem: canToggleLogin,
                                canUninstall: canUninstall,
                                hasCustomOrder: !monitor.customOrderKeys.isEmpty,
                                onActivate: {
                                    monitor.activate(item)
                                },
                                onToggleHidden: {
                                    monitor.toggleHidden(item)
                                },
                                onToggleLock: {
                                    monitor.toggleLock(item)
                                },
                                onTogglePin: {
                                    monitor.togglePin(item)
                                },
                                onResetOrder: {
                                    monitor.resetOrder()
                                },
                                onToggleLoginItem: {
                                    guard let bundleURL = item.bundleURL else { return }
                                    loginItems.toggle(bundleURL: bundleURL, name: item.name) { message, isError in
                                        monitor.showBanner(message, isError: isError)
                                    }
                                },
                                onRevealInFinder: {
                                    monitor.revealInFinder(item)
                                },
                                onRelaunch: {
                                    monitor.relaunch(item)
                                },
                                onCopyInfo: {
                                    monitor.copyInfo(item)
                                },
                                onCopyPID: {
                                    monitor.copyPID(item)
                                },
                                onForceQuit: {
                                    monitor.terminate(item, force: true)
                                },
                                onCloseAllFinderWindows: {
                                    monitor.closeAllFinderWindows()
                                },
                                onUninstall: {
                                    guard let bundleURL = item.bundleURL else { return }
                                    controller.uninstallApp(name: item.name, bundleURL: bundleURL, runningPID: item.pid)
                                },
                                onDragChanged: { translationY, _ in
                                    guard allowDragReorder else { return }
                                    if draggingAppKey == nil {
                                        draggingAppKey = item.lockKey
                                        dragStartIndex = index
                                        dragTargetIndex = index
                                        let measuredHeight = rowFrames[item.lockKey]?.height ?? 33
                                        dragRowPitch = max(28, measuredHeight + 3)
                                    }
                                    guard let start = dragStartIndex, dragRowPitch > 0 else { return }
                                    dragOffsetY = translationY

                                    let draggedPinned = monitor.pinnedKeys.contains(item.lockKey)
                                    let allowedIndices = currentItems.enumerated().compactMap { idx, candidate -> Int? in
                                        let candidatePinned = monitor.pinnedKeys.contains(candidate.lockKey)
                                        guard draggedPinned == candidatePinned else { return nil }
                                        return idx
                                    }
                                    guard let minIdx = allowedIndices.first, let maxIdx = allowedIndices.last else { return }

                                    let stepDelta = Int((translationY / dragRowPitch).rounded())
                                    let clampedTarget = min(max(start + stepDelta, minIdx), maxIdx)
                                    if clampedTarget != dragTargetIndex {
                                        withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                                            dragTargetIndex = clampedTarget
                                        }
                                    }
                                },
                                onDragEnded: {
                                    guard let draggedKey = draggingAppKey,
                                          let start = dragStartIndex,
                                          let target = dragTargetIndex else {
                                        dragOffsetY = 0
                                        draggingAppKey = nil
                                        dragStartIndex = nil
                                        dragTargetIndex = nil
                                        return
                                    }

                                    let finalOffset = CGFloat(target - start) * dragRowPitch
                                    let residual = dragOffsetY - finalOffset

                                    var transaction = Transaction()
                                    transaction.disablesAnimations = true
                                    withTransaction(transaction) {
                                        if target != start, currentItems.indices.contains(target) {
                                            monitor.moveApp(draggedKey: draggedKey, to: currentItems[target].lockKey)
                                        }
                                        dragStartIndex = nil
                                        dragTargetIndex = nil
                                        dragOffsetY = residual
                                    }

                                    withAnimation(.spring(response: 0.22, dampingFraction: 0.88)) {
                                        dragOffsetY = 0
                                        draggingAppKey = nil
                                    }
                                }
                            )
                            .background(
                                GeometryReader { geo in
                                    Color.clear.preference(
                                        key: AppRowFramePreferenceKey.self,
                                        value: [item.lockKey: geo.frame(in: .named("runningAppList"))]
                                    )
                                }
                            )
                            .offset(y: rowOffsetY)
                            .zIndex(isDragging ? 10 : 0)
                        }

                        if !unrunningMatches.isEmpty {
                            HStack(spacing: 6) {
                                Text("未运行 · 点击打开")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                Text("\(unrunningMatches.count)")
                                    .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 4.5)
                                    .padding(.vertical, 0.5)
                                    .background(Color.primary.opacity(0.08))
                                    .clipShape(Capsule())
                                Spacer()
                            }
                            .padding(.horizontal, 8)
                            .padding(.top, filteredItems.isEmpty ? 2 : 8)
                            .padding(.bottom, 2)

                            ForEach(unrunningMatches) { item in
                                let canToggleLogin = AppLoginItemsHelper.canToggleLoginItem(bundleURL: item.url)
                                let canUninstall = AppLoginItemsHelper.canUninstall(bundleURL: item.url)
                                InstalledAppRowView(
                                    item: item,
                                    icon: launcher.icon(for: item),
                                    isRunning: false,
                                    isLoginItemEnabled: loginItems.isEnabled(for: item.url),
                                    isLoginItemPending: loginItems.isPending(for: item.url),
                                    canToggleLoginItem: canToggleLogin,
                                    canUninstall: canUninstall,
                                    onOpen: {
                                        launcher.openApp(item) { message, isError in
                                            monitor.showBanner(message, isError: isError)
                                        }
                                    },
                                    onToggleLoginItem: {
                                        loginItems.toggle(bundleURL: item.url, name: item.name) { message, isError in
                                            monitor.showBanner(message, isError: isError)
                                        }
                                    },
                                    onRevealInFinder: {
                                        launcher.revealInFinder(item) { message, isError in
                                            monitor.showBanner(message, isError: isError)
                                        }
                                    },
                                    onCopyPath: {
                                        launcher.copyPath(item) { message, isError in
                                            monitor.showBanner(message, isError: isError)
                                        }
                                    },
                                    onUninstall: {
                                        controller.uninstallApp(name: item.name, bundleURL: item.url, runningPID: nil)
                                    }
                                )
                            }
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 6)
                    .coordinateSpace(name: "runningAppList")
                    .onPreferenceChange(AppRowFramePreferenceKey.self) { nextFrames in
                        rowFrames = nextFrames
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func visualDragOffset(for item: AppItem, at index: Int) -> CGFloat {
        guard let draggingAppKey else { return 0 }
        if item.lockKey == draggingAppKey {
            return dragOffsetY
        }
        guard let start = dragStartIndex, let target = dragTargetIndex else {
            return 0
        }
        if start < target && index > start && index <= target {
            return -dragRowPitch
        }
        if target < start && index >= target && index < start {
            return dragRowPitch
        }
        return 0
    }

    @ViewBuilder
    private var statusStrip: some View {
        if let message = controller.launchError ?? monitor.bannerMessage {
            let isError = controller.launchError != nil || monitor.isBannerError
            HStack(spacing: 6) {
                Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                    .font(.system(size: 10))
                Text(message)
                    .font(.system(size: 11))
                    .lineLimit(1)
                Spacer()
            }
            .foregroundStyle(isError ? Color.orange : Color.secondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(Color.primary.opacity(0.06))
        }
    }

    private var footerBar: some View {
        HStack(spacing: 10) {
            Toggle(
                isOn: Binding(
                    get: { controller.launchAtLogin },
                    set: { controller.setLaunchAtLogin($0) }
                )
            ) {
                Text("开机自启")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .toggleStyle(.switch)
            .controlSize(.mini)

            Spacer()

            HeaderIconButton(
                systemName: "square.grid.3x3.fill",
                helpText: controller.activeTab == .apps ? "返回强制退出列表" : "在面板内打开 Launchpad",
                isActive: controller.activeTab == .apps
            ) {
                controller.toggleAppsTab()
            }

            Menu {
                Button {
                    controller.showLaunchpad()
                } label: {
                    Label("打开 Launchpad", systemImage: "square.grid.3x3.fill")
                }
                Button {
                    controller.toggleAppsTab()
                } label: {
                    Label(
                        controller.activeTab == .apps ? "返回强制退出列表" : "在面板内浏览 / 搜索 Apps…",
                        systemImage: controller.activeTab == .apps ? "bolt.circle" : "square.grid.2x2"
                    )
                }
                Divider()
                ForEach(launcher.folders) { folder in
                    Button {
                        controller.openAppFolder(folder)
                    } label: {
                        Label(
                            "\(folder.title) (\(folder.appCount))",
                            systemImage: folder.category == .applications ? "folder" : "globe"
                        )
                    }
                }
            } label: {
                Image(systemName: "folder")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("快速打开 Chrome Apps / Applications 文件夹")

            HeaderIconButton(
                systemName: "waveform.path.ecg",
                helpText: "打开活动监视器"
            ) {
                controller.openActivityMonitor()
            }

            HeaderIconButton(
                systemName: "arrow.counterclockwise",
                helpText: "重置窗口位置"
            ) {
                controller.resetPosition()
            }

            HeaderIconButton(
                systemName: "power",
                helpText: "退出 ForceQuitHUD"
            ) {
                controller.quitApp()
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 34)
    }
}

private struct AppRowFramePreferenceKey: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]

    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

private struct AppRowView: View {
    let item: AppItem
    let icon: NSImage
    let isTerminating: Bool
    let isLocked: Bool
    let isPinned: Bool
    let isDragging: Bool
    let allowDragReorder: Bool
    let isLoginItemEnabled: Bool
    let isLoginItemPending: Bool
    let canToggleLoginItem: Bool
    let canUninstall: Bool
    let hasCustomOrder: Bool
    let onActivate: () -> Void
    let onToggleHidden: () -> Void
    let onToggleLock: () -> Void
    let onTogglePin: () -> Void
    let onResetOrder: () -> Void
    let onToggleLoginItem: () -> Void
    let onRevealInFinder: () -> Void
    let onRelaunch: () -> Void
    let onCopyInfo: () -> Void
    let onCopyPID: () -> Void
    let onForceQuit: () -> Void
    let onCloseAllFinderWindows: () -> Void
    let onUninstall: () -> Void
    let onDragChanged: (CGFloat, CGFloat) -> Void
    let onDragEnded: () -> Void

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                if allowDragReorder && (isHovered || isDragging) {
                    Image(systemName: "line.3.horizontal")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(isDragging ? Color.accentColor : Color.secondary.opacity(0.6))
                        .frame(width: 10)
                        .transition(.opacity)
                }

                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 22, height: 22)
                    .opacity(item.isHidden ? 0.55 : 1.0)

                HStack(spacing: 5) {
                    Text(item.name)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(item.isHidden ? .secondary : .primary)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    if isPinned {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(Color.accentColor.opacity(0.95))
                            .help("已置顶（右键可取消置顶，拖动可排序）")
                    }

                    if item.isActive {
                        Circle()
                            .fill(Color.green.opacity(0.85))
                            .frame(width: 5, height: 5)
                            .help("当前前台应用")
                    }

                    if isLocked {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(Color.orange.opacity(0.95))
                            .help("已锁定（不会被单个或批量退出）")
                    } else if item.isHidden {
                        Image(systemName: "eye.slash")
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(.secondary.opacity(0.8))
                            .help("已隐藏")
                    } else if isHovered {
                        Image(systemName: "arrow.up.forward")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.secondary.opacity(0.75))
                    }
                }

                Spacer(minLength: 4)
            }
            .padding(.leading, 8)
            .padding(.vertical, 5.5)
            .contentShape(Rectangle())
            .onTapGesture(perform: onActivate)
            .gesture(
                DragGesture(minimumDistance: 5, coordinateSpace: .named("runningAppList"))
                    .onChanged { value in
                        onDragChanged(value.translation.height, value.location.y)
                    }
                    .onEnded { _ in
                        onDragEnded()
                    },
                including: allowDragReorder ? .all : .subviews
            )
            .help("点击切换到 \(item.name)，按住上下拖动排序，右键查看更多操作")

            if isTerminating {
                ProgressView()
                    .controlSize(.small)
                    .padding(.trailing, 4)
            } else if isLocked {
                Button(action: onToggleLock) {
                    HStack(spacing: 3) {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 9, weight: .semibold))
                        Text("已锁定")
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    .foregroundStyle(Color.orange.opacity(isHovered ? 1.0 : 0.92))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3.5)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.orange.opacity(isHovered ? 0.24 : 0.14))
                    )
                }
                .buttonStyle(.plain)
                .help("点击解除锁定")
            } else {
                if canToggleLoginItem && (isLoginItemEnabled || isLoginItemPending || isHovered) {
                    if isLoginItemPending {
                        ProgressView()
                            .controlSize(.mini)
                    } else {
                        Button(action: onToggleLoginItem) {
                            Image(systemName: isLoginItemEnabled ? "sunrise.fill" : "sunrise")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(isLoginItemEnabled ? Color.accentColor : Color.secondary)
                        }
                        .buttonStyle(.plain)
                        .help(isLoginItemEnabled ? "已开启开机自启，点击关闭" : "开启开机自启")
                    }
                }

                if isHovered && !item.isFinder {
                    Button(action: onToggleLock) {
                        Image(systemName: "lock.open")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("锁定（防止误退或批量退出）")
                }

                if item.isFinder {
                    Button(action: onCloseAllFinderWindows) {
                        Text("关窗")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(Color.primary.opacity(isHovered ? 1.0 : 0.85))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3.5)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(Color.primary.opacity(isHovered ? 0.16 : 0.08))
                            )
                    }
                    .buttonStyle(.plain)
                    .help("一键关闭所有打开的 Finder 窗口")
                }

                Button(action: onForceQuit) {
                    Text(item.isFinder ? "重启" : "强退")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(item.isFinder ? Color.primary : Color.white)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3.5)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(
                                    item.isFinder
                                        ? Color.primary.opacity(isHovered ? 0.18 : 0.10)
                                        : Color.red.opacity(isHovered ? 0.92 : 0.72)
                                )
                        )
                }
                .buttonStyle(.plain)
                .help(item.isFinder ? "重启 Finder" : "立即强制退出")
            }
        }
        .padding(.trailing, 8)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(
                    isDragging
                        ? Color.accentColor.opacity(0.20)
                        : Color.primary.opacity(isHovered ? 0.09 : 0.0)
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(
                    isDragging ? Color.accentColor.opacity(0.65) : Color.clear,
                    lineWidth: 1
                )
        )
        .scaleEffect(isDragging ? 1.02 : 1.0)
        .shadow(color: isDragging ? Color.black.opacity(0.28) : Color.clear, radius: 6, y: 2)
        .contentShape(Rectangle())
        .onHover { hovering in
            isHovered = hovering
        }
        .contextMenu {
            Button("切换到 \(item.name)", systemImage: "arrow.up.forward.app", action: onActivate)
            Button(
                item.isHidden ? "显示应用" : "隐藏应用",
                systemImage: item.isHidden ? "eye" : "eye.slash",
                action: onToggleHidden
            )
            Button(
                isPinned ? "取消置顶" : "置顶应用",
                systemImage: isPinned ? "pin.slash" : "pin",
                action: onTogglePin
            )
            if hasCustomOrder {
                Button("恢复默认排序", systemImage: "arrow.up.arrow.down", action: onResetOrder)
            }
            if !item.isFinder {
                Button(
                    isLocked ? "解除锁定" : "锁定（防退出）",
                    systemImage: isLocked ? "lock.open" : "lock.fill",
                    action: onToggleLock
                )
            }
            if canToggleLoginItem {
                Button(
                    isLoginItemEnabled ? "关闭开机自启" : "开启开机自启",
                    systemImage: isLoginItemEnabled ? "sunrise.fill" : "sunrise",
                    action: onToggleLoginItem
                )
            }
            Divider()
            if !isLocked {
                Button("重新启动", systemImage: "arrow.clockwise", action: onRelaunch)
            }
            Button("在 Finder 中显示", systemImage: "folder", action: onRevealInFinder)
            Menu("复制信息", systemImage: "doc.on.doc") {
                Button("复制全部信息（名称 / Bundle ID / PID）", action: onCopyInfo)
                Button("复制 PID (\(item.pid))", action: onCopyPID)
            }
            Divider()
            if item.isFinder {
                Button("关闭所有 Finder 窗口", systemImage: "xmark.square", action: onCloseAllFinderWindows)
                Button("重启 Finder", systemImage: "arrow.clockwise.circle", action: onForceQuit)
            } else if isLocked {
                Label("已锁定，解除锁定后才能退出", systemImage: "lock.fill")
            } else {
                Button("强制退出", systemImage: "xmark.circle.fill", role: .destructive, action: onForceQuit)
            }
            if canUninstall {
                Divider()
                Button("卸载 \(item.name)", systemImage: "trash", role: .destructive, action: onUninstall)
            }
        }
    }
}

private struct SystemMetricPill: View {
    enum Level {
        case normal
        case warning
        case critical
    }

    let systemName: String
    let label: String
    let value: String
    let level: Level
    let helpText: String
    let action: () -> Void

    @State private var isHovered = false

    private var tint: Color {
        switch level {
        case .normal: return .primary
        case .warning: return .orange
        case .critical: return .red
        }
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 3.5) {
                Image(systemName: systemName)
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(level == .normal ? Color.secondary : tint)
                Text(label)
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Text(value)
                    .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(level == .normal ? Color.primary.opacity(0.92) : tint)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 5)
            .padding(.vertical, 3.5)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(
                        level == .normal
                            ? Color.primary.opacity(isHovered ? 0.11 : 0.06)
                            : tint.opacity(isHovered ? 0.22 : 0.14)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(
                        level == .normal
                            ? Color.white.opacity(isHovered ? 0.14 : 0.06)
                            : tint.opacity(0.32),
                        lineWidth: 0.5
                    )
            )
        }
        .buttonStyle(.plain)
        .help(helpText)
        .onHover { hovering in
            isHovered = hovering
        }
    }
}

private struct BulkQuitPillButton: View {
    let title: String
    let count: Int
    let systemName: String
    let tint: Color
    let isEnabled: Bool
    let helpText: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: systemName)
                    .font(.system(size: 10, weight: .semibold))
                Text(title)
                    .font(.system(size: 10.5, weight: .medium))
                    .lineLimit(1)
                Text("\(count)")
                    .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                    .padding(.horizontal, 4.5)
                    .padding(.vertical, 0.5)
                    .background(Color.primary.opacity(isEnabled ? 0.10 : 0.05))
                    .clipShape(Capsule())
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 6)
            .padding(.vertical, 4.5)
            .foregroundStyle(isEnabled ? (tint == .red ? Color.red.opacity(0.95) : tint) : Color.secondary.opacity(0.6))
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(tint.opacity(isEnabled ? (isHovered ? 0.19 : 0.10) : 0.04))
            )
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .help(helpText)
        .onHover { hovering in
            isHovered = hovering
        }
    }
}

private struct HeaderIconButton: View {
    let systemName: String
    let helpText: String
    var isActive: Bool = false
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(isActive ? Color.accentColor : (isHovered ? .primary : .secondary))
                .frame(width: 22, height: 22)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(
                            isActive
                                ? Color.accentColor.opacity(0.18)
                                : Color.primary.opacity(isHovered ? 0.12 : 0.0)
                        )
                )
        }
        .buttonStyle(.plain)
        .help(helpText)
        .onHover { hovering in
            isHovered = hovering
        }
    }
}

private struct CategoryChipButton: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 10, weight: isSelected ? .semibold : .medium))
                .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 2.5)
                .background(
                    Capsule()
                        .fill(isSelected ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.06))
                )
        }
        .buttonStyle(.plain)
    }
}

private struct InstalledAppGridTile: View {
    let item: InstalledAppItem
    let icon: NSImage
    let isRunning: Bool
    let isLoginItemEnabled: Bool
    let isLoginItemPending: Bool
    let canToggleLoginItem: Bool
    let canUninstall: Bool
    let onOpen: () -> Void
    let onToggleLoginItem: () -> Void
    let onRevealInFinder: () -> Void
    let onCopyPath: () -> Void
    let onUninstall: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: onOpen) {
            VStack(spacing: 4) {
                ZStack(alignment: .bottomTrailing) {
                    Image(nsImage: icon)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 44, height: 44)
                        .scaleEffect(isHovered ? 1.06 : 1.0)
                        .animation(.easeOut(duration: 0.12), value: isHovered)

                    if isRunning {
                        Circle()
                            .fill(Color.green.opacity(0.95))
                            .frame(width: 7, height: 7)
                            .overlay(Circle().stroke(Color.black.opacity(0.35), lineWidth: 1))
                            .offset(x: 1, y: 1)
                    }
                }
                .frame(width: 46, height: 46)

                Text(item.name)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.primary.opacity(isHovered ? 1.0 : 0.88))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity)
            }
            .padding(.horizontal, 3)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(isHovered ? 0.11 : 0.0))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("\(item.name)（\(item.sourceLabel)）")
        .onHover { hovering in
            isHovered = hovering
        }
        .contextMenu {
            Button(isRunning ? "切换到 \(item.name)" : "打开 \(item.name)", systemImage: "arrow.up.forward.app", action: onOpen)
            if canToggleLoginItem {
                Button(
                    isLoginItemEnabled ? "关闭开机自启" : "开启开机自启",
                    systemImage: isLoginItemEnabled ? "sunrise.fill" : "sunrise",
                    action: onToggleLoginItem
                )
            }
            Button("在 Finder 中显示", systemImage: "folder", action: onRevealInFinder)
            Button("复制应用路径", systemImage: "doc.on.doc", action: onCopyPath)
            if canUninstall {
                Divider()
                Button("卸载 \(item.name)", systemImage: "trash", role: .destructive, action: onUninstall)
            }
        }
    }
}

private struct InstalledAppRowView: View {
    let item: InstalledAppItem
    let icon: NSImage
    let isRunning: Bool
    let isLoginItemEnabled: Bool
    let isLoginItemPending: Bool
    let canToggleLoginItem: Bool
    let canUninstall: Bool
    let onOpen: () -> Void
    let onToggleLoginItem: () -> Void
    let onRevealInFinder: () -> Void
    let onCopyPath: () -> Void
    let onUninstall: () -> Void

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 8) {
            Button(action: onOpen) {
                HStack(spacing: 8) {
                    Image(nsImage: icon)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 22, height: 22)

                    HStack(spacing: 5) {
                        Text(item.name)
                            .font(.system(size: 12.5, weight: .medium))
                            .lineLimit(1)
                            .truncationMode(.tail)

                        if isRunning {
                            Circle()
                                .fill(Color.green.opacity(0.85))
                                .frame(width: 5, height: 5)
                                .help("正在运行，点击切换")
                        }
                    }

                    Spacer(minLength: 4)
                }
                .padding(.leading, 8)
                .padding(.vertical, 5.5)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("点击打开 \(item.name)（\(item.sourceLabel)）")

            if canToggleLoginItem && (isLoginItemEnabled || isLoginItemPending || isHovered) {
                if isLoginItemPending {
                    ProgressView()
                        .controlSize(.mini)
                } else {
                    Button(action: onToggleLoginItem) {
                        Image(systemName: isLoginItemEnabled ? "sunrise.fill" : "sunrise")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(isLoginItemEnabled ? Color.accentColor : Color.secondary)
                    }
                    .buttonStyle(.plain)
                    .help(isLoginItemEnabled ? "已开启开机自启，点击关闭" : "开启开机自启")
                }
            }

            if isHovered {
                Button(action: onRevealInFinder) {
                    Image(systemName: "folder")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("在 Finder 中显示")
            }

            Button(action: onOpen) {
                Text(isRunning ? "切换" : "打开")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(isRunning ? Color.green : Color.accentColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(
                                (isRunning ? Color.green : Color.accentColor)
                                    .opacity(isHovered ? 0.22 : 0.12)
                            )
                    )
            }
            .buttonStyle(.plain)
        }
        .padding(.trailing, 8)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(isHovered ? 0.09 : 0.0))
        )
        .contentShape(Rectangle())
        .onHover { hovering in
            isHovered = hovering
        }
        .contextMenu {
            Button(isRunning ? "切换到 \(item.name)" : "打开 \(item.name)", systemImage: "arrow.up.forward.app", action: onOpen)
            if canToggleLoginItem {
                Button(
                    isLoginItemEnabled ? "关闭开机自启" : "开启开机自启",
                    systemImage: isLoginItemEnabled ? "sunrise.fill" : "sunrise",
                    action: onToggleLoginItem
                )
            }
            Button("在 Finder 中显示", systemImage: "folder", action: onRevealInFinder)
            Button("复制应用路径", systemImage: "doc.on.doc", action: onCopyPath)
            if canUninstall {
                Divider()
                Button("卸载 \(item.name)", systemImage: "trash", role: .destructive, action: onUninstall)
            }
        }
    }
}
