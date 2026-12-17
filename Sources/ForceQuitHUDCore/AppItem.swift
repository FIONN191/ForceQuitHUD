import Foundation

/// Lightweight value model representing a running GUI application shown in the HUD.
public struct AppItem: Identifiable, Equatable, Sendable {
    public let pid: pid_t
    public let name: String
    public let bundleIdentifier: String?
    public let isActive: Bool
    public let isHidden: Bool
    public let isFinishedLaunching: Bool

    public var id: pid_t { pid }

    public var isFinder: Bool {
        bundleIdentifier == "com.apple.finder"
    }

    public init(
        pid: pid_t,
        name: String,
        bundleIdentifier: String?,
        isActive: Bool,
        isHidden: Bool,
        isFinishedLaunching: Bool
    ) {
        self.pid = pid
        self.name = name
        self.bundleIdentifier = bundleIdentifier
        self.isActive = isActive
        self.isHidden = isHidden
        self.isFinishedLaunching = isFinishedLaunching
    }

    /// Sorts applications with active/normal apps alphabetically and Finder pinned at the end.
    public static func sort(_ items: [AppItem]) -> [AppItem] {
        items.sorted { lhs, rhs in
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
