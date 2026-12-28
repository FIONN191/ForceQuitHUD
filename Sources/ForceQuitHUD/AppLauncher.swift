import AppKit
import ForceQuitHUDCore
import Foundation

@MainActor
final class AppLauncher: ObservableObject {
    @Published private(set) var folders: [AppFolderShortcut] = []
    @Published private(set) var items: [InstalledAppItem] = []
    @Published private(set) var isScanning = false
    /// Bumped whenever a background icon batch lands so visible tiles can refresh their textures.
    @Published private(set) var iconRevision = 0

    private var cgIconCache: [String: CGImage] = [:]
    private var nsIconCache: [String: NSImage] = [:]
    private var inFlightIconPaths: Set<String> = []
    private var hasScanned = false
    private let iconThumbnailPointSize: CGFloat = 68

    private lazy var fallbackCGThumbnail: CGImage? = Self.renderCGThumbnail(
        from: NSWorkspace.shared.icon(for: .applicationBundle),
        pointSize: iconThumbnailPointSize
    )
    private lazy var fallbackNSThumbnail: NSImage = {
        if let cg = fallbackCGThumbnail {
            return NSImage(cgImage: cg, size: NSSize(width: iconThumbnailPointSize, height: iconThumbnailPointSize))
        }
        return NSWorkspace.shared.icon(for: .applicationBundle)
    }()

    init() {
        refreshFoldersOnly()
    }

    func refreshFoldersOnly() {
        folders = InstalledAppItem.discoverFolders()
    }

    func refreshIfNeeded() {
        if !hasScanned {
            refresh()
        }
    }

    func refresh() {
        guard !isScanning else { return }
        isScanning = true

        Task { @MainActor [weak self] in
            let snapshot = await Task.detached(priority: .userInitiated) {
                let discoveredFolders = InstalledAppItem.discoverFolders()
                let discoveredItems = InstalledAppItem.scan(folders: discoveredFolders)
                return (discoveredFolders, discoveredItems)
            }.value

            guard let self else { return }
            self.folders = snapshot.0
            self.items = snapshot.1
            self.hasScanned = true
            self.isScanning = false

            // Preheat all icons in small batches so paging across all Launchpad pages hits 0 disk I/O.
            self.preheatAllIconsBatched(snapshot.1)
        }
    }

    private func preheatAllIconsBatched(_ allItems: [InstalledAppItem]) {
        let missing = allItems.filter { cgIconCache[$0.id] == nil && !inFlightIconPaths.contains($0.id) }
        guard !missing.isEmpty else { return }
        for item in missing {
            inFlightIconPaths.insert(item.id)
        }

        let targetSize = iconThumbnailPointSize
        let batchSize = 35
        Task { @MainActor [weak self] in
            var index = 0
            while index < missing.count {
                let end = min(index + batchSize, missing.count)
                let slice = Array(missing[index..<end])
                index = end

                let loaded = await Task.detached(priority: .utility) {
                    var results: [(String, CGImage)] = []
                    results.reserveCapacity(slice.count)
                    for item in slice {
                        let raw = NSWorkspace.shared.icon(forFile: item.url.path)
                        if raw.isValid && !raw.representations.isEmpty,
                           let cgThumb = Self.renderCGThumbnail(from: raw, pointSize: targetSize) {
                            results.append((item.id, cgThumb))
                        }
                    }
                    return results
                }.value

                guard let self else { return }
                for item in slice {
                    self.inFlightIconPaths.remove(item.id)
                }
                if !loaded.isEmpty {
                    for (id, cgImage) in loaded {
                        self.cgIconCache[id] = cgImage
                    }
                    self.iconRevision &+= 1
                }
            }
        }
    }

    func preheatIcons(for targets: [InstalledAppItem]) {
        preheatAllIconsBatched(targets)
    }

    func count(for category: AppCategory?) -> Int {
        guard let category else { return items.count }
        return items.reduce(into: 0) { count, item in
            if item.category == category {
                count += 1
            }
        }
    }

    /// Direct `CGImage` lookup for zero-overhead `CALayer.contents` assignment in Launchpad.
    func cachedCGIcon(for item: InstalledAppItem) -> CGImage? {
        if let cached = cgIconCache[item.id] {
            return cached
        }
        return fallbackCGThumbnail
    }

    /// Returns a pre-sized cached `NSImage` thumbnail for SwiftUI rows without blocking the main thread.
    func icon(for item: InstalledAppItem) -> NSImage {
        if let cached = nsIconCache[item.id] {
            return cached
        }
        if let cg = cgIconCache[item.id] {
            let image = NSImage(cgImage: cg, size: NSSize(width: iconThumbnailPointSize, height: iconThumbnailPointSize))
            nsIconCache[item.id] = image
            return image
        }
        if !inFlightIconPaths.contains(item.id) {
            preheatAllIconsBatched([item])
        }
        return fallbackNSThumbnail
    }

    func openApp(_ item: InstalledAppItem, onResult: ((String, Bool) -> Void)? = nil) {
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        let targetURL = item.url
        let appName = item.name
        Task { @MainActor in
            do {
                _ = try await NSWorkspace.shared.openApplication(at: targetURL, configuration: config)
                onResult?("已打开 \(appName)", false)
            } catch {
                onResult?("打开失败: \(error.localizedDescription)", true)
            }
        }
    }

