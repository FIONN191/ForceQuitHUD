import Foundation

/// Pure helpers for parsing/generating macOS System Events Login Item commands
/// and checking whether an application bundle can be uninstalled safely.
public enum AppLoginItemsHelper {
    /// Normalizes a file path to a standardized path without trailing slashes (except root).
    public static func normalizePath(_ rawPath: String) -> String {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let standardized = URL(fileURLWithPath: trimmed).standardizedFileURL.path
        if standardized.count > 1 && standardized.hasSuffix("/") {
            return String(standardized.dropLast())
        }
        return standardized
    }

    /// Parses newline-delimited login item paths emitted by AppleScript.
    public static func parsePaths(_ output: String) -> Set<String> {
        var result: Set<String> = []
        for line in output.split(whereSeparator: \.isNewline) {
            let normalized = normalizePath(String(line))
            if !normalized.isEmpty {
                result.insert(normalized)
            }
        }
        return result
    }

    /// Escapes a string for embedding inside an AppleScript double-quoted literal.
    public static func escapeAppleScriptString(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }

    /// Builds an AppleScript that outputs every login item's POSIX path, one per line.
    public static var listScript: String {
        """
        set out to ""
        tell application "System Events"
            repeat with li in every login item
                try
                    set p to path of li
                    if p is not missing value then
                        set out to out & p & linefeed
                    end if
                end try
            end repeat
        end tell
        return out
        """
    }

    /// Builds an AppleScript that adds or removes a login item by its bundle path.
    public static func setEnabledScript(enabled: Bool, bundlePath: String) -> String {
        let normalized = normalizePath(bundlePath)
        let escaped = escapeAppleScriptString(normalized)
        if enabled {
            return """
            tell application "System Events"
                set matchingItems to every login item whose path is "\(escaped)"
                if (count of matchingItems) is 0 then
                    make login item at end with properties {path:"\(escaped)", hidden:false}
                end if
            end tell
            """
        } else {
            return """
            tell application "System Events"
                delete (every login item whose path is "\(escaped)")
            end tell
            """
        }
    }

    /// Returns true if the bundle can be toggled as a user Login Item.
    public static func canToggleLoginItem(bundleURL: URL?) -> Bool {
        guard let bundleURL else { return false }
        let path = normalizePath(bundleURL.path)
        guard !path.isEmpty else { return false }
        if path == "/System/Library/CoreServices/Finder.app" {
            return false
        }
        return path.lowercased().hasSuffix(".app")
    }

    /// Returns true if the bundle is a non-system `.app` that can safely be moved to Trash.
    public static func canUninstall(bundleURL: URL?) -> Bool {
        guard let bundleURL else { return false }
        let path = normalizePath(bundleURL.path)
        guard !path.isEmpty, path.lowercased().hasSuffix(".app") else { return false }
        // Protect macOS SIP-protected system applications and CoreServices.
        if path.hasPrefix("/System/") || path == "/System" {
            return false
        }
        return true
    }
}
