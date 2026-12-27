import Foundation

/// High-level grouping for installed apps and browser web apps.
public enum AppCategory: String, CaseIterable, Identifiable, Sendable {
    case chromeApps
    case webApps
    case applications

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .chromeApps: return "Chrome Apps"
        case .webApps: return "其他网页"
        case .applications: return "Apps"
        }
    }
}

/// A quick-open folder entry shown in the HUD and context menus.
public struct AppFolderShortcut: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let url: URL
    public let category: AppCategory
    public let appCount: Int

    public init(title: String, url: URL, category: AppCategory, appCount: Int) {
        self.id = url.standardizedFileURL.path
        self.title = title
        self.url = url
        self.category = category
        self.appCount = appCount
    }
}

/// Lightweight value model for an installed `.app` bundle or Chrome/PWA web app.
public struct InstalledAppItem: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let url: URL
    public let category: AppCategory
    public let sourceLabel: String

    public init(url: URL, category: AppCategory, sourceLabel: String) {
        let standardized = url.standardizedFileURL
        self.id = standardized.path
        self.url = standardized
        self.name = Self.displayName(for: standardized)
        self.category = category
        self.sourceLabel = sourceLabel
    }

    public static func displayName(for appURL: URL) -> String {
        let filename = appURL.lastPathComponent
        if filename.lowercased().hasSuffix(".app") {
            return String(filename.dropLast(4))
        }
        return appURL.deletingPathExtension().lastPathComponent
    }

    /// Discovers standard macOS app directories plus Chrome and other browser web-app folders.
    public static func discoverFolders(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        systemApplicationsDirs: [URL] = [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Applications", isDirectory: true)
        ],
        fileManager: FileManager = .default
    ) -> [AppFolderShortcut] {
        var shortcuts: [AppFolderShortcut] = []
        var seenPaths: Set<String> = []

        func appendIfPresent(title: String, url: URL, category: AppCategory, allowEmpty: Bool = false) {
            let path = url.standardizedFileURL.path
            guard !seenPaths.contains(path) else { return }
            var isDir: ObjCBool = false
            guard fileManager.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else { return }
            let count = countAppBundles(in: url, fileManager: fileManager)
            guard allowEmpty || count > 0 else { return }
            seenPaths.insert(path)
            shortcuts.append(AppFolderShortcut(title: title, url: url, category: category, appCount: count))
        }

        let userAppsDir = homeDirectory.appendingPathComponent("Applications", isDirectory: true)
        let chromeAppsDir = userAppsDir.appendingPathComponent("Chrome Apps.localized", isDirectory: true)

        appendIfPresent(title: "Chrome Apps", url: chromeAppsDir, category: .chromeApps, allowEmpty: true)

        // Discover any other browser PWA directories inside ~/Applications (e.g. ego lite, Quark, Claude Apps).
        if let children = try? fileManager.contentsOfDirectory(
            at: userAppsDir,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) {
            let extraWebDirs = children.filter { url in
                let lower = url.lastPathComponent.lowercased()
                guard lower != "chrome apps.localized" else { return false }
                return lower.hasSuffix("apps.localized") || lower == "claude apps"
            }.sorted {
                $0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent) == .orderedAscending
            }

            for dir in extraWebDirs {
                let title = cleanFolderTitle(dir.lastPathComponent)
                appendIfPresent(title: title, url: dir, category: .webApps)
            }
        }

        for dir in systemApplicationsDirs {
            let title = dir.path == "/Applications" ? "Applications" : "系统应用"
            appendIfPresent(title: title, url: dir, category: .applications, allowEmpty: dir.path == "/Applications")
        }

        appendIfPresent(title: "用户 Applications", url: userAppsDir, category: .applications)

        return shortcuts
    }

    public static func cleanFolderTitle(_ folderName: String) -> String {
        if folderName.lowercased().hasSuffix(".localized") {
            return String(folderName.dropLast(".localized".count))
        }
        return folderName
    }

    public static func scan(
        folders: [AppFolderShortcut],
        fileManager: FileManager = .default
    ) -> [InstalledAppItem] {
        var items: [InstalledAppItem] = []
        var seenPaths: Set<String> = []

        for folder in folders {
            let bundles = listAppBundles(in: folder.url, fileManager: fileManager)
            for bundleURL in bundles {
                let path = bundleURL.standardizedFileURL.path
                guard seenPaths.insert(path).inserted else { continue }
                items.append(
                    InstalledAppItem(
                        url: bundleURL,
                        category: folder.category,
                        sourceLabel: folder.title
                    )
                )
            }
        }

        return sort(items)
    }

    public static func sort(_ items: [InstalledAppItem]) -> [InstalledAppItem] {
        items.sorted { lhs, rhs in
            let cmp = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
            if cmp != .orderedSame {
                return cmp == .orderedAscending
            }
            return lhs.id < rhs.id
        }
    }

    public static func filter(
        _ items: [InstalledAppItem],
        category: AppCategory?,
        query: String
    ) -> [InstalledAppItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return items.filter { item in
            if let category, item.category != category {
                return false
            }
            guard !trimmed.isEmpty else { return true }
            return item.name.localizedCaseInsensitiveContains(trimmed)
                || item.sourceLabel.localizedCaseInsensitiveContains(trimmed)
                || item.url.lastPathComponent.localizedCaseInsensitiveContains(trimmed)
        }
    }

    /// Splits items into fixed-size pages for Launchpad grid pagination.
    public static func paginate(_ items: [InstalledAppItem], pageSize: Int = 35) -> [[InstalledAppItem]] {
        let size = max(1, pageSize)
        guard !items.isEmpty else { return [] }
        var pages: [[InstalledAppItem]] = []
        pages.reserveCapacity((items.count + size - 1) / size)
        var start = 0
        while start < items.count {
            let end = min(start + size, items.count)
            pages.append(Array(items[start..<end]))
            start = end
        }
        return pages
    }

    private static func listAppBundles(in directory: URL, fileManager: FileManager) -> [URL] {
        guard let entries = try? fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }
        return entries.filter { $0.pathExtension.lowercased() == "app" }
    }

    private static func countAppBundles(in directory: URL, fileManager: FileManager) -> Int {
        listAppBundles(in: directory, fileManager: fileManager).count
    }
}
