import Foundation

/// Scope for batch-quitting running applications from the HUD.
public enum BulkQuitScope: String, Identifiable, Equatable, Sendable {
    case allApps
    case allWeb
    case aiApps
    case everything

    public var id: String { rawValue }

    public var shortTitle: String {
        switch self {
        case .allApps: return "全部软件"
        case .allWeb: return "全部网页"
        case .aiApps: return "全部 AI"
        case .everything: return "一键全关"
        }
    }

    public var unitName: String {
        switch self {
        case .allApps: return "软件"
        case .allWeb: return "网页/浏览器"
        case .aiApps: return "AI 应用"
        case .everything: return "软件/网页"
        }
    }
}

/// Lightweight value model representing a running GUI application shown in the HUD.
public struct AppItem: Identifiable, Equatable, Sendable {
    public let pid: pid_t
    public let name: String
    public let bundleIdentifier: String?
    public let bundleURL: URL?
    public let isActive: Bool
    public let isHidden: Bool
    public let isFinishedLaunching: Bool
    public let isWeb: Bool
    public let isAI: Bool

    public var id: pid_t { pid }

    public var isFinder: Bool {
        bundleIdentifier == "com.apple.finder"
    }

    /// Stable key used to persist lock state across app and HUD restarts.
    public var lockKey: String {
        if let id = bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !id.isEmpty {
            return id
        }
        return "name:\(name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())"
    }

    public init(
        pid: pid_t,
        name: String,
        bundleIdentifier: String?,
        bundleURL: URL? = nil,
        isActive: Bool,
        isHidden: Bool,
        isFinishedLaunching: Bool,
        isWeb: Bool = false,
        isAI: Bool = false
    ) {
        self.pid = pid
        self.name = name
        self.bundleIdentifier = bundleIdentifier
        self.bundleURL = bundleURL
        self.isActive = isActive
        self.isHidden = isHidden
        self.isFinishedLaunching = isFinishedLaunching
        self.isWeb = isWeb
        self.isAI = isAI
    }

    private static let knownBrowserBundleIDs: Set<String> = [
        "com.apple.safari",
        "com.apple.safari.technologypreview",
        "com.google.chrome",
        "com.google.chrome.beta",
        "com.google.chrome.dev",
        "com.google.chrome.canary",
        "org.chromium.chromium",
        "com.citrolabs.ego.lite",
        "com.citrolabs.ego",
        "company.thebrowser.browser",
        "company.thebrowser.dia",
        "com.microsoft.edgemac",
        "com.microsoft.edgemac.beta",
        "com.microsoft.edgemac.dev",
        "com.microsoft.edgemac.canary",
        "org.mozilla.firefox",
        "org.mozilla.firefoxdeveloperedition",
        "org.mozilla.nightly",
        "app.zen-browser.zen",
        "com.brave.browser",
        "com.brave.browser.beta",
        "com.brave.browser.nightly",
        "com.operasoftware.opera",
        "com.operasoftware.operagx",
        "com.vivaldi.vivaldi",
        "com.kagi.kagimacos",
        "com.sigmaos.sigmaos.macos",
        "com.duckduckgo.macos.browser",
        "org.webkit.minibrowser",
        "org.torproject.torbrowser"
    ]

    private static let webAppBundleIDPrefixes: [String] = [
        "com.apple.safari.webapp.",
        "com.google.chrome.app.",
        "com.google.chrome.beta.app.",
        "com.google.chrome.dev.app.",
        "com.google.chrome.canary.app.",
        "org.chromium.chromium.app.",
        "com.citrolabs.ego.lite.app.",
        "com.citrolabs.ego.app.",
        "com.microsoft.edgemac.app.",
        "com.brave.browser.app.",
        "com.vivaldi.vivaldi.app.",
        "com.operasoftware.opera.app.",
        "com.quark.desktop.app.",
        "com.bot.pc.doubao.app.",
        "com.anthropic.claudefordesktop.artifact-app."
    ]

    /// Returns true if the application is a known web browser or standalone web app (PWA).
    public static func isBrowserOrWebApp(bundleIdentifier: String?, bundleURL: URL? = nil) -> Bool {
        if let id = bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !id.isEmpty {
            if id == "com.apple.finder" {
                return false
            }
            if knownBrowserBundleIDs.contains(id) {
                return true
            }
            if webAppBundleIDPrefixes.contains(where: { id.hasPrefix($0) }) {
                return true
            }
        }
        if let parentName = bundleURL?.deletingLastPathComponent().lastPathComponent.lowercased() {
            if parentName.hasSuffix("apps.localized") || parentName == "claude apps" {
                return true
            }
        }
        return false
    }

