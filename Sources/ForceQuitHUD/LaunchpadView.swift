import AppKit
import ForceQuitHUDCore
import SwiftUI

struct LaunchpadView: View {
    @ObservedObject var launchpad: LaunchpadController
    @ObservedObject var launcher: AppLauncher
    @ObservedObject var monitor: AppMonitor

    @FocusState private var isSearchFocused: Bool

    private let pageSize = 35

    private var filteredItems: [InstalledAppItem] {
        let query = launchpad.searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let category = query.isEmpty ? launchpad.selectedCategory : nil
        return InstalledAppItem.filter(launcher.items, category: category, query: query)
    }

    private var pages: [[InstalledAppItem]] {
        InstalledAppItem.paginate(filteredItems, pageSize: pageSize)
    }

    private var safePageIndex: Int {
        guard !pages.isEmpty else { return 0 }
        return min(max(launchpad.currentPage, 0), pages.count - 1)
    }

    var body: some View {
        let fullScreen = launchpad.isFullScreen
        let cornerRadius: CGFloat = fullScreen ? 0 : 22
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        ZStack {
            // Solid dark-tinted frosted surface prevents background text bleed-through during fade transitions.
            VisualEffectBackground(material: .hudWindow, blendingMode: .behindWindow)
                .clipShape(shape)

            shape.fill(Color(white: 0.08).opacity(fullScreen ? 0.68 : 0.72))

            if !fullScreen {
                shape.strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
            }

            if fullScreen {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture {
                        launchpad.hide(deactivateApp: true)
                    }
            }

            VStack(spacing: 0) {
                topBar(fullScreen: fullScreen)
                    .padding(.top, fullScreen ? 52 : 18)
                    .padding(.horizontal, fullScreen ? 44 : 20)

                categoryBar
                    .padding(.top, fullScreen ? 12 : 10)

                carouselSection(fullScreen: fullScreen)
                    .padding(.top, fullScreen ? 8 : 6)

                pageDotsBar
                    .padding(.top, 2)
                    .padding(.bottom, fullScreen ? 44 : 14)
            }
        }
        .clipShape(shape)
        .onAppear {
            launchpad.pageCountProvider = { pages.count }
            focusSearchFieldSoon()
        }
        .onChange(of: launchpad.focusToken) { _, _ in
            focusSearchFieldSoon()
        }
        .onChange(of: filteredItems.count) { _, _ in
            if launchpad.currentPage >= pages.count {
                launchpad.currentPage = max(0, pages.count - 1)
            }
        }
        .onChange(of: launchpad.selectedCategory) { _, _ in
            launchpad.currentPage = 0
        }
        .onChange(of: launchpad.searchText) { _, _ in
            launchpad.currentPage = 0
        }
    }

