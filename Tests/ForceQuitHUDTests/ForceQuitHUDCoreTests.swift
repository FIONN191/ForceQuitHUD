import AppKit
import CoreGraphics
import Foundation
import SwiftUI
import Testing
@testable import ForceQuitHUDCore

@Suite("ForceQuitHUDCore Tests")
struct ForceQuitHUDCoreTests {
    @Test("Sort keeps regular apps alphabetical and pins Finder last")
    func sortApps() {
        let items = [
            AppItem(pid: 10, name: "Finder", bundleIdentifier: "com.apple.finder", isActive: false, isHidden: false, isFinishedLaunching: true),
            AppItem(pid: 20, name: "QuickTime Player", bundleIdentifier: "com.apple.QuickTimePlayerX", isActive: false, isHidden: false, isFinishedLaunching: true),
            AppItem(pid: 30, name: "Antigravity", bundleIdentifier: "com.google.antigravity", isActive: true, isHidden: false, isFinishedLaunching: true),
            AppItem(pid: 40, name: "ChatGPT", bundleIdentifier: "com.openai.chat", isActive: false, isHidden: false, isFinishedLaunching: true)
        ]

        let sorted = AppItem.sort(items)
        #expect(sorted.map(\.name) == ["Antigravity", "ChatGPT", "QuickTime Player", "Finder"])
    }

    @Test("Filter matches app name or bundle ID case-insensitively")
    func filterApps() {
        let items = [
            AppItem(pid: 1, name: "Finder", bundleIdentifier: "com.apple.finder", isActive: false, isHidden: false, isFinishedLaunching: true),
            AppItem(pid: 2, name: "System Settings", bundleIdentifier: "com.apple.systempreferences", isActive: false, isHidden: false, isFinishedLaunching: true)
        ]

        #expect(AppItem.filter(items, query: "").count == 2)
        #expect(AppItem.filter(items, query: "sys").map(\.name) == ["System Settings"])
        #expect(AppItem.filter(items, query: "preferences").map(\.name) == ["System Settings"])
    }

    @Test("Detects browsers and standalone web apps without matching unrelated apps")
    func detectBrowsersAndWebApps() {
        #expect(AppItem.isBrowserOrWebApp(bundleIdentifier: "com.apple.Safari"))
        #expect(AppItem.isBrowserOrWebApp(bundleIdentifier: "com.google.Chrome"))
        #expect(AppItem.isBrowserOrWebApp(bundleIdentifier: "com.citrolabs.ego.lite"))
        #expect(AppItem.isBrowserOrWebApp(bundleIdentifier: "company.thebrowser.Browser"))
        #expect(AppItem.isBrowserOrWebApp(bundleIdentifier: "com.google.Chrome.app.cadlkienfkclaiaibeoongdcgmdikeeg"))
        #expect(AppItem.isBrowserOrWebApp(bundleIdentifier: "com.citrolabs.ego.lite.app.mjoklplbddabcmpepnokjaffbmgbkkgg"))
        #expect(AppItem.isBrowserOrWebApp(bundleIdentifier: "com.apple.Safari.WebApp.1234"))
        #expect(AppItem.isBrowserOrWebApp(bundleIdentifier: "com.quark.desktop.app.dkkohaldfdkeohnijckjbaeehfpjfnnh"))
        #expect(AppItem.isBrowserOrWebApp(bundleIdentifier: "com.anthropic.claudefordesktop.artifact-app.c93914b7"))
        #expect(
            AppItem.isBrowserOrWebApp(
                bundleIdentifier: "com.unknown.pwa",
                bundleURL: URL(fileURLWithPath: "/Users/test/Applications/Chrome Apps.localized/Demo.app")
            )
        )

