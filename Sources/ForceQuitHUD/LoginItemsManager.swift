import AppKit
import ForceQuitHUDCore
import Foundation

/// Reads and updates macOS per-user Login Items ("Open at Login") via System Events.
@MainActor
final class LoginItemsManager: ObservableObject {
    @Published private(set) var enabledPaths: Set<String> = []
    @Published private(set) var pendingPaths: Set<String> = []
    @Published private(set) var isRefreshing = false

    init() {
        refresh()
    }

    func isEnabled(for bundleURL: URL?) -> Bool {
        guard let bundleURL else { return false }
        let normalized = AppLoginItemsHelper.normalizePath(bundleURL.path)
        return !normalized.isEmpty && enabledPaths.contains(normalized)
    }

    func isPending(for bundleURL: URL?) -> Bool {
        guard let bundleURL else { return false }
        let normalized = AppLoginItemsHelper.normalizePath(bundleURL.path)
        return !normalized.isEmpty && pendingPaths.contains(normalized)
    }

    func refresh() {
        guard !isRefreshing else { return }
        isRefreshing = true
        let script = AppLoginItemsHelper.listScript

        Task { @MainActor [weak self] in
            let output = await Task.detached(priority: .utility) {
                Self.runAppleScript(script)
            }.value
            guard let self else { return }
            self.isRefreshing = false
            switch output {
            case .success(let text):
                let parsed = AppLoginItemsHelper.parsePaths(text)
                if parsed != self.enabledPaths {
                    self.enabledPaths = parsed
                }
            case .failure:
                break
            }
        }
    }

    func toggle(
        bundleURL: URL,
        name: String,
        onResult: ((String, Bool) -> Void)? = nil
    ) {
        let nextEnabled = !isEnabled(for: bundleURL)
        setEnabled(nextEnabled, bundleURL: bundleURL, name: name, onResult: onResult)
    }

    func setEnabled(
        _ enabled: Bool,
        bundleURL: URL,
        name: String,
        onResult: ((String, Bool) -> Void)? = nil
    ) {
        let normalized = AppLoginItemsHelper.normalizePath(bundleURL.path)
        guard AppLoginItemsHelper.canToggleLoginItem(bundleURL: bundleURL) else {
            onResult?("不支持修改 \(name) 的开机自启", true)
            return
        }
        guard !pendingPaths.contains(normalized) else { return }
        pendingPaths.insert(normalized)

        let script = AppLoginItemsHelper.setEnabledScript(enabled: enabled, bundlePath: normalized)
        Task { @MainActor [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                Self.runAppleScript(script)
            }.value
            guard let self else { return }
            self.pendingPaths.remove(normalized)

            switch result {
            case .success:
                if enabled {
                    self.enabledPaths.insert(normalized)
                    onResult?("已开启 \(name) 开机自启", false)
                } else {
                    self.enabledPaths.remove(normalized)
                    onResult?("已关闭 \(name) 开机自启", false)
                }
            case .failure(let error):
                onResult?("设置开机自启失败: \(error.localizedDescription)", true)
            }
        }
    }

    /// Best-effort silent removal when uninstalling an app.
    func removeIfEnabled(bundleURL: URL) async {
        let normalized = AppLoginItemsHelper.normalizePath(bundleURL.path)
        guard enabledPaths.contains(normalized) else { return }
        let script = AppLoginItemsHelper.setEnabledScript(enabled: false, bundlePath: normalized)
        let result = await Task.detached(priority: .utility) {
            Self.runAppleScript(script)
        }.value
        if case .success = result {
            enabledPaths.remove(normalized)
        }
    }

    nonisolated private static func runAppleScript(_ script: String) -> Result<String, Error> {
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

        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()

        if process.terminationStatus == 0 {
            let text = String(data: outData, encoding: .utf8) ?? ""
            return .success(text)
        } else {
            let errText = String(data: errData, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? "未知错误"
            let error = NSError(
                domain: "ForceQuitHUD.LoginItems",
                code: Int(process.terminationStatus),
                userInfo: [NSLocalizedDescriptionKey: errText]
            )
            return .failure(error)
        }
    }
}
