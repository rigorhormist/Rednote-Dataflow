import CoreGraphics

struct WindowChromeMetrics: Equatable {
    let scale: CGFloat
    let sideInset: CGFloat

    init(width: CGFloat, displayScale: CGFloat = 2) {
        let compactProgress = min(1, max(0, (width - 820) / (1170 - 820)))
        let wideProgress = min(1, max(0, (width - 1170) / (1560 - 1170)))
        let targetHeight = 40 + 2 * compactProgress + 4 * wideProgress
        let pixelScale = max(1, displayScale)
        scale = (targetHeight * pixelScale).rounded() / (pixelScale * DockLayout.height)
        sideInset = 20 + 12 * compactProgress + 16 * wideProgress
    }

    // NSToolbar keeps the item's initial fitting width during live resize.
    // A fixed allocation lets the glass move and resize inside it.
    private static let widest = WindowChromeMetrics(width: 1560)
    static let itemHeight = widest.controlHeight
    static let leadingItemWidth = widest.sideInset + widest.controlHeight
    static let trailingItemWidth = widest.sideInset + widest.toolsWidth

    var symbolPointSize: CGFloat { 19 * scale }
    var controlHeight: CGFloat { DockLayout.height * scale }
    var toolButtonWidth: CGFloat { max(36, 43 * scale) }
    var toolsWidth: CGFloat { 4 * toolButtonWidth + 2 * groupPadding + 3 * buttonSpacing }
    var groupPadding: CGFloat { 3 * scale }
    var buttonSpacing: CGFloat { 2 * scale }
}