        #expect(!AppItem.isBrowserOrWebApp(bundleIdentifier: "com.apple.finder"))
        #expect(!AppItem.isBrowserOrWebApp(bundleIdentifier: "com.google.antigravity"))
        #expect(!AppItem.isBrowserOrWebApp(bundleIdentifier: "com.bytedance.douyin.webcastmate"))
        #expect(!AppItem.isBrowserOrWebApp(bundleIdentifier: "com.apple.systempreferences"))
    }

    @Test("Bulk quit targets exclude Finder and isolate web apps and AI apps")
    func bulkQuitTargets() {
        let items = [
            AppItem(pid: 1, name: "Antigravity", bundleIdentifier: "com.google.antigravity", isActive: true, isHidden: false, isFinishedLaunching: true, isWeb: false, isAI: true),
            AppItem(pid: 2, name: "ego lite", bundleIdentifier: "com.citrolabs.ego.lite", isActive: false, isHidden: false, isFinishedLaunching: true, isWeb: true, isAI: false),
            AppItem(pid: 3, name: "ChatGPT Web", bundleIdentifier: "com.google.Chrome.app.abc", isActive: false, isHidden: false, isFinishedLaunching: true, isWeb: true, isAI: true),
            AppItem(pid: 4, name: "Finder", bundleIdentifier: "com.apple.finder", isActive: false, isHidden: false, isFinishedLaunching: true, isWeb: false, isAI: false)
        ]

        #expect(AppItem.targets(for: .allApps, in: items).map(\.name) == ["Antigravity", "ego lite", "ChatGPT Web"])
        #expect(AppItem.targets(for: .allWeb, in: items).map(\.name) == ["ego lite", "ChatGPT Web"])
        #expect(AppItem.targets(for: .aiApps, in: items).map(\.name) == ["Antigravity", "ChatGPT Web"])
        #expect(AppItem.targets(for: .everything, in: items).map(\.name) == ["Antigravity", "ego lite", "ChatGPT Web"])

        let locked: Set<String> = [items[0].lockKey, items[1].lockKey]
        #expect(AppItem.targets(for: .allApps, in: items, excluding: locked).map(\.name) == ["ChatGPT Web"])
        #expect(AppItem.targets(for: .allWeb, in: items, excluding: locked).map(\.name) == ["ChatGPT Web"])
        #expect(AppItem.targets(for: .aiApps, in: items, excluding: locked).map(\.name) == ["ChatGPT Web"])
        #expect(AppItem.targets(for: .everything, in: items, excluding: locked).map(\.name) == ["ChatGPT Web"])
    }

    @Test("Detects Antigravity, ChatGPT, Claude, Orca, Muse and related AI apps")
    func detectAIApps() {
        #expect(AppItem.isAIApp(name: "Antigravity", bundleIdentifier: "com.google.antigravity"))
        #expect(AppItem.isAIApp(name: "ChatGPT", bundleIdentifier: "com.openai.codex"))
        #expect(AppItem.isAIApp(name: "ChatGPT", bundleIdentifier: "com.openai.chat"))
        #expect(AppItem.isAIApp(name: "Claude", bundleIdentifier: "com.anthropic.claudefordesktop"))
        #expect(AppItem.isAIApp(name: "Orca", bundleIdentifier: "com.stablyai.orca"))
        #expect(AppItem.isAIApp(name: "Muse", bundleIdentifier: "com.meta.endo"))
        #expect(AppItem.isAIApp(name: "MuseLink", bundleIdentifier: "io.github.aenvo.muselink"))
        #expect(AppItem.isAIApp(name: "Gemini", bundleIdentifier: "com.google.GeminiMacOS"))

        #expect(!AppItem.isAIApp(name: "Finder", bundleIdentifier: "com.apple.finder"))
        #expect(!AppItem.isAIApp(name: "Telegram", bundleIdentifier: "ru.keepcoder.Telegram"))
        #expect(!AppItem.isAIApp(name: "Clash Verge", bundleIdentifier: "io.github.clash-verge-rev.clash-verge-rev"))
    }

    @Test("Lock keys normalize bundle IDs and fall back to name when missing")
    func lockKeyNormalization() {
        let withBundle = AppItem(pid: 1, name: "Clash Verge", bundleIdentifier: "  Com.Clash.Verge ", isActive: false, isHidden: false, isFinishedLaunching: true)
        let withoutBundle = AppItem(pid: 2, name: "Custom App", bundleIdentifier: nil, isActive: false, isHidden: false, isFinishedLaunching: true)

        #expect(withBundle.lockKey == "com.clash.verge")
        #expect(withoutBundle.lockKey == "name:custom app")
    }

    @Test("AppCatalog discovers Chrome Apps, extra web app dirs, and Applications")
    func appCatalogDiscoveryAndFilter() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("ForceQuitHUDCatalog-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let home = tempRoot.appendingPathComponent("home", isDirectory: true)
        let sysApps = tempRoot.appendingPathComponent("Applications", isDirectory: true)
        let chromeApps = home.appendingPathComponent("Applications/Chrome Apps.localized", isDirectory: true)
        let egoApps = home.appendingPathComponent("Applications/ego (lite) Apps.localized", isDirectory: true)

        try fm.createDirectory(at: chromeApps.appendingPathComponent("ChatGPT.app"), withIntermediateDirectories: true)
        try fm.createDirectory(at: chromeApps.appendingPathComponent("GitHub.app"), withIntermediateDirectories: true)
        try fm.createDirectory(at: egoApps.appendingPathComponent("Google Flow.app"), withIntermediateDirectories: true)
        try fm.createDirectory(at: sysApps.appendingPathComponent("Obsidian.app"), withIntermediateDirectories: true)

        let folders = InstalledAppItem.discoverFolders(
            homeDirectory: home,
            systemApplicationsDirs: [sysApps],
            fileManager: fm
        )
        #expect(folders.map(\.title).contains("Chrome Apps"))
        #expect(folders.map(\.title).contains("ego (lite) Apps"))

        let items = InstalledAppItem.scan(folders: folders, fileManager: fm)
        #expect(InstalledAppItem.filter(items, category: .chromeApps, query: "").map(\.name) == ["ChatGPT", "GitHub"])
        #expect(InstalledAppItem.filter(items, category: .webApps, query: "").map(\.name) == ["Google Flow"])
        #expect(InstalledAppItem.filter(items, category: nil, query: "obs").map(\.name) == ["Obsidian"])

        let pages = InstalledAppItem.paginate(items, pageSize: 2)
        #expect(pages.count == 2)
        #expect(pages[0].count == 2)
        #expect(pages[1].count == 2)
        #expect(InstalledAppItem.paginate([], pageSize: 35).isEmpty)
    }

    @Test("Clamp origin keeps panel completely inside visible screen bounds")
    func clampOrigin() {
        let screen = CGRect(x: 0, y: 25, width: 1440, height: 875)
        let size = CGSize(width: 310, height: 390)

        let offBottomLeft = PanelGeometry.clampOrigin(CGPoint(x: -50, y: 0), size: size, within: screen)
        #expect(offBottomLeft.x == 12)
        #expect(offBottomLeft.y == 37)

        let offTopRight = PanelGeometry.clampOrigin(CGPoint(x: 2000, y: 2000), size: size, within: screen)
        #expect(offTopRight.x == CGFloat(1440 - 310 - 12))
        #expect(offTopRight.y == CGFloat(900 - 390 - 12))
    }

    @Test("Expanding from right-anchored collapsed ball keeps right edge anchored")
    func transitionAnchor() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let ballFrame = CGRect(x: 1370, y: 800, width: 48, height: 48)
        let expanded = PanelGeometry.transitionedFrame(
            from: ballFrame,
            to: PanelGeometry.expandedSize,
            within: screen
        )

        #expect(expanded.size == PanelGeometry.expandedSize)
        #expect(expanded.maxX == ballFrame.maxX)
        #expect(expanded.maxY == ballFrame.maxY)
        #expect(expanded.minX >= screen.minX + PanelGeometry.screenMargin)
    }

    @Test("Collapsing returns the ball to where it was before expanding")
    func collapseRestoresBallPosition() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 875)
        // Ball just below the vertical middle: expanding grows the panel upward,
        // which moves the panel's center into the top half.
        let ballFrame = CGRect(x: 1100, y: 380, width: 48, height: 48)
        let expanded = PanelGeometry.transitionedFrame(
            from: ballFrame,
            to: PanelGeometry.expandedSize,
            within: screen
        )
        #expect(expanded.minY == ballFrame.minY)

        // The old behaviour re-anchored on the panel and dropped the ball at its top corner.
        let reanchored = PanelGeometry.transitionedFrame(
            from: expanded,
            to: PanelGeometry.collapsedSize,
            within: screen
        )
        #expect(reanchored.origin != ballFrame.origin)

        let restored = PanelGeometry.restoredCollapsedFrame(
            ballOrigin: ballFrame.origin,
            expandedOriginAtOpen: expanded.origin,
            currentExpandedOrigin: expanded.origin,
            within: screen
        )
        #expect(restored == ballFrame)
    }

    @Test("Ball follows the expanded panel if it was dragged, and stays on screen")
    func collapseFollowsDraggedPanel() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 875)
        let ballOrigin = CGPoint(x: 1100, y: 380)
        let openedAt = CGPoint(x: 838, y: 380)

        let moved = PanelGeometry.restoredCollapsedFrame(
            ballOrigin: ballOrigin,
            expandedOriginAtOpen: openedAt,
            currentExpandedOrigin: CGPoint(x: 638, y: 280),
            within: screen
        )
        #expect(moved.origin == CGPoint(x: 900, y: 280))
        #expect(moved.size == PanelGeometry.collapsedSize)

        let offscreen = PanelGeometry.restoredCollapsedFrame(
            ballOrigin: ballOrigin,
            expandedOriginAtOpen: openedAt,
            currentExpandedOrigin: CGPoint(x: 1300, y: 380),
            within: screen
        )
        #expect(offscreen.maxX <= screen.maxX - PanelGeometry.screenMargin)
    }

    @Test("Morph pins ball and panel to their shared corner, so the window never needs to grow")
    func morphPlanSharedCorner() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 875)
        let ball = CGRect(x: 1100, y: 380, width: 48, height: 48)
        let panel = PanelGeometry.transitionedFrame(from: ball, to: PanelGeometry.expandedSize, within: screen)

        let plan = PanelGeometry.morphPlan(ball: ball, panel: panel)
        #expect(plan.bounds == panel)
        #expect(plan.anchorRight)
        #expect(!plan.anchorTop)
        #expect(plan.ballInset == .zero)
        #expect(plan.panelInset == .zero)

        let ballBack = PanelGeometry.frame(
            size: PanelGeometry.collapsedSize, inset: plan.ballInset,
            anchorRight: plan.anchorRight, anchorTop: plan.anchorTop, in: plan.bounds
        )
        #expect(ballBack == ball)
    }

    @Test("Morph round-trips shapes that do not share a corner")
    func morphPlanOffsetShapes() {
        let ball = CGRect(x: 40, y: 700, width: 48, height: 48)
        let panel = CGRect(x: 60, y: 300, width: 310, height: 390)
        let plan = PanelGeometry.morphPlan(ball: ball, panel: panel)
        #expect(plan.bounds == ball.union(panel))
        #expect(!plan.anchorRight)
        #expect(plan.anchorTop)

        for (rect, inset) in [(ball, plan.ballInset), (panel, plan.panelInset)] {
            let rebuilt = PanelGeometry.frame(
                size: rect.size, inset: inset,
                anchorRight: plan.anchorRight, anchorTop: plan.anchorTop, in: plan.bounds
            )
            #expect(rebuilt == rect)
        }

        // Dragging the window mid-morph moves the final shape with it.
        let dragged = plan.bounds.offsetBy(dx: -15, dy: 25)
        let landed = PanelGeometry.frame(
            size: ball.size, inset: plan.ballInset,
            anchorRight: plan.anchorRight, anchorTop: plan.anchorTop, in: dragged
        )
        #expect(landed == ball.offsetBy(dx: -15, dy: 25))
    }

    @Test("LaunchAgentManager writes valid XML plist and removes cleanly")
    func launchAgentLifecycle() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ForceQuitHUDTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let manager = LaunchAgentManager(label: "com.test.ForceQuitHUD", launchAgentsDirectory: tempDir)
        #expect(!manager.isEnabled)

        let appExec = "/Applications/ForceQuitHUD.app/Contents/MacOS/ForceQuitHUD"
        try manager.setEnabled(true, executablePath: appExec)
        #expect(manager.isEnabled)

        let data = try Data(contentsOf: manager.plistURL)
        let parsed = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        #expect(parsed?["Label"] as? String == "com.test.ForceQuitHUD")
        #expect(parsed?["RunAtLoad"] as? Bool == true)
        #expect((parsed?["ProgramArguments"] as? [String])?.first == appExec)

        let movedExec = "/Users/test/Apps/ForceQuitHUD.app/Contents/MacOS/ForceQuitHUD"
        try manager.syncPathIfEnabled(executablePath: movedExec)
        let updatedData = try Data(contentsOf: manager.plistURL)
        let updatedParsed = try PropertyListSerialization.propertyList(from: updatedData, format: nil) as? [String: Any]
        #expect((updatedParsed?["ProgramArguments"] as? [String])?.first == movedExec)

        try manager.setEnabled(false, executablePath: movedExec)
        #expect(!manager.isEnabled)
    }

    @Test("Versions compare numerically and ignore a leading v")
    func versionOrdering() throws {
        let v = { (text: String) throws -> AppVersion in try #require(AppVersion(text)) }
        #expect(try v("v1.10.0") > v("1.9.9"))
        #expect(try v("1.2") == v("1.2.0"))
        #expect(try v("1.2.1") > v("1.2"))
        #expect(try v("2.0.0-beta") == v("2.0.0"))
        #expect(AppVersion("") == nil)
        #expect(AppVersion("1.x") == nil)
        #expect(try v("v1.4.0").description == "1.4.0")
    }

    @Test("A newer published release with the app archive is offered as an update")
    func releaseParsing() throws {
        let json = """
        {"tag_name":"v1.2.0","html_url":"https://github.com/o/r/releases/tag/v1.2.0","body":"notes",
         "draft":false,"prerelease":false,
         "assets":[{"name":"ForceQuitHUD.zip","browser_download_url":"https://example.com/ForceQuitHUD.zip",
                    "size":1234,"digest":"sha256:ABCDEF"},
                   {"name":"other.txt","browser_download_url":"https://example.com/other.txt"}]}
        """
        let release = try ReleaseInfo.parse(Data(json.utf8))
        #expect(release.version == AppVersion("1.2.0"))
        let current = try #require(AppVersion("1.1.0"))
        let asset = try #require(release.installableUpdate(over: current, assetName: "ForceQuitHUD.zip"))
        #expect(asset.size == 1234)
        #expect(asset.sha256 == "abcdef")
        #expect(release.installableUpdate(over: try #require(AppVersion("1.2.0")), assetName: "ForceQuitHUD.zip") == nil)
        #expect(release.installableUpdate(over: try #require(AppVersion("1.1.0")), assetName: "Missing.zip") == nil)
    }

    @Test("Drafts and prereleases are never installed")
    func prereleaseIgnored() throws {
        let json = """
        {"tag_name":"v9.0.0","prerelease":true,
         "assets":[{"name":"ForceQuitHUD.zip","browser_download_url":"https://example.com/a.zip"}]}
        """
        let release = try ReleaseInfo.parse(Data(json.utf8))
        #expect(release.installableUpdate(over: try #require(AppVersion("1.0.0")), assetName: "ForceQuitHUD.zip") == nil)
        #expect(throws: UpdateError.self) {
            try ReleaseInfo.parse(Data(#"{"tag_name":"latest"}"#.utf8))
        }
    }

    @Test("AppLoginItemsHelper normalizes paths, escapes AppleScript, and protects system apps")
    func appLoginItemsAndUninstallGuards() {
        #expect(AppLoginItemsHelper.normalizePath(" /Applications/Demo.app/ ") == "/Applications/Demo.app")
        #expect(AppLoginItemsHelper.parsePaths("/Applications/A.app\n/Applications/B.app/\n\n") == [
            "/Applications/A.app",
            "/Applications/B.app"
        ])
        #expect(AppLoginItemsHelper.escapeAppleScriptString(#"/Applications/My "App"\One.app"#) == #"/Applications/My \"App\"\\One.app"#)

        #expect(AppLoginItemsHelper.canToggleLoginItem(bundleURL: URL(fileURLWithPath: "/Applications/Clocker.app")))
        #expect(!AppLoginItemsHelper.canToggleLoginItem(bundleURL: URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")))
        #expect(!AppLoginItemsHelper.canToggleLoginItem(bundleURL: nil))

        #expect(AppLoginItemsHelper.canUninstall(bundleURL: URL(fileURLWithPath: "/Applications/Clocker.app")))
        #expect(AppLoginItemsHelper.canUninstall(bundleURL: URL(fileURLWithPath: "/Users/test/Applications/Demo.app")))
        #expect(!AppLoginItemsHelper.canUninstall(bundleURL: URL(fileURLWithPath: "/System/Applications/Safari.app")))
        #expect(!AppLoginItemsHelper.canUninstall(bundleURL: URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")))
        #expect(!AppLoginItemsHelper.canUninstall(bundleURL: nil))
    }

    @Test("Sort respects pinned apps, custom drag order, and reorderedKeys")
    func sortPinnedAndCustomOrder() {
        let finder = AppItem(pid: 1, name: "Finder", bundleIdentifier: "com.apple.finder", isActive: false, isHidden: false, isFinishedLaunching: true)
        let alpha = AppItem(pid: 2, name: "Alpha", bundleIdentifier: "com.test.alpha", isActive: false, isHidden: false, isFinishedLaunching: true)
        let beta = AppItem(pid: 3, name: "Beta", bundleIdentifier: "com.test.beta", isActive: false, isHidden: false, isFinishedLaunching: true)
        let gamma = AppItem(pid: 4, name: "Gamma", bundleIdentifier: "com.test.gamma", isActive: false, isHidden: false, isFinishedLaunching: true)

        let pinnedSorted = AppItem.sort(
            [finder, alpha, beta, gamma],
            pinnedKeys: [gamma.lockKey, finder.lockKey],
            customOrderKeys: [beta.lockKey, alpha.lockKey]
        )
        #expect(pinnedSorted.map(\.name) == ["Gamma", "Finder", "Beta", "Alpha"])

        let unpinnedFinderSorted = AppItem.sort(
            [finder, alpha, beta, gamma],
            pinnedKeys: [gamma.lockKey],
            customOrderKeys: [beta.lockKey, alpha.lockKey]
        )
        #expect(unpinnedFinderSorted.map(\.name) == ["Gamma", "Beta", "Alpha", "Finder"])

        let customFinderSorted = AppItem.sort(
            [finder, alpha, beta, gamma],
            pinnedKeys: [],
            customOrderKeys: [beta.lockKey, finder.lockKey, alpha.lockKey, gamma.lockKey]
        )
        #expect(customFinderSorted.map(\.name) == ["Beta", "Finder", "Alpha", "Gamma"])

        #expect(AppItem.reorderedKeys(["a", "b", "c"], moving: "c", to: "a") == ["c", "a", "b"])
        #expect(AppItem.reorderedKeys(["a", "b", "c"], moving: "a", to: "c") == ["b", "c", "a"])
    }

    @Test("AppActivator prefers bundle reopen and filters helper/offscreen windows")
    func appActivatorStrategyAndWindowFiltering() {
        let cutKitURL = URL(fileURLWithPath: "/Applications/CutKit.app")
        #expect(AppActivator.strategy(bundleURL: cutKitURL) == .reopenBundle(cutKitURL.standardizedFileURL))
        #expect(AppActivator.strategy(bundleURL: nil) == .activatePIDOnly)

        let pid: pid_t = 59619
        let helperAndMinimizedOnly = [
            // Offscreen minimized main window
            WindowSnapshot(ownerPID: pid, layer: 0, isOnScreen: false, alpha: 1.0, bounds: CGRect(x: 86, y: 39, width: 880, height: 890)),
            // AppKit 36pt titlebar helper surface
            WindowSnapshot(ownerPID: pid, layer: 0, isOnScreen: true, alpha: 1.0, bounds: CGRect(x: 0, y: 0, width: 1470, height: 36)),
            // Floating layer-3 overlay
            WindowSnapshot(ownerPID: pid, layer: 3, isOnScreen: true, alpha: 1.0, bounds: CGRect(x: 10, y: 10, width: 300, height: 300)),
            // Transparent window
            WindowSnapshot(ownerPID: pid, layer: 0, isOnScreen: true, alpha: 0.0, bounds: CGRect(x: 10, y: 10, width: 500, height: 400))
        ]
        #expect(!AppActivator.hasVisibleStandardWindow(pid: pid, in: helperAndMinimizedOnly))

        let withRealMainWindow = helperAndMinimizedOnly + [
            WindowSnapshot(ownerPID: pid, layer: 0, isOnScreen: true, alpha: 1.0, bounds: CGRect(x: 86, y: 39, width: 880, height: 890))
        ]
        #expect(AppActivator.hasVisibleStandardWindow(pid: pid, in: withRealMainWindow))
        #expect(!AppActivator.hasVisibleStandardWindow(pid: 99999, in: withRealMainWindow))
    }

    @Test("Row tap gesture fires both during search filter (.subviews mask) and normal reorder mode (.all mask)")
    @MainActor
    func rowTapGestureFiresDuringSearchAndNormalMode() {
        _ = NSApplication.shared

        func simulateRowClick(allowDragReorder: Bool) -> Int {
            var taps = 0
            let row = HStack {
                Text("CutKit")
                Spacer()
            }
            .frame(width: 200, height: 33)
            .contentShape(Rectangle())
            .onTapGesture { taps += 1 }
            .gesture(
                DragGesture(minimumDistance: 5)
                    .onChanged { _ in },
                including: allowDragReorder ? .all : .subviews
            )

            let panel = NSPanel(
                contentRect: CGRect(x: 100, y: 100, width: 200, height: 33),
                styleMask: [.nonactivatingPanel, .borderless],
                backing: .buffered,
                defer: false
            )
            let hosting = NSHostingView(rootView: row)
            hosting.frame = CGRect(x: 0, y: 0, width: 200, height: 33)
            panel.contentView = hosting
            hosting.layoutSubtreeIfNeeded()

            let pt = CGPoint(x: 60, y: 16)
            let now = ProcessInfo.processInfo.systemUptime
            let down = NSEvent.mouseEvent(
                with: .leftMouseDown, location: pt, modifierFlags: [], timestamp: now,
                windowNumber: panel.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1.0
            )!
            let up = NSEvent.mouseEvent(
                with: .leftMouseUp, location: pt, modifierFlags: [], timestamp: now + 0.04,
                windowNumber: panel.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 0.0
            )!
            hosting.mouseDown(with: down)
            hosting.mouseUp(with: up)
            RunLoop.main.run(until: Date().addingTimeInterval(0.03))
            return taps
        }

        #expect(simulateRowClick(allowDragReorder: false) == 1)
        #expect(simulateRowClick(allowDragReorder: true) == 1)
    }

    @Test("SystemMetricsCalculator computes CPU, VRAM percentages, and selects die temperature")
    func systemMetricsCalculations() {
        let prev = CPUTickSample(user: 100, system: 50, idle: 300, nice: 50)
        let curr = CPUTickSample(user: 140, system: 60, idle: 350, nice: 50)
        // deltaTotal = 100, deltaActive = 50 -> 50%
        #expect(SystemMetricsCalculator.cpuUsagePercent(previous: prev, current: curr) == 50.0)
        #expect(SystemMetricsCalculator.cpuUsagePercent(previous: prev, current: prev) == nil)

        #expect(SystemMetricsCalculator.vramPercent(usedBytes: 2_147_483_648, budgetBytes: 8_589_934_592) == 25.0)
        #expect(SystemMetricsCalculator.vramPercent(usedBytes: 100, budgetBytes: 0) == nil)

        let readings: [(name: String, celsius: Double)] = [
            ("PMU tdie1", 60.0),
            ("PMU tdie2", 64.0),
            ("PMU tdev2", 48.0),
            ("gas gauge battery", 35.0),
            ("NAND CH0 temp", 42.0),
            ("bad sensor", -5.0)
        ]
        #expect(SystemMetricsCalculator.selectTemperature(from: readings) == 62.0)
        #expect(SystemMetricsCalculator.selectBatteryTemperature(from: readings) == 35.0)

        let snapshot = SystemMetricsSnapshot(
            cpuPercent: 23.6,
            vramPercent: 18.2,
            vramUsedBytes: 2_000_000_000,
            vramAllocatedBytes: 3_000_000_000,
            vramBudgetBytes: 11_453_251_584,
            gpuUtilizationPercent: 42.0,
            memoryPercent: 61.0,
            temperatureCelsius: 61.4,
            batteryTemperatureCelsius: 35.0
        )
        #expect(snapshot.cpuText == "24%")
        #expect(snapshot.vramText == "18%")
        #expect(snapshot.temperatureText == "61°C")
        #expect(SystemMetricsSnapshot.empty.cpuText == "--")
        #expect(SystemMetricsSnapshot.empty.vramText == "--")
        #expect(SystemMetricsSnapshot.empty.temperatureText == "--")
    }
}
