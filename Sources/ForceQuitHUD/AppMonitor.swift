import AppKit
import Combine
import ForceQuitHUDCore
import Foundation

@MainActor
final class AppMonitor: ObservableObject {
    @Published private(set) var items: [AppItem] = []
    @Published private(set) var runningBundlePaths: Set<String> = []
    @Published private(set) var icons: [pid_t: NSImage] = [:]
    @Published private(set) var terminatingPIDs: Set<pid_t> = []
    @Published private(set) var isBatchTerminating: Bool = false
    @Published private(set) var lockedKeys: Set<String> = []
    @Published private(set) var pinnedKeys: [String] = []
    @Published private(set) var customOrderKeys: [String] = []
    @Published var bannerMessage: String?
    @Published var isBannerError: Bool = false

    private static let lockedKeysDefaultsKey = "ForceQuitHUD.lockedAppKeys"
    private static let pinnedKeysDefaultsKey = "ForceQuitHUD.pinnedAppKeys"
    private static let customOrderKeysDefaultsKey = "ForceQuitHUD.customAppOrderKeys"
    private let defaults = UserDefaults.standard

    var allAppTargets: [AppItem] {
        AppItem.targets(for: .allApps, in: items, excluding: lockedKeys)
    }

    var allWebTargets: [AppItem] {
        AppItem.targets(for: .allWeb, in: items, excluding: lockedKeys)
    }

    var allAITargets: [AppItem] {
        AppItem.targets(for: .aiApps, in: items, excluding: lockedKeys)
    }

    func lockedCount(for scope: BulkQuitScope) -> Int {
        AppItem.targets(for: scope, in: items)
            .filter { lockedKeys.contains($0.lockKey) }
            .count
    }

    func isLocked(_ item: AppItem) -> Bool {
        !item.isFinder && lockedKeys.contains(item.lockKey)
    }

    func toggleLock(_ item: AppItem) {
        guard !item.isFinder else { return }
        let key = item.lockKey
        if lockedKeys.contains(key) {
            lockedKeys.remove(key)
            saveLockedKeys()
            showBanner("已解锁 \(item.name)", isError: false)
        } else {
            lockedKeys.insert(key)
            saveLockedKeys()
            showBanner("已锁定 \(item.name)（防止退出）", isError: false)
        }
    }

    func unlockAll() {
        let count = lockedKeys.count
        guard count > 0 else { return }
        lockedKeys.removeAll()
        saveLockedKeys()
        showBanner("已解锁全部 \(count) 个锁定项", isError: false)
    }

    private func saveLockedKeys() {
        defaults.set(Array(lockedKeys).sorted(), forKey: Self.lockedKeysDefaultsKey)
    }

    func isPinned(_ item: AppItem) -> Bool {
        pinnedKeys.contains(item.lockKey)
    }

    func togglePin(_ item: AppItem) {
        let key = item.lockKey
        if let idx = pinnedKeys.firstIndex(of: key) {
            pinnedKeys.remove(at: idx)
            savePinnedKeys()
            applySort()
            showBanner("已取消置顶 \(item.name)", isError: false)
        } else {
            pinnedKeys.insert(key, at: 0)
            savePinnedKeys()
            applySort()
            showBanner("已置顶 \(item.name)", isError: false)
        }
    }

    func moveApp(draggedKey: String, to targetKey: String) {
        guard draggedKey != targetKey else { return }
        let draggedIsPinned = pinnedKeys.contains(draggedKey)
        let targetIsPinned = pinnedKeys.contains(targetKey)

        if draggedIsPinned && targetIsPinned {
            pinnedKeys = AppItem.reorderedKeys(pinnedKeys, moving: draggedKey, to: targetKey)
            savePinnedKeys()
            applySort()
            return
        }

        if !draggedIsPinned && !targetIsPinned {
            // Merge current visible unpinned keys (including Finder) into customOrderKeys so drag order sticks immediately.
            var merged = customOrderKeys
            for item in items where !pinnedKeys.contains(item.lockKey) {
                if !merged.contains(item.lockKey) {
                    merged.append(item.lockKey)
                }
            }
            let reordered = AppItem.reorderedKeys(merged, moving: draggedKey, to: targetKey)
            customOrderKeys = reordered
            saveCustomOrderKeys()
            applySort()
            return
        }
    }

    func resetOrder() {
        customOrderKeys.removeAll()
        saveCustomOrderKeys()
        applySort()
        showBanner("已恢复默认应用排序", isError: false)
    }