    private func focusSearchFieldSoon() {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(25))
            isSearchFocused = true
        }
    }

    private func topBar(fullScreen: Bool) -> some View {
        ZStack {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: fullScreen ? 13 : 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.68))

                TextField("搜索 Apps / Chrome Apps…", text: $launchpad.searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: fullScreen ? 14 : 13))
                    .foregroundStyle(.white)
                    .focused($isSearchFocused)
                    .onSubmit {
                        if let first = filteredItems.first {
                            open(first)
                        }
                    }

                if !launchpad.searchText.isEmpty {
                    Button {
                        launchpad.searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(.white.opacity(0.65))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 13)
            .padding(.vertical, fullScreen ? 8 : 6.5)
            .frame(width: fullScreen ? 320 : 280)
            .background(
                Capsule()
                    .fill(Color.white.opacity(0.14))
                    .overlay(
                        Capsule()
                            .strokeBorder(Color.white.opacity(0.20), lineWidth: 0.75)
                    )
            )

            HStack(spacing: 6) {
                Spacer()

                LaunchpadToolbarButton(
                    title: "Chrome Apps",
                    systemName: "globe",
                    helpText: "在 Finder 中打开 Chrome Apps 文件夹"
                ) {
                    launchpad.hide()
                    launcher.openChromeAppsFolder { message, isError in
                        monitor.showBanner(message, isError: isError)
                    }
                }

                LaunchpadToolbarButton(
                    title: "Apps",
                    systemName: "folder",
                    helpText: "在 Finder 中打开 /Applications 文件夹"
                ) {
                    launchpad.hide()
                    launcher.openApplicationsFolder { message, isError in
                        monitor.showBanner(message, isError: isError)
                    }
                }

                LaunchpadToolbarIconButton(
                    systemName: fullScreen
                        ? "arrow.down.right.and.arrow.up.left"
                        : "arrow.up.left.and.arrow.down.right",
                    helpText: fullScreen ? "切换为窗口模式" : "切换为全屏模式"
                ) {
                    launchpad.toggleFullScreen()
                }

                LaunchpadToolbarIconButton(
                    systemName: "arrow.clockwise",
                    helpText: "重新扫描应用与网页应用"
                ) {
                    launcher.refresh()
                }

                LaunchpadToolbarIconButton(
                    systemName: "xmark",
                    helpText: "关闭 Launchpad (ESC)"
                ) {
                    launchpad.hide(deactivateApp: true)
                }
            }
        }
    }

    private var categoryBar: some View {
        HStack(spacing: 8) {
            LaunchpadCategoryPill(
                title: "全部",
                count: launcher.count(for: nil),
                isSelected: launchpad.selectedCategory == nil
            ) {
                launchpad.selectedCategory = nil
            }
            LaunchpadCategoryPill(
                title: "Apps",
                count: launcher.count(for: .applications),
                isSelected: launchpad.selectedCategory == .applications
            ) {
                launchpad.selectedCategory = .applications
            }
            LaunchpadCategoryPill(
                title: "Chrome Apps",
                count: launcher.count(for: .chromeApps),
                isSelected: launchpad.selectedCategory == .chromeApps
            ) {
                launchpad.selectedCategory = .chromeApps
            }
            LaunchpadCategoryPill(
                title: "其他网页",
                count: launcher.count(for: .webApps),
                isSelected: launchpad.selectedCategory == .webApps
            ) {
                launchpad.selectedCategory = .webApps
            }
        }
    }

    private func carouselSection(fullScreen: Bool) -> some View {
        ZStack {
            if launcher.isScanning && launcher.items.isEmpty {
                VStack(spacing: 12) {
                    ProgressView()
                        .controlSize(.large)
                        .tint(.white)
                    Text("正在加载应用与 Chrome Apps…")
                        .font(.system(size: 14))
                        .foregroundStyle(.white.opacity(0.75))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if pages.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "square.grid.3x3")
                        .font(.system(size: 38))
                        .foregroundStyle(.white.opacity(0.45))
                    Text(launchpad.searchText.isEmpty ? "该分类下暂无应用" : "未找到匹配的应用")
                        .font(.system(size: 15))
                        .foregroundStyle(.white.opacity(0.72))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                LaunchpadCarouselRepresentable(
                    pages: pages,
                    currentPage: safePageIndex,
                    interactiveDragOffset: launchpad.interactiveDragOffset,
                    fullScreen: fullScreen,
                    runningPaths: monitor.runningBundlePaths,
                    iconRevision: launcher.iconRevision,
                    launcher: launcher,
                    onOpen: { item in open(item) },
                    onRevealInFinder: { item in
                        launchpad.hide()
                        launcher.revealInFinder(item) { message, isError in
                            monitor.showBanner(message, isError: isError)
                        }
                    },
                    onCopyPath: { item in
                        launcher.copyPath(item) { message, isError in
                            monitor.showBanner(message, isError: isError)
                        }
                    }
                )
            }

            if pages.count > 1 {
                HStack {
                    PageNavButton(
                        systemName: "chevron.left",
                        isEnabled: safePageIndex > 0
                    ) {
                        launchpad.previousPage()
                    }
                    Spacer()
                    PageNavButton(
                        systemName: "chevron.right",
                        isEnabled: safePageIndex < pages.count - 1
                    ) {
                        launchpad.nextPage()
                    }
                }
                .padding(.horizontal, fullScreen ? 16 : 8)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var pageDotsBar: some View {
        HStack(spacing: 10) {
            if pages.count > 1 {
                ForEach(0..<pages.count, id: \.self) { index in
                    Button {
                        launchpad.interactiveDragOffset = 0
                        launchpad.currentPage = index
                    } label: {
                        Circle()
                            .fill(Color.white.opacity(index == safePageIndex ? 0.95 : 0.32))
                            .frame(width: index == safePageIndex ? 8 : 7, height: index == safePageIndex ? 8 : 7)
                            .contentShape(Circle().inset(by: -6))
                    }
                    .buttonStyle(.plain)
                    .help("第 \(index + 1) / \(pages.count) 页")
                }
            }
        }
        .frame(height: 16)
    }

    private func open(_ item: InstalledAppItem) {
        launchpad.hide()
        launcher.openApp(item) { message, isError in
            monitor.showBanner(message, isError: isError)
        }
    }
}

private struct LaunchpadCategoryPill: View {
    let title: String
    let count: Int
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(title)
                    .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                Text("\(count)")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(isSelected ? Color.white.opacity(0.9) : Color.white.opacity(0.55))
            }
            .foregroundStyle(isSelected ? Color.white : Color.white.opacity(isHovered ? 0.92 : 0.72))
            .padding(.horizontal, 11)
            .padding(.vertical, 4.5)
            .background(
                Capsule()
                    .fill(isSelected ? Color.accentColor.opacity(0.75) : Color.white.opacity(isHovered ? 0.16 : 0.09))
                    .overlay(
                        Capsule()
                            .strokeBorder(Color.white.opacity(isSelected ? 0.35 : 0.14), lineWidth: 0.6)
                    )
            )
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovered = hovering
        }
    }
}

private struct LaunchpadToolbarButton: View {
    let title: String
    let systemName: String
    let helpText: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: systemName)
                    .font(.system(size: 10.5, weight: .semibold))
                Text(title)
                    .font(.system(size: 11, weight: .medium))
            }
            .foregroundStyle(.white.opacity(isHovered ? 1.0 : 0.84))
            .padding(.horizontal, 9)
            .padding(.vertical, 5.5)
            .background(
                Capsule()
                    .fill(Color.white.opacity(isHovered ? 0.22 : 0.11))
                    .overlay(
                        Capsule()
                            .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.6)
                    )
            )
        }
        .buttonStyle(.plain)
        .help(helpText)
        .onHover { hovering in
            isHovered = hovering
        }
    }
}

private struct LaunchpadToolbarIconButton: View {
    let systemName: String
    let helpText: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.white.opacity(isHovered ? 1.0 : 0.84))
                .frame(width: 26, height: 26)
                .background(
                    Circle()
                        .fill(Color.white.opacity(isHovered ? 0.22 : 0.11))
                        .overlay(
                            Circle()
                                .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.6)
                        )
                )
        }
        .buttonStyle(.plain)
        .help(helpText)
        .onHover { hovering in
            isHovered = hovering
        }
    }
}

private struct PageNavButton: View {
    let systemName: String
    let isEnabled: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.white.opacity(isEnabled ? (isHovered ? 0.95 : 0.60) : 0.15))
                .frame(width: 30, height: 52)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.white.opacity(isEnabled && isHovered ? 0.14 : 0.0))
                )
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .onHover { hovering in
            isHovered = hovering
        }
    }
}
