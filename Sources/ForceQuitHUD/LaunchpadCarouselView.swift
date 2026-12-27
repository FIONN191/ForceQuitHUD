import AppKit
import ForceQuitHUDCore
import SwiftUI

/// Native AppKit + CoreAnimation horizontal paging carousel for 120Hz Launchpad scrolling.
/// All pages stay mounted in one clipped strip layer so rapid paging never flashes blank or rebuilds SwiftUI trees.
struct LaunchpadCarouselRepresentable: NSViewRepresentable {
    let pages: [[InstalledAppItem]]
    let currentPage: Int
    let interactiveDragOffset: CGFloat
    let fullScreen: Bool
    let runningPaths: Set<String>
    let iconRevision: Int
    let launcher: AppLauncher
    let onOpen: (InstalledAppItem) -> Void
    let onRevealInFinder: (InstalledAppItem) -> Void
    let onCopyPath: (InstalledAppItem) -> Void

    func makeNSView(context: Context) -> LaunchpadCarouselNSView {
        let view = LaunchpadCarouselNSView()
        view.onOpen = onOpen
        view.onRevealInFinder = onRevealInFinder
        view.onCopyPath = onCopyPath
        return view
    }

    func updateNSView(_ nsView: LaunchpadCarouselNSView, context: Context) {
        nsView.onOpen = onOpen
        nsView.onRevealInFinder = onRevealInFinder
        nsView.onCopyPath = onCopyPath
        nsView.update(
            pages: pages,
            currentPage: currentPage,
            interactiveDragOffset: interactiveDragOffset,
            fullScreen: fullScreen,
            runningPaths: runningPaths,
            iconRevision: iconRevision,
            launcher: launcher
        )
    }
}

final class LaunchpadCarouselNSView: NSView {
    var onOpen: ((InstalledAppItem) -> Void)?
    var onRevealInFinder: ((InstalledAppItem) -> Void)?
    var onCopyPath: ((InstalledAppItem) -> Void)?

