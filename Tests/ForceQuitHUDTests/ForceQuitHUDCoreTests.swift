import CoreGraphics
import Foundation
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
}
