import AppKit
import ForceQuitHUDCore
import SwiftUI

struct HUDContentView: View {
    @ObservedObject var controller: HUDController
    @ObservedObject var monitor: AppMonitor
    @ObservedObject var updater: UpdateManager
    @State private var searchText = ""
    @State private var isBallHovered = false
    @State private var isBallPressed = false

    private var filteredItems: [AppItem] {
        AppItem.filter(monitor.items, query: searchText)
    }

    private static let ballRadius = PanelGeometry.collapsedSize.width / 2
    private static let panelRadius: CGFloat = 14

    var body: some View {
        let morph = controller.morph
        let showsBall = morph.showsBall
        let size = showsBall ? PanelGeometry.collapsedSize : PanelGeometry.expandedSize
        let shape = RoundedRectangle(
            cornerRadius: showsBall ? Self.ballRadius : Self.panelRadius,
            style: .continuous
        )
        let offset = morph.currentOffset

        surface(shape: shape, showsBall: showsBall)
            .frame(width: size.width, height: size.height)
            .overlay(alignment: morph.alignment) {
                // Always mounted (just hidden while collapsed), so expanding never pays to build the list.
                expandedPanelContent
                    .frame(
                        width: PanelGeometry.expandedSize.width,
                        height: PanelGeometry.expandedSize.height
                    )
                    .opacity(showsBall ? 0 : 1)
                    .animation(
                        showsBall ? .easeIn(duration: 0.07) : .easeOut(duration: 0.14).delay(0.04),
                        value: showsBall
                    )
                    // Keep the controls still on screen while the surface around them resizes.
                    .offset(
                        x: morph.panelOffset.width - offset.width,
                        y: morph.panelOffset.height - offset.height
                    )
                    .allowsHitTesting(!showsBall)
                    .accessibilityHidden(showsBall)
            }
            .overlay {
                ballGlyph
                    .opacity(showsBall ? 1 : 0)
                    .animation(
                        showsBall ? .easeOut(duration: 0.1).delay(0.07) : .easeIn(duration: 0.06),
                        value: showsBall
                    )
                    .allowsHitTesting(false)
            }
            .clipShape(shape)
            .scaleEffect(showsBall && isBallPressed ? 0.94 : 1)
            .overlay {
                if showsBall {
                    FloatingBallInteractiveOverlay(
                        isHovered: $isBallHovered,
                        isPressed: $isBallPressed,
                        onTap: {
                            controller.setCollapsed(false)
                        },
                        onMoveEnded: { origin in
                            controller.saveOrigin(origin)
                        },
                        contextMenuProvider: {
                            controller.buildContextMenu()
                        }
                    )
                    .help("点击展开强制退出列表，拖动可移动位置，右键打开菜单")
                }
            }
            .offset(offset)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: morph.alignment)
            .onChange(of: showsBall) { _, isBall in
                if !isBall {
                    isBallHovered = false
                    isBallPressed = false
                }
            }
    }

    /// The frosted surface shared by the ball and the panel; only its size and corner radius change.
    private func surface(shape: RoundedRectangle, showsBall: Bool) -> some View {
        ZStack {
            VisualEffectBackground(material: .hudWindow, blendingMode: .behindWindow)
                .clipShape(shape)

            shape.fill(Color.white.opacity(showsBall ? (isBallHovered ? 0.12 : 0.04) : 0))

            shape.strokeBorder(
                Color.white.opacity(showsBall ? (isBallHovered ? 0.36 : 0.18) : 0.16),
                lineWidth: 1
            )
        }
    }

    private var ballGlyph: some View {
        VStack(spacing: 1) {
            Image(systemName: "bolt.circle.fill")
                .symbolRenderingMode(.monochrome)
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(.primary.opacity(0.92))
            Text("\(monitor.items.count)")
                .font(.system(size: 9, weight: .bold, design: .rounded))
                .foregroundStyle(.secondary)
        }
        .scaleEffect(isBallHovered ? 1.06 : 1.0)
        .animation(.easeOut(duration: 0.14), value: isBallHovered)
        .frame(width: PanelGeometry.collapsedSize.width, height: PanelGeometry.collapsedSize.height)
        .overlay(alignment: .topTrailing) {
            if updater.availableRelease != nil {
                Circle()
                    .fill(Color.accentColor)
                    .frame(width: 7, height: 7)
                    .offset(x: -7, y: 7)
                    .help("有新版本可以更新")
            }
        }
    }

    @ViewBuilder
    private var updateStrip: some View {
        if let release = updater.installingRelease {
            HStack(spacing: 6) {
                ProgressView()
                    .controlSize(.mini)
                Text("正在下载并安装 \(release.tagName)…")
                    .font(.system(size: 11))
                Spacer()
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(Color.accentColor.opacity(0.12))
        } else if let release = updater.availableRelease {
            HStack(spacing: 6) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.accentColor)
                Text("发现新版本 \(release.tagName)")
                    .font(.system(size: 11, weight: .medium))
                Spacer()
                Button("更新") {
                    updater.installAvailableUpdate()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.mini)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
            .background(Color.accentColor.opacity(0.12))
        } else if let message = updater.message {
            HStack(spacing: 6) {
                Image(systemName: updater.isMessageError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                    .font(.system(size: 10))
                Text(message)
                    .font(.system(size: 11))
                    .lineLimit(1)
                Spacer()
            }
            .foregroundStyle(updater.isMessageError ? Color.orange : Color.secondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(Color.primary.opacity(0.06))
        } else if updater.phase == .checking {
            HStack(spacing: 6) {
                ProgressView()
                    .controlSize(.mini)
                Text("正在检查更新…")
                    .font(.system(size: 11))
                Spacer()
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
        }
    }

    private var expandedPanelContent: some View {
        VStack(spacing: 0) {
            headerBar
            Divider().opacity(0.35)
            searchBar
            appListSection
            updateStrip
            statusStrip
            Divider().opacity(0.35)
            footerBar
        }
    }

    private var headerBar: some View {
        ZStack {
            WindowDragArea { origin in
                controller.saveOrigin(origin)
            }

            HStack(spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "bolt.circle.fill")
                        .symbolRenderingMode(.monochrome)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.primary.opacity(0.92))

                    Text("强制退出")
                        .font(.system(size: 13, weight: .semibold))

                    Text("\(monitor.items.count)")
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Color.primary.opacity(0.10))
                        .clipShape(Capsule())
                }
                .allowsHitTesting(false)

                Spacer()

                HeaderIconButton(
                    systemName: "circle.inset.filled",
                    helpText: "折叠为悬浮球"
                ) {
                    controller.setCollapsed(true)
                }

                HeaderIconButton(
                    systemName: "xmark",
                    helpText: "隐藏到菜单栏"
                ) {
                    controller.hidePanel()
                }
            }
            .padding(.horizontal, 12)
        }
        .frame(height: 38)
    }

    private var searchBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)

            TextField("筛选应用...", text: $searchText)
                .textFieldStyle(.plain)
                .font(.system(size: 12))

            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Color.primary.opacity(0.07))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
    }

    private var appListSection: some View {
        Group {
            if filteredItems.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "app.dashed")
                        .font(.system(size: 22))
                        .foregroundStyle(.secondary)
                    Text(searchText.isEmpty ? "没有可退出的桌面应用" : "未找到匹配应用")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 3) {
                        ForEach(filteredItems) { item in
                            AppRowView(
                                item: item,
                                icon: monitor.icon(for: item),
                                isTerminating: monitor.terminatingPIDs.contains(item.pid),
                                onForceQuit: {
                                    monitor.terminate(item, force: true)
                                },
                                onGracefulQuit: {
                                    monitor.terminate(item, force: false)
                                }
                            )
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 6)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var statusStrip: some View {
        if let message = controller.launchError ?? monitor.bannerMessage {
            let isError = controller.launchError != nil || monitor.isBannerError
            HStack(spacing: 6) {
                Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                    .font(.system(size: 10))
                Text(message)
                    .font(.system(size: 11))
                    .lineLimit(1)
                Spacer()
            }
            .foregroundStyle(isError ? Color.orange : Color.secondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(Color.primary.opacity(0.06))
        }
    }

    private var footerBar: some View {
        HStack(spacing: 10) {
            Toggle(
                isOn: Binding(
                    get: { controller.launchAtLogin },
                    set: { controller.setLaunchAtLogin($0) }
                )
            ) {
                Text("开机自启")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .toggleStyle(.switch)
            .controlSize(.mini)

            Spacer()

            HeaderIconButton(
                systemName: "waveform.path.ecg",
                helpText: "打开活动监视器"
            ) {
                controller.openActivityMonitor()
            }

            HeaderIconButton(
                systemName: "arrow.counterclockwise",
                helpText: "重置窗口位置"
            ) {
                controller.resetPosition()
            }

            HeaderIconButton(
                systemName: "power",
                helpText: "退出 ForceQuitHUD"
            ) {
                controller.quitApp()
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 34)
    }
}

private struct AppRowView: View {
    let item: AppItem
    let icon: NSImage
    let isTerminating: Bool
    let onForceQuit: () -> Void
    let onGracefulQuit: () -> Void

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 8) {
            Image(nsImage: icon)
                .resizable()
                .interpolation(.high)
                .frame(width: 22, height: 22)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(item.name)
                        .font(.system(size: 12.5, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.tail)

                    if item.isActive {
                        Circle()
                            .fill(Color.green.opacity(0.85))
                            .frame(width: 5, height: 5)
                            .help("当前前台应用")
                    }
                }
            }

            Spacer(minLength: 4)

            if isTerminating {
                ProgressView()
                    .controlSize(.small)
                    .padding(.trailing, 4)
            } else {
                if isHovered && !item.isFinder {
                    Button(action: onGracefulQuit) {
                        Image(systemName: "minus.circle")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("常规退出（允许保存提示）")
                }

                Button(action: onForceQuit) {
                    Text(item.isFinder ? "重启" : "强退")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(item.isFinder ? Color.primary : Color.white)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3.5)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(
                                    item.isFinder
                                        ? Color.primary.opacity(isHovered ? 0.18 : 0.10)
                                        : Color.red.opacity(isHovered ? 0.92 : 0.72)
                                )
                        )
                }
                .buttonStyle(.plain)
                .help(item.isFinder ? "重启 Finder" : "立即强制退出")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5.5)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(isHovered ? 0.09 : 0.0))
        )
        .contentShape(Rectangle())
        .onHover { hovering in
            isHovered = hovering
        }
    }
}

private struct HeaderIconButton: View {
    let systemName: String
    let helpText: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(isHovered ? .primary : .secondary)
                .frame(width: 22, height: 22)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.primary.opacity(isHovered ? 0.12 : 0.0))
                )
        }
        .buttonStyle(.plain)
        .help(helpText)
        .onHover { hovering in
            isHovered = hovering
        }
    }
}