    private let stripLayer = CALayer()
    private var tileViews: [LaunchpadTileNSView] = []
    private var renderedPageSignature: [String] = []
    private var renderedFullScreen: Bool?
    private var renderedRunningPaths: Set<String> = []
    private var renderedIconRevision: Int = -1
    private var renderedPages: [[InstalledAppItem]] = []
    private var renderedPageIndex: Int = 0
    private var lastBoundsSize: CGSize = .zero
    private var lastInteractiveOffset: CGFloat = 0

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = true
        stripLayer.anchorPoint = .zero
        stripLayer.position = .zero
        stripLayer.actions = [
            "position": NSNull(),
            "bounds": NSNull()
        ]
        layer?.addSublayer(stripLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(
        pages: [[InstalledAppItem]],
        currentPage: Int,
        interactiveDragOffset: CGFloat,
        fullScreen: Bool,
        runningPaths: Set<String>,
        iconRevision: Int,
        launcher: AppLauncher
    ) {
        let signature = pages.map { page in page.map(\.id).joined(separator: "|") }
        let needsRebuild = signature != renderedPageSignature || fullScreen != renderedFullScreen
        let pageChanged = currentPage != renderedPageIndex
        let dragChanged = interactiveDragOffset != lastInteractiveOffset

        if needsRebuild {
            renderedPageSignature = signature
            renderedFullScreen = fullScreen
            renderedPages = pages
            renderedRunningPaths = runningPaths
            renderedIconRevision = iconRevision
            rebuildTiles(pages: pages, fullScreen: fullScreen, runningPaths: runningPaths, launcher: launcher)
            layoutStrip(animated: false, interactiveDragOffset: interactiveDragOffset, targetPage: currentPage)
            renderedPageIndex = currentPage
            lastInteractiveOffset = interactiveDragOffset
            return
        }

        if runningPaths != renderedRunningPaths {
            renderedRunningPaths = runningPaths
            for tile in tileViews {
                tile.setRunning(runningPaths.contains(tile.item.id))
            }
        }

        if iconRevision != renderedIconRevision {
            renderedIconRevision = iconRevision
            for tile in tileViews {
                tile.setIcon(launcher.cachedCGIcon(for: tile.item))
            }
        }

        if dragChanged {
            lastInteractiveOffset = interactiveDragOffset
            renderedPageIndex = currentPage
            layoutStrip(animated: false, interactiveDragOffset: interactiveDragOffset, targetPage: currentPage)
        } else if pageChanged {
            renderedPageIndex = currentPage
            lastInteractiveOffset = 0
            layoutStrip(animated: true, interactiveDragOffset: 0, targetPage: currentPage)
        }
    }

    override func layout() {
        super.layout()
        guard bounds.size != lastBoundsSize else { return }
        lastBoundsSize = bounds.size
        relayoutTiles()
        layoutStrip(animated: false, interactiveDragOffset: lastInteractiveOffset, targetPage: renderedPageIndex)
    }

    private func rebuildTiles(
        pages: [[InstalledAppItem]],
        fullScreen: Bool,
        runningPaths: Set<String>,
        launcher: AppLauncher
    ) {
        for tile in tileViews {
            tile.removeFromSuperview()
        }
        tileViews.removeAll()
        stripLayer.sublayers?.forEach { $0.removeFromSuperlayer() }

        let iconSize: CGFloat = fullScreen ? 68 : 54
        let labelFontSize: CGFloat = fullScreen ? 12.5 : 11.5

        for pageItems in pages {
            for item in pageItems {
                let tile = LaunchpadTileNSView(
                    item: item,
                    icon: launcher.cachedCGIcon(for: item),
                    iconSize: iconSize,
                    labelFontSize: labelFontSize,
                    isRunning: runningPaths.contains(item.id)
                )
                tile.onOpen = { [weak self] target in self?.onOpen?(target) }
                tile.onRevealInFinder = { [weak self] target in self?.onRevealInFinder?(target) }
                tile.onCopyPath = { [weak self] target in self?.onCopyPath?(target) }
                addSubview(tile)
                tileViews.append(tile)
            }
        }

        lastBoundsSize = bounds.size
        relayoutTiles()
    }

    private func relayoutTiles() {
        let pageWidth = bounds.width
        let pageHeight = bounds.height
        guard pageWidth > 0, pageHeight > 0 else { return }

        let fullScreen = renderedFullScreen ?? false
        let cols = 7
        let rows = 5
        let horizontalInset: CGFloat = fullScreen ? 64 : 42
        let maxGridWidth: CGFloat = fullScreen ? 1120 : 940
        let gridWidth = min(max(pageWidth - horizontalInset * 2, 420), maxGridWidth)
        let gridStartX = (pageWidth - gridWidth) / 2
        let colWidth = gridWidth / CGFloat(cols)

        let topPadding: CGFloat = fullScreen ? 16 : 6
        let bottomPadding: CGFloat = fullScreen ? 12 : 4
        let availableHeight = max(pageHeight - topPadding - bottomPadding, 300)
        let rowHeight = floor(availableHeight / CGFloat(rows))

        let totalWidth = pageWidth * CGFloat(max(renderedPages.count, 1))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        stripLayer.frame = CGRect(x: 0, y: 0, width: totalWidth, height: pageHeight)
        CATransaction.commit()

        var flatIndex = 0
        for (pageIndex, pageItems) in renderedPages.enumerated() {
            let pageOriginX = CGFloat(pageIndex) * pageWidth
            for (slot, _) in pageItems.enumerated() {
                guard flatIndex < tileViews.count else { break }
                let row = slot / cols
                let col = slot % cols
                let x = pageOriginX + gridStartX + CGFloat(col) * colWidth
                let y = topPadding + CGFloat(row) * rowHeight
                tileViews[flatIndex].baseFrame = CGRect(x: x, y: y, width: colWidth, height: rowHeight)
                tileViews[flatIndex].updateScreenPosition(stripOffsetX: stripLayer.position.x)
                flatIndex += 1
            }
        }
    }

    private func layoutStrip(animated: Bool, interactiveDragOffset: CGFloat, targetPage: Int) {
        let pageWidth = bounds.width
        guard pageWidth > 0 else { return }
        let clampedPage = min(max(targetPage, 0), max(renderedPages.count - 1, 0))
        let targetX = -CGFloat(clampedPage) * pageWidth + interactiveDragOffset

        // Move tiles using CoreAnimation layer translation for zero AppKit layout passes during scrolling.
        if animated {
            let duration: CFTimeInterval = 0.24
            let timing = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
            let fromX = stripLayer.position.x
            let delta = targetX - fromX

            CATransaction.begin()
            CATransaction.setDisableActions(true)
            stripLayer.position = CGPoint(x: targetX, y: 0)
            for tile in tileViews {
                tile.animateHorizontalShift(by: delta, finalStripOffsetX: targetX, duration: duration, timing: timing)
            }
            CATransaction.commit()
        } else {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            stripLayer.position = CGPoint(x: targetX, y: 0)
            for tile in tileViews {
                tile.layer?.removeAnimation(forKey: "pageSlide")
                tile.updateScreenPosition(stripOffsetX: targetX)
            }
            CATransaction.commit()
        }
    }
}

private final class LaunchpadTileNSView: NSView {
    let item: InstalledAppItem
    var baseFrame: CGRect = .zero
    var onOpen: ((InstalledAppItem) -> Void)?
    var onRevealInFinder: ((InstalledAppItem) -> Void)?
    var onCopyPath: ((InstalledAppItem) -> Void)?