    func openFolder(_ folder: AppFolderShortcut, onResult: ((String, Bool) -> Void)? = nil) {
        openFolderURL(folder.url, title: folder.title, onResult: onResult)
    }

    func openChromeAppsFolder(onResult: ((String, Bool) -> Void)? = nil) {
        let url = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Applications/Chrome Apps.localized", isDirectory: true)
        openFolderURL(url, title: "Chrome Apps", onResult: onResult)
    }

    func openApplicationsFolder(onResult: ((String, Bool) -> Void)? = nil) {
        let url = URL(fileURLWithPath: "/Applications", isDirectory: true)
        openFolderURL(url, title: "Applications", onResult: onResult)
    }

    func revealInFinder(_ item: InstalledAppItem, onResult: ((String, Bool) -> Void)? = nil) {
        NSWorkspace.shared.activateFileViewerSelecting([item.url])
        onResult?("已在 Finder 中显示 \(item.name)", false)
    }

    func copyPath(_ item: InstalledAppItem, onResult: ((String, Bool) -> Void)? = nil) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(item.url.path, forType: .string)
        onResult?("已复制路径: \(item.name)", false)
    }

    func removeItemFromCatalog(bundleURL: URL) {
        let targetPath = AppLoginItemsHelper.normalizePath(bundleURL.path)
        items.removeAll { AppLoginItemsHelper.normalizePath($0.url.path) == targetPath }
        cgIconCache.removeValue(forKey: targetPath)
        nsIconCache.removeValue(forKey: targetPath)
    }

    /// Shows a confirmation alert above the HUD panel, terminates if running, removes login item, and moves the app bundle to Trash.
    func confirmAndUninstall(
        name: String,
        bundleURL: URL,
        runningPID: pid_t? = nil,
        beforeTrash: (@MainActor () async -> Void)? = nil,
        onResult: ((String, Bool) -> Void)? = nil,
        onCompleted: (@MainActor (Bool) -> Void)? = nil
    ) {
        guard AppLoginItemsHelper.canUninstall(bundleURL: bundleURL) else {
            onResult?("系统应用不支持卸载: \(name)", true)
            onCompleted?(false)
            return
        }

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "确定要卸载「\(name)」吗？"
        var details = "将把应用移到废纸篓：\n\(bundleURL.path)"
        if runningPID != nil {
            details += "\n\n卸载前会先强制退出该应用。"
        }
        alert.informativeText = details

        let uninstallButton = alert.addButton(withTitle: "移到废纸篓")
        uninstallButton.hasDestructiveAction = true
        alert.addButton(withTitle: "取消")
        alert.window.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)

        NSApp.activate(ignoringOtherApps: true)
        let response = alert.runModal()
        NSApp.deactivate()

        guard response == .alertFirstButtonReturn else {
            return
        }

        Task { @MainActor [weak self] in
            if let pid = runningPID {
                _ = await ProcessTerminator.terminate(pid: pid, force: true)
                try? await Task.sleep(for: .milliseconds(150))
            }

            if let beforeTrash {
                await beforeTrash()
            }

            let targetURL = bundleURL.standardizedFileURL
            let trashResult = await Task.detached(priority: .userInitiated) { () -> Result<Void, Error> in
                do {
                    try FileManager.default.trashItem(at: targetURL, resultingItemURL: nil)
                    return .success(())
                } catch {
                    return .failure(error)
                }
            }.value

            guard let self else { return }
            switch trashResult {
            case .success:
                self.removeItemFromCatalog(bundleURL: targetURL)
                onResult?("已卸载 \(name)（已移到废纸篓）", false)
                onCompleted?(true)
            case .failure(let error):
                onResult?("卸载失败: \(error.localizedDescription)", true)
                onCompleted?(false)
            }
        }
    }

    private func openFolderURL(_ url: URL, title: String, onResult: ((String, Bool) -> Void)? = nil) {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else {
            onResult?("未找到目录: \(title)", true)
            return
        }
        let ok = NSWorkspace.shared.open(url)
        if ok {
            onResult?("已打开 \(title)", false)
        } else {
            onResult?("无法打开 \(title)", true)
        }
    }

    /// Rasterizes an arbitrary-size `.icns` image into a compact 2x-ready `CGImage` off the main thread.
    nonisolated private static func renderCGThumbnail(from source: NSImage, pointSize: CGFloat) -> CGImage? {
        let pixelSize = Int(pointSize * 2)
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil,
                  width: pixelSize,
                  height: pixelSize,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            return nil
        }

        ctx.interpolationQuality = .high
        let drawRect = CGRect(x: 0, y: 0, width: pixelSize, height: pixelSize)
        var nsRect = NSRect(origin: .zero, size: source.size)
        if let cgSource = source.cgImage(forProposedRect: &nsRect, context: nil, hints: nil) {
            ctx.draw(cgSource, in: drawRect)
            return ctx.makeImage()
        }

        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelSize,
            pixelsHigh: pixelSize,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            return nil
        }
        rep.size = NSSize(width: pointSize, height: pointSize)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current?.imageInterpolation = .high
        source.draw(
            in: NSRect(x: 0, y: 0, width: pointSize, height: pointSize),
            from: .zero,
            operation: .copy,
            fraction: 1.0
        )
        NSGraphicsContext.restoreGraphicsState()
        return rep.cgImage
    }
}
