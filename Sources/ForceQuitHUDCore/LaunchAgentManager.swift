import Foundation

/// Manages per-user LaunchAgent registration in ~/Library/LaunchAgents.
public struct LaunchAgentManager: Sendable {
    public static let defaultLabel = "com.local.ForceQuitHUD"

    public let label: String
    public let launchAgentsDirectory: URL

    public init(
        label: String = LaunchAgentManager.defaultLabel,
        launchAgentsDirectory: URL? = nil
    ) {
        self.label = label
        if let dir = launchAgentsDirectory {
            self.launchAgentsDirectory = dir
        } else {
            let home = FileManager.default.homeDirectoryForCurrentUser
            self.launchAgentsDirectory = home
                .appendingPathComponent("Library", isDirectory: true)
                .appendingPathComponent("LaunchAgents", isDirectory: true)
        }
    }

    public var plistURL: URL {
        launchAgentsDirectory.appendingPathComponent("\(label).plist", isDirectory: false)
    }

    public var isEnabled: Bool {
        FileManager.default.fileExists(atPath: plistURL.path)
    }

    /// Generates the XML LaunchAgent property list for the given executable path.
    public func plistData(executablePath: String) throws -> Data {
        let dict: [String: Any] = [
            "Label": label,
            "ProgramArguments": [executablePath],
            "RunAtLoad": true,
            "KeepAlive": false,
            "ProcessType": "Interactive",
            "LimitLoadToSessionType": "Aqua"
        ]
        return try PropertyListSerialization.data(
            fromPropertyList: dict,
            format: .xml,
            options: 0
        )
    }

    /// Enables or disables launch at login by writing or removing the LaunchAgent plist.
    public func setEnabled(_ enabled: Bool, executablePath: String) throws {
        let fm = FileManager.default
        if enabled {
            try fm.createDirectory(at: launchAgentsDirectory, withIntermediateDirectories: true)
            let data = try plistData(executablePath: executablePath)
            try data.write(to: plistURL, options: .atomic)
        } else if fm.fileExists(atPath: plistURL.path) {
            try fm.removeItem(at: plistURL)
        }
    }

    /// Updates the stored executable path if LaunchAgent is currently enabled and the app was moved.
    public func syncPathIfEnabled(executablePath: String) throws {
        guard isEnabled else { return }
        if let existingData = try? Data(contentsOf: plistURL),
           let plist = try? PropertyListSerialization.propertyList(from: existingData, format: nil) as? [String: Any],
           let args = plist["ProgramArguments"] as? [String],
           args.first == executablePath {
            return
        }
        try setEnabled(true, executablePath: executablePath)
    }
}
