import AppKit
import Combine
import ForceQuitHUDCore
import Foundation

@MainActor
final class AppMonitor: ObservableObject {
    @Published private(set) var items: [AppItem] = []
    @Published private(set) var icons: [pid_t: NSImage] = [:]
    @Published private(set) var terminatingPIDs: Set<pid_t> = []
    @Published var bannerMessage: String?
    @Published var isBannerError: Bool = false

    private var workspaceObservers: [NSObjectProtocol] = []
    private var refreshTimerTask: Task<Void, Never>?
    private var bannerDismissTask: Task<Void, Never>?
    private let selfPID = ProcessInfo.processInfo.processIdentifier

    init() {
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

        let fallbackIcon = NSWorkspace.shared.icon(for: .applicationBundle)

        for app in running {
            let pid = app.processIdentifier
            guard pid != selfPID, pid > 0 else { continue }
            guard app.activationPolicy == .regular else { continue }

            let displayName = app.localizedName?.trimmingCharacters(in: .whitespacesAndNewlines)
            let name = (displayName?.isEmpty == false) ? displayName! : "PID \(pid)"

            let item = AppItem(
                pid: pid,
                name: name,
                bundleIdentifier: app.bundleIdentifier,
                isActive: app.isActive,
                isHidden: app.isHidden,
                isFinishedLaunching: app.isFinishedLaunching
            )
            nextItems.append(item)
            nextIcons[pid] = icons[pid] ?? app.icon ?? fallbackIcon
        }

        // Publish only real changes: this runs every few seconds and each publish re-renders the list.
        let sorted = AppItem.sort(nextItems)
        if sorted != items {
            items = sorted
        }
        if Set(nextIcons.keys) != Set(icons.keys) {
            icons = nextIcons
        }
    }

    func icon(for item: AppItem) -> NSImage {
        icons[item.pid] ?? NSWorkspace.shared.icon(for: .applicationBundle)
    }

    func terminate(_ item: AppItem, force: Bool) {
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

    private func showBanner(_ message: String, isError: Bool) {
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