    private func applySort() {
        let sorted = AppItem.sort(items, pinnedKeys: pinnedKeys, customOrderKeys: customOrderKeys)
        if sorted != items {
            items = sorted
        }
    }

    private func savePinnedKeys() {
        defaults.set(pinnedKeys, forKey: Self.pinnedKeysDefaultsKey)
    }

    private func saveCustomOrderKeys() {
        defaults.set(customOrderKeys, forKey: Self.customOrderKeysDefaultsKey)
    }

    private var workspaceObservers: [NSObjectProtocol] = []
    private var refreshTimerTask: Task<Void, Never>?
    private var bannerDismissTask: Task<Void, Never>?
    private let selfPID = ProcessInfo.processInfo.processIdentifier

    init() {
        let saved = defaults.stringArray(forKey: Self.lockedKeysDefaultsKey) ?? []
        self.lockedKeys = Set(saved)
        self.pinnedKeys = defaults.stringArray(forKey: Self.pinnedKeysDefaultsKey) ?? []
        self.customOrderKeys = defaults.stringArray(forKey: Self.customOrderKeysDefaultsKey) ?? []
        refresh()
        startObserving()
    }

    func stopObserving() {
        let nc = NSWorkspace.shared.notificationCenter
        for observer in workspaceObservers {
            nc.removeObserver(observer)
        }
        workspaceObservers.removeAll()
        refreshTimerTask?.cancel()
        refreshTimerTask = nil
    }

    func refresh() {
        let running = NSWorkspace.shared.runningApplications
        var nextItems: [AppItem] = []
        var nextIcons: [pid_t: NSImage] = [:]
        var nextBundlePaths: Set<String> = []

        let fallbackIcon = NSWorkspace.shared.icon(for: .applicationBundle)

        for app in running {
            let pid = app.processIdentifier
            guard pid != selfPID, pid > 0 else { continue }
            guard app.activationPolicy == .regular else { continue }

            let displayName = app.localizedName?.trimmingCharacters(in: .whitespacesAndNewlines)
            let name = (displayName?.isEmpty == false) ? displayName! : "PID \(pid)"

            if let path = app.bundleURL?.standardizedFileURL.path {
                nextBundlePaths.insert(path)
            }
            let isWeb = AppItem.isBrowserOrWebApp(
                bundleIdentifier: app.bundleIdentifier,
                bundleURL: app.bundleURL
            )
            let isAI = AppItem.isAIApp(
                name: name,
                bundleIdentifier: app.bundleIdentifier,
                bundleURL: app.bundleURL
            )
            let item = AppItem(
                pid: pid,
                name: name,
                bundleIdentifier: app.bundleIdentifier,
                bundleURL: app.bundleURL?.standardizedFileURL,
                isActive: app.isActive,
                isHidden: app.isHidden,
                isFinishedLaunching: app.isFinishedLaunching,
                isWeb: isWeb,
                isAI: isAI
            )
            nextItems.append(item)
            nextIcons[pid] = icons[pid] ?? app.icon ?? fallbackIcon
        }

        // Publish only real changes: this runs every few seconds and each publish re-renders the list.
        let sorted = AppItem.sort(nextItems, pinnedKeys: pinnedKeys, customOrderKeys: customOrderKeys)
        if sorted != items {
            items = sorted
        }
        if nextBundlePaths != runningBundlePaths {
            runningBundlePaths = nextBundlePaths
        }
        if Set(nextIcons.keys) != Set(icons.keys) {
            icons = nextIcons
        }
    }

    func icon(for item: AppItem) -> NSImage {
        icons[item.pid] ?? NSWorkspace.shared.icon(for: .applicationBundle)
    }

    /// Activates and brings the target application (and its minimized or closed windows) to the foreground.
    func activate(_ item: AppItem) {
        let appName = item.name
        let pid = item.pid
        let fallbackURL = item.bundleURL
        Task { @MainActor [weak self] in
            let outcome = await AppActivator.activateRunningApp(pid: pid, fallbackBundleURL: fallbackURL)
            guard let self else { return }
            self.refresh()
            switch outcome {
            case .activated:
                self.showBanner("已切换到 \(appName)", isError: false)
            case .exited:
                self.showBanner("\(appName) 已退出", isError: true)
            case .failed(let reason):
                self.showBanner("切换失败: \(reason)", isError: true)
            }
        }
    }

    func toggleHidden(_ item: AppItem) {
        guard let app = NSRunningApplication(processIdentifier: item.pid), !app.isTerminated else {
            refresh()
            return
        }
        let wasHidden = app.isHidden
        let ok = wasHidden ? app.unhide() : app.hide()
        refresh()
        if ok {
            showBanner("\(wasHidden ? "已显示" : "已隐藏") \(item.name)", isError: false)
        } else {
            showBanner("无法\(wasHidden ? "显示" : "隐藏") \(item.name)", isError: true)
        }
    }

