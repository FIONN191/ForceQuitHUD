import AppKit
import CryptoKit
import ForceQuitHUDCore
import Foundation

/// Checks GitHub Releases for a newer build, then downloads, verifies and swaps it in for the running app.
@MainActor
final class UpdateManager: ObservableObject {
    enum Phase: Equatable {
        case idle
        case checking
        case available(ReleaseInfo)
        case installing(ReleaseInfo)
    }

    nonisolated static let repository = "FIONN191/ForceQuitHUD"
    nonisolated static let assetName = "ForceQuitHUD.zip"
    nonisolated private static let userAgent = "ForceQuitHUD-Updater"
    private static let checkInterval: Duration = .seconds(6 * 60 * 60)

    @Published private(set) var phase: Phase = .idle
    /// Short-lived status line ("已是最新版本", errors).
    @Published private(set) var message: String?
    @Published private(set) var isMessageError = false
    @Published var autoInstall: Bool {
        didSet { defaults.set(autoInstall, forKey: Self.autoInstallKey) }
    }

    let currentVersion: AppVersion
    /// Whether an update may be installed without a click (the app restarts while installing).
    var canInstallUnattended: @MainActor () -> Bool = { true }

    private static let autoInstallKey = "ForceQuitHUD.autoInstallUpdates"
    private let defaults = UserDefaults.standard
    private var checkLoop: Task<Void, Never>?
    private var messageTask: Task<Void, Never>?
    /// An unattended install that failed is not retried silently for the same release.
    private var failedUnattendedTag: String?

    init() {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        currentVersion = short.flatMap(AppVersion.init) ?? AppVersion("0")!
        autoInstall = defaults.object(forKey: Self.autoInstallKey) as? Bool ?? true
    }

    var availableRelease: ReleaseInfo? {
        if case .available(let release) = phase { return release }
        return nil
    }

    var installingRelease: ReleaseInfo? {
        if case .installing(let release) = phase { return release }
        return nil
    }