    private static let knownAIAppBundleIDs: Set<String> = [
        "com.google.antigravity",
        "com.local.agy-lab",
        "local.fionn.antigravity.zhcn",
        "com.lbjlaq.antigravity-tools-lite",
        "io.github.rmvdesi.obsidian-prism.launcher",
        "com.openai.chat",
        "com.openai.codex",
        "com.anthropic.claudefordesktop",
        "com.slobys.claudelink",
        "com.tddworks.claudebar",
        "com.stablyai.orca",
        "com.meta.endo",
        "io.github.aenvo.muselink",
        "com.google.geminimacos",
        "com.muradjabir.geminiusagebar",
        "com.deepseek.dsh",
        "com.work.pc.doubao",
        "com.chatonsteroids.app",
        "com.todesktop.230313mzl4w4u92", // Cursor
        "com.exafunction.windsurf",
        "com.liuzhao.codex-account-switcher",
        "io.github.codexauthmanager.desktop",
        "com.chamotrans.sessionsync",
        "cc.dreamskin.menubar",
        "dev.codex-migrate.desktop",
        "com.lampese.codex-switcher",
        "com.carry.codex-tools",
        "org.swift.swiftpm.macos.multicodex"
    ]

    private static let aiAppBundleIDPrefixes: [String] = [
        "com.anthropic.claudefordesktop.artifact-app.",
        "com.google.antigravity."
    ]

    private static let aiAppNameKeywords: [String] = [
        "antigravity",
        "chatgpt",
        "claude",
        "orca",
        "muse",
        "codex",
        "gemini",
        "deepseek",
        "cursor",
        "windsurf",
        "doubao",
        "perplexity"
    ]

    /// Returns true if the application is a known AI desktop client or companion app
    /// (e.g. Antigravity, ChatGPT, Claude, Orca, Muse).
    public static func isAIApp(
        name: String = "",
        bundleIdentifier: String?,
        bundleURL: URL? = nil
    ) -> Bool {
        if let id = bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !id.isEmpty {
            if id == "com.apple.finder" {
                return false
            }
            if knownAIAppBundleIDs.contains(id) {
                return true
            }
            if aiAppBundleIDPrefixes.contains(where: { id.hasPrefix($0) }) {
                return true
            }
        }

        let lowerName = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let bundleName = bundleURL?.deletingPathExtension().lastPathComponent.lowercased() ?? ""
        if aiAppNameKeywords.contains(where: { keyword in
            lowerName.contains(keyword) || bundleName.contains(keyword)
        }) {
            return true
        }

        if let parentName = bundleURL?.deletingLastPathComponent().lastPathComponent.lowercased(),
           parentName == "claude apps" {
            return true
        }
        return false
    }

    /// Returns non-Finder, unlocked apps matching the requested bulk-quit scope.
    public static func targets(
        for scope: BulkQuitScope,
        in items: [AppItem],
        excluding lockedKeys: Set<String> = []
    ) -> [AppItem] {
        items.filter { item in
            guard !item.isFinder, !lockedKeys.contains(item.lockKey) else { return false }
            switch scope {
            case .allApps, .everything:
                return true
            case .allWeb:
                return item.isWeb
            case .aiApps:
                return item.isAI
            }
        }
    }

    /// Sorts applications with pinned apps first, then custom-ordered/alphabetical apps, and unpinned Finder last.
    public static func sort(
        _ items: [AppItem],
        pinnedKeys: [String] = [],
        customOrderKeys: [String] = []
    ) -> [AppItem] {
        let pinnedIndex = Dictionary(pinnedKeys.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { first, _ in first })
        let customIndex = Dictionary(customOrderKeys.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { first, _ in first })

        return items.sorted { lhs, rhs in
            let lhsPin = pinnedIndex[lhs.lockKey]
            let rhsPin = pinnedIndex[rhs.lockKey]
            if let lhsPin, let rhsPin {
                if lhsPin != rhsPin { return lhsPin < rhsPin }
                return lhs.pid < rhs.pid
            }
            if lhsPin != nil { return true }
            if rhsPin != nil { return false }

            let lhsCustom = customIndex[lhs.lockKey]
            let rhsCustom = customIndex[rhs.lockKey]
            if let lhsCustom, let rhsCustom {
                if lhsCustom != rhsCustom { return lhsCustom < rhsCustom }
                return lhs.pid < rhs.pid
            }
            if lhsCustom != nil { return true }
            if rhsCustom != nil { return false }

            if lhs.isFinder != rhs.isFinder {
                return !lhs.isFinder
            }

            let cmp = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
            if cmp != .orderedSame {
                return cmp == .orderedAscending
            }
            return lhs.pid < rhs.pid
        }
    }

    /// Reorders an array of lockKeys by moving `movingKey` to the position of `targetKey`.
    public static func reorderedKeys(
        _ keys: [String],
        moving movingKey: String,
        to targetKey: String
    ) -> [String] {
        guard movingKey != targetKey,
              let fromIndex = keys.firstIndex(of: movingKey),
              let toIndex = keys.firstIndex(of: targetKey) else {
            return keys
        }
        var updated = keys
        let element = updated.remove(at: fromIndex)
        updated.insert(element, at: toIndex)
        return updated
    }

    /// Filters items by app name or bundle identifier.
    public static func filter(_ items: [AppItem], query: String) -> [AppItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return items }
        return items.filter { item in
            item.name.localizedCaseInsensitiveContains(trimmed)
                || (item.bundleIdentifier?.localizedCaseInsensitiveContains(trimmed) ?? false)
        }
    }
}