    func revealInFinder(_ item: AppItem) {
        guard let app = NSRunningApplication(processIdentifier: item.pid),
              let bundleURL = app.bundleURL else {
            showBanner("无法定位 \(item.name) 的应用路径", isError: true)
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting([bundleURL])
        showBanner("已在 Finder 中显示 \(item.name)", isError: false)
    }

    private func closeFinderWindowsCount() async -> Result<Int, Error> {
        await Task.detached(priority: .userInitiated) { () -> Result<Int, Error> in
            let script = """
            tell application "Finder"
                set winCount to count of windows
                if winCount > 0 then
                    close every window
                end if
                return winCount
            end tell
            """
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = ["-e", script]

            let outPipe = Pipe()
            let errPipe = Pipe()
            process.standardOutput = outPipe
            process.standardError = errPipe

            do {
                try process.run()
                process.waitUntilExit()
            } catch {
                return .failure(error)
            }

            if process.terminationStatus == 0 {
                let out = String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? "0"
                return .success(Int(out) ?? 0)
            } else {
                let err = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? "未知错误"
                return .failure(NSError(
                    domain: "ForceQuitHUD.Finder",
                    code: Int(process.terminationStatus),
                    userInfo: [NSLocalizedDescriptionKey: err]
                ))
            }
        }.value
    }

    func closeAllFinderWindows() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            let result = await self.closeFinderWindowsCount()
            switch result {
            case .success(let count):
                if count > 0 {
                    self.showBanner("已关闭 \(count) 个 Finder 窗口", isError: false)
                } else {
                    self.showBanner("当前没有打开的 Finder 窗口", isError: false)
                }
            case .failure(let error):
                self.showBanner("关闭 Finder 窗口失败: \(error.localizedDescription)", isError: true)
            }
        }
    }

    func copyInfo(_ item: AppItem) {
        let bundleID = item.bundleIdentifier ?? "无"
        let text = "\(item.name)\nBundle ID: \(bundleID)\nPID: \(item.pid)"
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        showBanner("已复制 \(item.name) 信息 (PID \(item.pid))", isError: false)
    }

    func copyPID(_ item: AppItem) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString("\(item.pid)", forType: .string)
        showBanner("已复制 PID: \(item.pid)", isError: false)
    }

    func relaunch(_ item: AppItem) {
        guard !isLocked(item) else {
            showBanner("\(item.name) 已锁定，请先解锁", isError: true)
            return
        }
        guard !terminatingPIDs.contains(item.pid) else { return }
        guard let app = NSRunningApplication(processIdentifier: item.pid),
              let bundleURL = app.bundleURL else {
            showBanner("无法定位 \(item.name) 的应用路径", isError: true)
            return
        }

        if item.isFinder {
            terminate(item, force: true)
            return
        }

        terminatingPIDs.insert(item.pid)
        Task { @MainActor [weak self] in
            let result = await ProcessTerminator.terminate(pid: item.pid, force: true)
            guard let self else { return }
            self.terminatingPIDs.remove(item.pid)

            if let errorMessage = result.userMessage {
                self.refresh()
                self.showBanner(errorMessage, isError: true)
                return
            }

            try? await Task.sleep(for: .milliseconds(250))
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            do {
                _ = try await NSWorkspace.shared.openApplication(at: bundleURL, configuration: config)
                self.refresh()
                self.showBanner("已重启 \(item.name)", isError: false)
            } catch {
                self.refresh()
                self.showBanner("重启失败: \(error.localizedDescription)", isError: true)
            }
        }
    }

    func terminate(_ item: AppItem, force: Bool) {
        guard !isLocked(item) else {
            showBanner("\(item.name) 已锁定，请先解锁", isError: true)
            return
        }
        guard !terminatingPIDs.contains(item.pid) else { return }
        terminatingPIDs.insert(item.pid)

        Task { @MainActor [weak self] in
            let result = await ProcessTerminator.terminate(pid: item.pid, force: force)
            guard let self else { return }
            self.terminatingPIDs.remove(item.pid)
            self.refresh()

            if let errorMessage = result.userMessage {
                self.showBanner(errorMessage, isError: true)
            } else if item.isFinder {
                self.showBanner("已请求重启 Finder", isError: false)
            } else {
                let verb = force ? "已强制退出" : "已请求退出"
                self.showBanner("\(verb) \(item.name)", isError: false)
            }
        }
    }

    func terminateAll(scope: BulkQuitScope, force: Bool) {
        guard !isBatchTerminating else { return }
        let alsoCloseFinderWindows = (scope == .everything)
        let skippedLocked = lockedCount(for: scope)
        let targets = AppItem.targets(for: scope, in: items, excluding: lockedKeys)
            .filter { !terminatingPIDs.contains($0.pid) }

        if targets.isEmpty {
            if alsoCloseFinderWindows {
                isBatchTerminating = true
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    let finderResult = await self.closeFinderWindowsCount()
                    self.isBatchTerminating = false
                    self.refresh()
                    let skippedSuffix = skippedLocked > 0 ? "（已跳过 \(skippedLocked) 个锁定）" : ""
                    switch finderResult {
                    case .success(let count):
                        if count > 0 {
                            self.showBanner("已关闭 \(count) 个 Finder 窗口\(skippedSuffix)", isError: false)
                        } else if skippedLocked > 0 {
                            self.showBanner("全部 \(skippedLocked) 个软件已锁定，无 Finder 窗口", isError: false)
                        } else {
                            self.showBanner("没有可退出的软件或 Finder 窗口", isError: false)
                        }
                    case .failure(let error):
                        self.showBanner("关闭 Finder 窗口失败: \(error.localizedDescription)\(skippedSuffix)", isError: true)
                    }
                }
                return
            }

            if skippedLocked > 0 {
                showBanner("全部 \(skippedLocked) 个\(scope.unitName)均已锁定", isError: false)
            } else {
                showBanner("没有可退出的\(scope.unitName)", isError: false)
            }
            return
        }

        isBatchTerminating = true
        for item in targets {
            terminatingPIDs.insert(item.pid)
        }

        Task { @MainActor [weak self] in
            let finderTask: Task<Result<Int, Error>, Never>? = alsoCloseFinderWindows
                ? Task { [weak self] in
                    guard let self else { return .success(0) }
                    return await self.closeFinderWindowsCount()
                }
                : nil

            let results = await withTaskGroup(of: (pid_t, TerminationResult).self) { group in
                for item in targets {
                    let pid = item.pid
                    group.addTask {
                        let result = await ProcessTerminator.terminate(pid: pid, force: force)
                        return (pid, result)
                    }
                }
                var collected: [(pid_t, TerminationResult)] = []
                collected.reserveCapacity(targets.count)
                for await pair in group {
                    collected.append(pair)
                }
                return collected
            }

            let finderResult = await finderTask?.value

            guard let self else { return }
            for (pid, _) in results {
                self.terminatingPIDs.remove(pid)
            }
            self.isBatchTerminating = false
            self.refresh()

            let failedCount = results.filter { $0.1.userMessage != nil }.count
            let succeededCount = results.count - failedCount
            let verb = force ? "已强制退出" : "已请求退出"
            let skippedSuffix = skippedLocked > 0 ? "（已跳过 \(skippedLocked) 个锁定）" : ""
            var message = failedCount > 0
                ? "\(verb) \(succeededCount) 个\(scope.unitName)，\(failedCount) 个失败"
                : "\(verb) \(succeededCount) 个\(scope.unitName)"
            var isError = failedCount > 0

            if let finderResult {
                switch finderResult {
                case .success(let count):
                    if count > 0 {
                        message += "，已关闭 \(count) 个 Finder 窗口"
                    } else {
                        message += "，无 Finder 窗口"
                    }
                case .failure(let error):
                    message += "，Finder 关窗失败: \(error.localizedDescription)"
                    isError = true
                }
            }

            self.showBanner("\(message)\(skippedSuffix)", isError: isError)
        }
    }

    func showBanner(_ message: String, isError: Bool) {
        bannerDismissTask?.cancel()
        bannerMessage = message
        isBannerError = isError

        bannerDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2.4))
            guard !Task.isCancelled else { return }
            self?.bannerMessage = nil
        }
    }

    private func startObserving() {
        let nc = NSWorkspace.shared.notificationCenter
        let names: [Notification.Name] = [
            NSWorkspace.didLaunchApplicationNotification,
            NSWorkspace.didTerminateApplicationNotification,
            NSWorkspace.didActivateApplicationNotification,
            NSWorkspace.didHideApplicationNotification,
            NSWorkspace.didUnhideApplicationNotification
        ]

        for name in names {
            let token = nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.refresh()
                }
            }
            workspaceObservers.append(token)
        }

        refreshTimerTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2.5))
                guard !Task.isCancelled else { break }
                self?.refresh()
            }
        }
    }
}