    func startAutomaticChecks() {
        checkLoop?.cancel()
        checkLoop = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(8))
            while !Task.isCancelled {
                await self?.check(userInitiated: false)
                try? await Task.sleep(for: Self.checkInterval)
            }
        }
    }

    func check(userInitiated: Bool) async {
        guard installingRelease == nil, phase != .checking else { return }
        let previous = phase
        phase = .checking
        do {
            let release = try await Self.fetchLatestRelease()
            if release.installableUpdate(over: currentVersion, assetName: Self.assetName) != nil {
                phase = .available(release)
                if userInitiated {
                    flash("发现新版本 \(release.tagName)")
                } else {
                    installIfAllowedUnattended()
                }
            } else {
                phase = .idle
                if userInitiated {
                    flash("已是最新版本 v\(currentVersion)")
                }
            }
        } catch {
            phase = previous == .checking ? .idle : previous
            if userInitiated {
                flash("检查更新失败：\(error.localizedDescription)", isError: true)
            }
        }
    }

    /// Call when nobody is using the panel (collapsed or hidden): installs a pending update quietly.
    func installIfAllowedUnattended() {
        guard autoInstall,
              let release = availableRelease,
              release.tagName != failedUnattendedTag,
              canInstallUnattended() else { return }
        install(release, unattended: true)
    }

    func installAvailableUpdate() {
        guard let release = availableRelease else { return }
        install(release, unattended: false)
    }

    private func install(_ release: ReleaseInfo, unattended: Bool) {
        guard installingRelease == nil,
              let asset = release.installableUpdate(over: currentVersion, assetName: Self.assetName) else { return }
        phase = .installing(release)
        let bundleURL = Bundle.main.bundleURL
        let bundleID = Bundle.main.bundleIdentifier ?? ""

        Task { @MainActor [weak self] in
            do {
                try await Self.downloadAndReplace(
                    asset: asset,
                    expectedVersion: release.version,
                    bundleURL: bundleURL,
                    bundleID: bundleID
                )
                self?.relaunch(bundleURL, release: release)
            } catch {
                guard let self else { return }
                if unattended { self.failedUnattendedTag = release.tagName }
                self.phase = .available(release)
                self.flash("更新失败：\(error.localizedDescription)", isError: true)
            }
        }
    }

    private func relaunch(_ bundleURL: URL, release: ReleaseInfo) {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        configuration.activates = false
        // The new instance waits for this one to exit before it starts (see AppDelegate).
        configuration.arguments = ["--relaunch-after", String(ProcessInfo.processInfo.processIdentifier)]

        NSWorkspace.shared.openApplication(at: bundleURL, configuration: configuration) { _, error in
            Task { @MainActor [weak self] in
                if error != nil {
                    self?.phase = .idle
                    self?.flash("已安装 \(release.tagName)，重新打开 ForceQuitHUD 后生效")
                    return
                }
                NSApp.terminate(nil)
            }
        }
    }

    private func flash(_ text: String, isError: Bool = false) {
        messageTask?.cancel()
        message = text
        isMessageError = isError
        messageTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(isError ? 5 : 3))
            guard !Task.isCancelled else { return }
            self?.message = nil
        }
    }

    // MARK: - Network and install steps (off the main actor)

    nonisolated private static func fetchLatestRelease() async throws -> ReleaseInfo {
        let url = URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw UpdateError.network("没有收到 GitHub 的响应")
        }
        guard http.statusCode == 200 else {
            throw UpdateError.network(http.statusCode == 404 ? "还没有发布任何版本" : "GitHub 返回 \(http.statusCode)")
        }
        return try ReleaseInfo.parse(data)
    }

    nonisolated private static func downloadAndReplace(
        asset: ReleaseInfo.Asset,
        expectedVersion: AppVersion,
        bundleURL: URL,
        bundleID: String
    ) async throws {
        let fileManager = FileManager.default
        // A scratch folder on the same volume as the app, so the final swap is a rename.
        let workDir = try fileManager.url(
            for: .itemReplacementDirectory,
            in: .userDomainMask,
            appropriateFor: bundleURL,
            create: true
        )
        defer { try? fileManager.removeItem(at: workDir) }

        var request = URLRequest(url: asset.downloadURL, timeoutInterval: 120)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let (downloaded, response) = try await URLSession.shared.download(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw UpdateError.network("下载更新失败")
        }
        let archive = workDir.appendingPathComponent(asset.name)
        try fileManager.moveItem(at: downloaded, to: archive)

        if let expected = asset.sha256 {
            let digest = SHA256.hash(data: try Data(contentsOf: archive))
            let actual = digest.map { String(format: "%02x", $0) }.joined()
            guard actual == expected else {
                throw UpdateError.verification("下载的文件校验不一致")
            }
        }

        let unpacked = workDir.appendingPathComponent("unpacked", isDirectory: true)
        try await run("/usr/bin/ditto", ["-x", "-k", archive.path, unpacked.path])

        guard let newApp = try fileManager.contentsOfDirectory(at: unpacked, includingPropertiesForKeys: nil)
            .first(where: { $0.pathExtension == "app" }) else {
            throw UpdateError.verification("更新包里没有找到应用")
        }

        let info = NSDictionary(contentsOf: newApp.appendingPathComponent("Contents/Info.plist"))
        let newID = info?["CFBundleIdentifier"] as? String
        let newVersion = (info?["CFBundleShortVersionString"] as? String).flatMap(AppVersion.init)
        guard newID == bundleID, newVersion == expectedVersion else {
            throw UpdateError.verification("更新包和发布的版本不一致")
        }

        try await run("/usr/bin/codesign", ["--verify", "--deep", "--strict", newApp.path])
        _ = try fileManager.replaceItemAt(bundleURL, withItemAt: newApp, backupItemName: nil, options: [])
    }

    nonisolated private static func run(_ tool: String, _ arguments: [String]) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: tool)
            process.arguments = arguments
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            process.terminationHandler = { finished in
                if finished.terminationStatus == 0 {
                    continuation.resume()
                } else {
                    let name = URL(fileURLWithPath: tool).lastPathComponent
                    continuation.resume(throwing: UpdateError.install("\(name) 失败（\(finished.terminationStatus)）"))
                }
            }
            do {
                try process.run()
            } catch {
                continuation.resume(throwing: error)
            }
        }
    }
}