    private let iconLayer = CALayer()
    private let runningDotLayer = CALayer()
    private let titleLabel = NSTextField(wrappingLabelWithString: "")
    private let iconSize: CGFloat
    private let labelFontSize: CGFloat
    private var trackingAreaRef: NSTrackingArea?
    private var isHovered = false
    private var isRunning = false

    override var isFlipped: Bool { true }

    init(item: InstalledAppItem, icon: CGImage?, iconSize: CGFloat, labelFontSize: CGFloat, isRunning: Bool) {
        self.item = item
        self.iconSize = iconSize
        self.labelFontSize = labelFontSize
        self.isRunning = isRunning
        super.init(frame: .zero)

        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.cornerCurve = .continuous
        layer?.backgroundColor = NSColor.clear.cgColor
        layer?.actions = [
            "backgroundColor": NSNull(),
            "transform": NSNull()
        ]

        iconLayer.contentsGravity = .resizeAspect
        iconLayer.contentsScale = NSScreen.main?.backingScaleFactor ?? 2.0
        iconLayer.contents = icon
        iconLayer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        iconLayer.actions = ["transform": NSNull()]
        layer?.addSublayer(iconLayer)

        runningDotLayer.backgroundColor = NSColor.systemGreen.cgColor
        runningDotLayer.cornerRadius = 2.5
        runningDotLayer.isHidden = !isRunning
        runningDotLayer.actions = ["hidden": NSNull()]
        layer?.addSublayer(runningDotLayer)

        titleLabel.stringValue = item.name
        titleLabel.alignment = .center
        titleLabel.font = NSFont.systemFont(ofSize: labelFontSize, weight: .medium)
        titleLabel.textColor = NSColor.white.withAlphaComponent(0.92)
        titleLabel.maximumNumberOfLines = 2
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.cell?.truncatesLastVisibleLine = true
        titleLabel.drawsBackground = false
        titleLabel.isBezeled = false
        titleLabel.isEditable = false
        titleLabel.isSelectable = false
        addSubview(titleLabel)

        toolTip = "\(item.name)（\(item.sourceLabel)）"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setIcon(_ cgImage: CGImage?) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        iconLayer.contents = cgImage
        CATransaction.commit()
    }

    func setRunning(_ running: Bool) {
        guard isRunning != running else { return }
        isRunning = running
        runningDotLayer.isHidden = !running
        needsLayout = true
    }

    func updateScreenPosition(stripOffsetX: CGFloat) {
        frame = CGRect(
            x: round(baseFrame.origin.x + stripOffsetX),
            y: round(baseFrame.origin.y),
            width: round(baseFrame.size.width),
            height: round(baseFrame.size.height)
        )
        // Skip hit-testing work for completely offscreen tiles.
        let parentWidth = superview?.bounds.width ?? 0
        isHidden = parentWidth > 0 && (frame.maxX < -40 || frame.minX > parentWidth + 40)
    }

