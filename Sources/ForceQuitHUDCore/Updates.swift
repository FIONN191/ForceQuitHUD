import Foundation

/// A dotted numeric version such as "1.2.0" (a leading "v" and any "-suffix" are ignored).
public struct AppVersion: Comparable, CustomStringConvertible, Sendable {
    public let components: [Int]

    public init?(_ string: String) {
        var text = string.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("v") || text.hasPrefix("V") {
            text.removeFirst()
        }
        if let dash = text.firstIndex(of: "-") {
            text = String(text[..<dash])
        }
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard !parts.isEmpty else { return nil }
        var numbers: [Int] = []
        for part in parts {
            guard let value = Int(part), value >= 0 else { return nil }
            numbers.append(value)
        }
        components = numbers
    }

    public var description: String {
        components.map(String.init).joined(separator: ".")
    }

    public static func == (lhs: AppVersion, rhs: AppVersion) -> Bool {
        compare(lhs, rhs) == 0
    }

    public static func < (lhs: AppVersion, rhs: AppVersion) -> Bool {
        compare(lhs, rhs) < 0
    }

    /// Missing trailing components count as zero, so "1.2" == "1.2.0".
    private static func compare(_ lhs: AppVersion, _ rhs: AppVersion) -> Int {
        let count = max(lhs.components.count, rhs.components.count)
        for index in 0..<count {
            let left = index < lhs.components.count ? lhs.components[index] : 0
            let right = index < rhs.components.count ? rhs.components[index] : 0
            if left != right {
                return left < right ? -1 : 1
            }
        }
        return 0
    }
}

/// The parts of a GitHub release (`GET /repos/{owner}/{repo}/releases/latest`) the updater needs.
public struct ReleaseInfo: Equatable, Sendable {
    public struct Asset: Equatable, Sendable {
        public let name: String
        public let downloadURL: URL
        public let size: Int
        /// "sha256:<hex>" when GitHub provides it.
        public let digest: String?

        public var sha256: String? {
            guard let digest, digest.lowercased().hasPrefix("sha256:") else { return nil }
            return String(digest.dropFirst("sha256:".count)).lowercased()
        }
    }

    public let tagName: String
    public let version: AppVersion
    public let pageURL: URL?
    public let notes: String
    public let isDraft: Bool
    public let isPrerelease: Bool
    public let assets: [Asset]

    public func asset(named name: String) -> Asset? {
        assets.first { $0.name == name }
    }

    public static func parse(_ data: Data) throws -> ReleaseInfo {
        let raw = try JSONDecoder().decode(RawRelease.self, from: data)
        guard let version = AppVersion(raw.tag_name) else {
            throw UpdateError.invalidRelease("无法识别的版本号 \(raw.tag_name)")
        }
        return ReleaseInfo(
            tagName: raw.tag_name,
            version: version,
            pageURL: raw.html_url.flatMap(URL.init(string:)),
            notes: raw.body ?? "",
            isDraft: raw.draft ?? false,
            isPrerelease: raw.prerelease ?? false,
            assets: (raw.assets ?? []).compactMap { asset in
                guard let url = URL(string: asset.browser_download_url) else { return nil }
                return Asset(name: asset.name, downloadURL: url, size: asset.size ?? 0, digest: asset.digest)
            }
        )
    }

    /// The release to install, if it is newer than `current` and carries the app archive.
    public func installableUpdate(over current: AppVersion, assetName: String) -> Asset? {
        guard !isDraft, !isPrerelease, version > current else { return nil }
        return asset(named: assetName)
    }

    private struct RawRelease: Decodable {
        let tag_name: String
        let html_url: String?
        let body: String?
        let draft: Bool?
        let prerelease: Bool?
        let assets: [RawAsset]?
    }

    private struct RawAsset: Decodable {
        let name: String
        let browser_download_url: String
        let size: Int?
        let digest: String?
    }
}

public enum UpdateError: LocalizedError, Equatable {
    case invalidRelease(String)
    case network(String)
    case verification(String)
    case install(String)

    public var errorDescription: String? {
        switch self {
        case .invalidRelease(let message),
             .network(let message),
             .verification(let message),
             .install(let message):
            return message
        }
    }
}
