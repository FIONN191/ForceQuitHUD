import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

/// Lightweight snapshot of a WindowServer window entry for visibility checks and unit tests.
public struct WindowSnapshot: Equatable, Sendable {
    public let ownerPID: pid_t
    public let layer: Int
    public let isOnScreen: Bool
    public let alpha: Double
    public let bounds: CGRect

    public init(ownerPID: pid_t, layer: Int, isOnScreen: Bool, alpha: Double, bounds: CGRect) {
        self.ownerPID = ownerPID
        self.layer = layer
        self.isOnScreen = isOnScreen
        self.alpha = alpha
        self.bounds = bounds
    }
}

/// Strategy used to bring a running application and its windows to the foreground.
public enum AppActivationStrategy: Equatable, Sendable {
    case reopenBundle(URL)
    case activatePIDOnly
}

public enum AppActivationOutcome: Equatable, Sendable {
    case activated
    case exited
    case failed(String)
}

/// Brings running or installed macOS applications to the foreground and restores minimized or closed windows.
public enum AppActivator {
    private static let minStandardWindowWidth: CGFloat = 80
    private static let minStandardWindowHeight: CGFloat = 60

    /// Chooses the activation strategy. Whenever a bundle URL exists, LaunchServices reopen (`rapp`)
    /// is preferred so minimized Dock windows deminiaturize, closed main windows reopen, and
    /// macOS 14+ cooperative activation succeeds from a non-activating accessory panel.
    public static func strategy(bundleURL: URL?) -> AppActivationStrategy {
        if let bundleURL {
            return .reopenBundle(bundleURL.standardizedFileURL)
        }
        return .activatePIDOnly
    }

    /// Returns true if `snapshots` contains at least one visible standard (layer-0) window for `pid`,
    /// ignoring tiny titlebar/toolbar helper surfaces (such as 1470x36 or 54x54 XPC helper windows).
    public static func hasVisibleStandardWindow(pid: pid_t, in snapshots: [WindowSnapshot]) -> Bool {
        guard pid > 0 else { return false }
        return snapshots.contains { win in
            win.ownerPID == pid
                && win.layer == 0
                && win.isOnScreen
                && win.alpha > 0.01
                && win.bounds.width >= minStandardWindowWidth
                && win.bounds.height >= minStandardWindowHeight
        }
    }

    /// Queries WindowServer for currently visible standard windows belonging to `pid`.
    public static func hasVisibleStandardWindow(pid: pid_t) -> Bool {
        guard pid > 0 else { return false }
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let rawList = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return false
        }
        let snapshots: [WindowSnapshot] = rawList.compactMap { info in
            guard let ownerPID = info[kCGWindowOwnerPID as String] as? Int32 else { return nil }
            let layer = info[kCGWindowLayer as String] as? Int ?? 0
            let onScreen = (info[kCGWindowIsOnscreen as String] as? Bool) ?? true
            let alpha = info[kCGWindowAlpha as String] as? Double ?? 1.0
            var rect = CGRect.zero
            if let dict = info[kCGWindowBounds as String] as? NSDictionary {
                CGRectMakeWithDictionaryRepresentation(dict, &rect)
            }
            return WindowSnapshot(
                ownerPID: ownerPID,
                layer: layer,
                isOnScreen: onScreen,
                alpha: alpha,
                bounds: rect
            )
        }
        return hasVisibleStandardWindow(pid: pid, in: snapshots)
    }

    /// Activates a running application by PID, unhiding it and restoring minimized or closed windows.
    @MainActor
    public static func activateRunningApp(
        pid: pid_t,
        fallbackBundleURL: URL? = nil
    ) async -> AppActivationOutcome {
        guard let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated else {
            return .exited
        }

        NSApp.keyWindow?.makeFirstResponder(nil)

        if app.isHidden {
            _ = app.unhide()
        }

        switch strategy(bundleURL: app.bundleURL ?? fallbackBundleURL) {
        case .reopenBundle(let bundleURL):
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            do {
                let opened = try await NSWorkspace.shared.openApplication(at: bundleURL, configuration: config)
                if opened.processIdentifier != pid, !app.isTerminated, !app.isActive {
                    _ = app.activate(options: .activateAllWindows)
                }
                await restoreMinimizedWindowIfNeeded(pid: pid)
                return .activated
            } catch {
                let ok = app.activate(options: .activateAllWindows)
                await restoreMinimizedWindowIfNeeded(pid: pid)
                return ok ? .activated : .failed(error.localizedDescription)
            }

        case .activatePIDOnly:
            let ok = app.activate(options: .activateAllWindows)
            await restoreMinimizedWindowIfNeeded(pid: pid)
            return ok ? .activated : .failed("系统拒绝了窗口激活请求")
        }
    }

    /// Opens an installed app bundle, or unhides and pops its window if already running.
    @MainActor
    public static func openOrActivateBundle(at url: URL) async -> Result<Void, Error> {
        NSApp.keyWindow?.makeFirstResponder(nil)

        let standardized = url.standardizedFileURL
        let matchingApps = NSWorkspace.shared.runningApplications.filter {
            !$0.isTerminated && $0.bundleURL?.standardizedFileURL == standardized
        }
        for running in matchingApps where running.isHidden {
            _ = running.unhide()
        }

        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        do {
            let opened = try await NSWorkspace.shared.openApplication(at: standardized, configuration: config)
            let pid = opened.processIdentifier
            if pid > 0 {
                await restoreMinimizedWindowIfNeeded(pid: pid)
            }
            return .success(())
        } catch {
            return .failure(error)
        }
    }

    /// Silent post-check fallback: if the target process still has no on-screen standard window and
    /// Accessibility is already granted (checked without prompting), deminiaturize its first minimized AXWindow.
    @MainActor
    private static func restoreMinimizedWindowIfNeeded(pid: pid_t) async {
        guard !hasVisibleStandardWindow(pid: pid) else { return }
        try? await Task.sleep(for: .milliseconds(80))
        guard !hasVisibleStandardWindow(pid: pid), AXIsProcessTrusted() else { return }

        let appElement = AXUIElementCreateApplication(pid)
        var value: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(appElement, "AXWindows" as CFString, &value)
        guard err == .success, let windows = value as? [AXUIElement] else { return }

        for window in windows {
            var minVal: CFTypeRef?
            if AXUIElementCopyAttributeValue(window, "AXMinimized" as CFString, &minVal) == .success,
               let isMin = minVal as? Bool,
               isMin {
                _ = AXUIElementSetAttributeValue(window, "AXMinimized" as CFString, kCFBooleanFalse)
                _ = AXUIElementPerformAction(window, "AXRaise" as CFString)
                break
            }
        }
    }
}