    func animateHorizontalShift(
        by delta: CGFloat,
        finalStripOffsetX: CGFloat,
        duration: CFTimeInterval,
        timing: CAMediaTimingFunction
    ) {
        let wasVisible = !isHidden
        let targetFrame = CGRect(
            x: round(baseFrame.origin.x + finalStripOffsetX),
            y: round(baseFrame.origin.y),
            width: round(baseFrame.size.width),
            height: round(baseFrame.size.height)
        )
        let parentWidth = superview?.bounds.width ?? 0
        let willBeVisible = parentWidth <= 0 || !(targetFrame.maxX < -40 || targetFrame.minX > parentWidth + 40)

        // Ensure both outgoing and incoming pages stay visible for the duration of the slide.
        frame = targetFrame
        isHidden = !(wasVisible || willBeVisible)

        guard !isHidden, abs(delta) > 0.5, let layer else { return }
        let anim = CABasicAnimation(keyPath: "transform.translation.x")
        anim.fromValue = -delta
        anim.toValue = 0
        anim.duration = duration
        anim.timingFunction = timing
        anim.fillMode = .backwards
        layer.add(anim, forKey: "pageSlide")
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        let h = bounds.height
        let iconTop: CGFloat = max(4, floor((h - iconSize - 32) / 2))

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        iconLayer.bounds = CGRect(x: 0, y: 0, width: iconSize, height: iconSize)
        iconLayer.position = CGPoint(x: floor(w / 2), y: iconTop + iconSize / 2)

        let labelTop = iconTop + iconSize + 5
        let labelWidth = max(w - 10, 40)
        titleLabel.frame = CGRect(x: 5, y: labelTop, width: labelWidth, height: max(min(h - labelTop - 2, 32), 16))

        let dotSize: CGFloat = 5
        runningDotLayer.frame = CGRect(
            x: floor(w / 2) + iconSize / 2 - 4,
            y: iconTop + iconSize - 6,
            width: dotSize,
            height: dotSize
        )
        CATransaction.commit()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef {
            removeTrackingArea(trackingAreaRef)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        applyVisualState(pressed: false)
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        applyVisualState(pressed: false)
    }

    override func mouseDown(with event: NSEvent) {
        applyVisualState(pressed: true)
    }

    override func mouseUp(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        let inside = bounds.contains(local)
        applyVisualState(pressed: false)
        if inside {
            onOpen?(item)
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        let menu = NSMenu()
        let openItem = NSMenuItem(
            title: isRunning ? "切换到 \(item.name)" : "打开 \(item.name)",
            action: #selector(menuOpen),
            keyEquivalent: ""
        )
        openItem.target = self
        menu.addItem(openItem)

        let revealItem = NSMenuItem(
            title: "在 Finder 中显示",
            action: #selector(menuReveal),
            keyEquivalent: ""
        )
        revealItem.target = self
        menu.addItem(revealItem)

        let copyItem = NSMenuItem(
            title: "复制应用路径",
            action: #selector(menuCopyPath),
            keyEquivalent: ""
        )
        copyItem.target = self
        menu.addItem(copyItem)

        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }

    @objc private func menuOpen() { onOpen?(item) }
    @objc private func menuReveal() { onRevealInFinder?(item) }
    @objc private func menuCopyPath() { onCopyPath?(item) }

    private func applyVisualState(pressed: Bool) {
        let targetBg = isHovered ? NSColor.white.withAlphaComponent(pressed ? 0.14 : 0.09).cgColor : NSColor.clear.cgColor
        let scale: CGFloat = pressed ? 0.91 : (isHovered ? 1.06 : 1.0)
        let targetTransform = CATransform3DMakeScale(scale, scale, 1.0)

        CATransaction.begin()
        CATransaction.setAnimationDuration(pressed ? 0.06 : 0.11)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        layer?.backgroundColor = targetBg
        iconLayer.transform = targetTransform
        CATransaction.commit()
    }
}
