import AppKit
import SwiftUI
import MetalKit

/// Arcspot's proximity lighting, native two-surface glass and optical lens.
@MainActor
struct WorkspaceNavigation: View {
    var scale: CGFloat = 1
    var showsControls = true
    @EnvironmentObject private var workspace: Workspace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.isEnabled) private var enabled
    @Environment(\.controlActiveState) private var controlActiveState
    @FocusState private var focused: Page?
    @State private var hovered: Page?
    @StateObject private var interaction = DockDragInteraction()
    @StateObject private var backlight = DockLightActivity()
    private let pages = Page.navigationPages
    private var tracksPointer: Bool { showsControls && enabled && controlActiveState != .inactive }
    private var selected: Int? { pages.firstIndex(of: workspace.page.primary) }

    var body: some View {
        dock
            .opacity(showsControls ? 1 : 0)
            .animation(.easeOut(duration: reduceMotion ? 0.12 : 0.20), value: showsControls)
            .allowsHitTesting(showsControls).disabled(!showsControls).accessibilityHidden(!showsControls)
            .onChange(of: showsControls) { _, visible in if !visible { backlight.stop() } }
            .padding(.horizontal, 18)
            .padding(.vertical, 5)
            .fixedSize()
    }

    private var dock: some View {
        ZStack {
            DockGlassSurface(selected: selected, reducedMotion: reduceMotion,
                             reducedTransparency: reduceTransparency, interaction: interaction,
                             activity: tracksPointer ? backlight : nil,
                             lit: tracksPointer && backlight.lit, animating: tracksPointer && backlight.animating,
                             titles: pages.map(\.navigationTitle),
                             highlighted: interaction.dragIndex ?? selected,
                             hovered: hovered.flatMap { pages.firstIndex(of: $0) },
                             focused: focused.flatMap { pages.firstIndex(of: $0) }, enabled: enabled, presented: showsControls)
                .allowsHitTesting(false).accessibilityHidden(true)
            HStack(spacing: 0) {
                ForEach(Array(pages.enumerated()), id: \.element) { index, page in
                    tab(page, index: index)
                }
            }.padding(.horizontal, DockLayout.inset * scale)
        }
        .frame(width: DockLayout.width * scale, height: DockLayout.height * scale)
        .modifier(DockBacklight(activity: backlight, reducedTransparency: reduceTransparency, reducedMotion: reduceMotion))
        .contentShape(Capsule())
        .highPriorityGesture(
            DragGesture(minimumDistance: 4)
                .onChanged { value in
                    guard tracksPointer, selected != nil else { return }
                    interaction.drag(start: dockPoint(value.startLocation), current: dockPoint(value.location))
                }
                .onEnded { _ in
                    if let index = interaction.release() { select(index) }
                }
        )
        .onChange(of: interaction.dragIndex != nil) { _, dragging in backlight.dragging(dragging) }
        .onChange(of: workspace.page.primary) { _, page in
            if focused != nil && focused != page { focused = nil }
            if tracksPointer { backlight.pulse() }
        }
        .onChange(of: enabled) { _, available in if !available { backlight.stop() } }
        .onChange(of: controlActiveState) { _, state in if state == .inactive { backlight.stop() } }
        .onDisappear { backlight.stop() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in backlight.stop() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("工作区")
        .onMoveCommand { direction in
            guard direction == .left || direction == .right else { return }
            let current = focused.flatMap { pages.firstIndex(of: $0) } ?? selected ?? 0
            let next = (current + (direction == .left ? -1 : 1) + pages.count) % pages.count
            focused = pages[next]
            select(next)
        }
    }

    private func dockPoint(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x / scale, y: point.y / scale)
    }

    private func select(_ index: Int) {
        // AppKit can deliver a shortcut or accessibility press while the toolbar
        // still reports .inactive. Only pointer tracking needs that visual state.
        guard showsControls, enabled, workspace.detail == nil,
              interaction.prepareSelection?(index) == true else { return }
        workspace.setPage(pages[index])
    }

    private func tab(_ page: Page, index: Int) -> some View {
        let active = interaction.dragIndex.map { $0 == index } ?? (selected == index)
        return Button {
            guard interaction.allowsClick else { return }
            select(index)
        } label: {
            // The matching visible label lives above AppKit's glass surfaces.
            Color.clear.frame(width: DockLayout.slot * scale, height: DockLayout.lensHeight * scale)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .focusable()
        .focused($focused, equals: page)
        .focusEffectDisabled()
        .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: .command)
        .onHover { hovered = $0 ? page : (hovered == page ? nil : hovered) }
        .accessibilityLabel(page.navigationTitle)
        .accessibilityAddTraits(active ? [.isSelected] : [])
        .accessibilityIdentifier("workspace.navigation.\(page.rawValue)")
    }
}

@MainActor private final class DockProximityHost: CapsuleProximityView {
    override var isFlipped: Bool { true }
    override var outerReach: CGFloat { 18 }
}

@MainActor final class DockDragInteraction: ObservableObject {
    @Published private(set) var dragIndex: Int?
    private(set) var dragPosition: Double?
    var presentationLens = DockLensGeometry()
    var pressedLens: DockLensGeometry?
    var prepareSelection: ((Int) -> Bool)?
    var updateDrag: ((Double) -> Void)?
    private var gesture = DockDragGestureState()
    private var lastRelease = -Double.infinity
    var allowsClick: Bool { dragPosition == nil && CACurrentMediaTime() - lastRelease > 0.15 }
    func drag(start: CGPoint, current: CGPoint) {
        guard let position = gesture.update(start: start, current: current, lens: pressedLens ?? presentationLens) else { return }
        dragPosition = position
        updateDrag?(position)
        let index = DockLayout.nearestIndex(position)
        if dragIndex != index { dragIndex = index }
    }
    func release() -> Int? {
        gesture.reset()
        pressedLens = nil
        lastRelease = CACurrentMediaTime()
        guard let position = dragPosition else { return nil }
        let index = DockLayout.nearestIndex(position)
        dragPosition = nil
        dragIndex = nil
        return index
    }
}

@MainActor func makeDockGlass(radius: CGFloat, selector: Bool) -> NSView {
    let view: NSView
    if #available(macOS 26, *) {
        let glass = NSGlassEffectView()
        glass.style = .clear
        glass.cornerRadius = radius
        view = glass
    } else {
        let glass = NSVisualEffectView()
        glass.material = .hudWindow; glass.blendingMode = .withinWindow; glass.state = .active
        view = glass
    }
    view.wantsLayer = true
    // Geometry belongs to DockGlassHost, not the surrounding SwiftUI layout.
    // Autoresizing constraints propagated each liquid frame into the whole
    // page's hosting view, rerunning chart/card layout during navigation.
    view.translatesAutoresizingMaskIntoConstraints = false
    view.layer?.cornerCurve = .circular
    view.layer?.cornerRadius = radius
    view.layer?.masksToBounds = true
    view.setAccessibilityElement(false)
    setDockGlass(view, opaque: false, selector: selector)
    return view
}

@MainActor private func setDockGlass(_ view: NSView, opaque: Bool, selector: Bool) {
    // The titlebar lens composites over already-lit glass. Keep its live refraction
    // subtle and let Arcspot's optical rim carry the selection.
    if selector { view.alphaValue = opaque ? 1 : 0.18 }
    view.layer?.backgroundColor = opaque
        ? NSColor(white: selector ? 0.25 : 0.10, alpha: 1).cgColor : NSColor.clear.cgColor
    if #available(macOS 26, *), let glass = view as? NSGlassEffectView {
        glass.tintColor = opaque ? NSColor(white: selector ? 0.25 : 0.10, alpha: 1)
            : selector ? NSColor.white.withAlphaComponent(0.13) : NSColor.black.withAlphaComponent(0.22)
    }
}

private struct DockGlassSurface: NSViewRepresentable {
    let selected: Int?
    let reducedMotion: Bool
    let reducedTransparency: Bool
    let interaction: DockDragInteraction
    let activity: DockLightActivity?
    let lit: Bool
    let animating: Bool
    let titles: [String]
    let highlighted: Int?
    let hovered: Int?
    let focused: Int?
    let enabled: Bool
    let presented: Bool
    func makeNSView(context: Context) -> DockGlassHost { DockGlassHost() }
    func updateNSView(_ view: DockGlassHost, context: Context) {
        view.setOverlayVisibility(presented, reduced: reducedMotion)
        view.lensPlane.activity = activity
        view.setLight(lit: lit, animating: animating, reducedMotion: reducedMotion, opaque: reducedTransparency)
        view.setLabels(titles, highlighted: highlighted, hovered: hovered, focused: focused, enabled: enabled)
        view.update(selected: selected, reducedMotion: reducedMotion, opaque: reducedTransparency, interaction: interaction)
    }
    static func dismantleNSView(_ nsView: DockGlassHost, coordinator: ()) { nsView.stop() }
}

/// Native glass owns live backdrop sampling. Our transported optical shader supplies the shaped chrome rim;
/// it never substitutes a screenshot or synthetic background for the page.
private class DockOverlayPlane: NSView {
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func isAccessibilityElement() -> Bool { false }
}

@MainActor private final class DockGlassHost: NSView {
    override var isFlipped: Bool { true }
    private let designBounds = NSRect(x: 0, y: 0, width: DockLayout.width, height: DockLayout.height)
    private let glassEdge = CAShapeLayer()
    private let rimTint = CAGradientLayer()
    private let rimMask = CAShapeLayer()
    private let carrier = makeDockGlass(radius: DockLayout.height / 2, selector: false)
    private let selector = NSView(frame: .zero)
    private let selectorGlass = makeDockGlass(radius: DockLayout.lensRadius, selector: true)
    private let metal = NSView(frame: .zero)
    let lensPlane = DockProximityHost(frame: .zero)
    private let labels = DockOverlayPlane(frame: .zero)
    private var toolbarAncestors: [ObjectIdentifier] = []
    private var geometryObservers: [NSObjectProtocol] = []
    private var overlayUpdatePending = false
    private var dismantled = false
    private var fields: [NSTextField] = []
    private let hoverShape = CAShapeLayer()
    private let focusShape = CAShapeLayer()
    private let opticalLayer = CAMetalLayer()
    private var renderer: DockOpticalRenderer?
    private var motion = DockMotion()
    private var playback: DockMotionPlayback?
    private var playbackStart = CACurrentMediaTime()
    private var selectedIndex = 0
    private var pendingDragPosition: Double?
    private var dragDisplayLink: CADisplayLink?
    private var dragFrameTime = CACurrentMediaTime()
    private var reducedMotion = false
    private var reducesTransparency = false
    private weak var interaction: DockDragInteraction?
    private var pressMonitor: Any?

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: DockLayout.width, height: DockLayout.height))
        wantsLayer = true
        addSubview(carrier)
        NSLayoutConstraint.activate([
            carrier.leadingAnchor.constraint(equalTo: leadingAnchor),
            carrier.trailingAnchor.constraint(equalTo: trailingAnchor),
            carrier.topAnchor.constraint(equalTo: topAnchor),
            carrier.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
        // NSToolbar composites its glass after its ordinary item subviews.
        // Put the moving lens above the titlebar pass, then put the text above the lens.
        lensPlane.wantsLayer = true
        lensPlane.setAccessibilityElement(false)
        lensPlane.addSubview(selector)
        lensPlane.addSubview(metal, positioned: .above, relativeTo: selector)
        // An empty NSGlassEffectView has an intrinsic size of 10×10 in a
        // toolbar. Constrain the glass to a manually positioned lens plane.
        selector.wantsLayer = true
        selector.layer?.cornerCurve = .circular
        selector.layer?.cornerRadius = DockLayout.lensRadius
        selector.layer?.borderColor = NSColor.white.withAlphaComponent(0.16).cgColor
        selector.layer?.borderWidth = 0.6
        selector.setAccessibilityElement(false)
        selector.addSubview(selectorGlass)
        NSLayoutConstraint.activate([
            selectorGlass.leadingAnchor.constraint(equalTo: selector.leadingAnchor),
            selectorGlass.trailingAnchor.constraint(equalTo: selector.trailingAnchor),
            selectorGlass.topAnchor.constraint(equalTo: selector.topAnchor),
            selectorGlass.bottomAnchor.constraint(equalTo: selector.bottomAnchor)
        ])
        // The titlebar composites glass in a separate pass. The native
        // button labels occupy a click-through plane above that titlebar.
        labels.wantsLayer = true
        labels.setAccessibilityElement(false)
        // NSToolbar draws system glass over overlays inside its hosting view.
        // Keep Arcspot's narrow rim in the same foreground plane as the labels.
        let outline = designBounds.insetBy(dx: 0.75, dy: 0.75)
        for edge in [glassEdge, rimMask] {
            edge.frame = designBounds
            edge.path = CGPath(roundedRect: outline, cornerWidth: outline.height / 2,
                               cornerHeight: outline.height / 2, transform: nil)
            edge.fillColor = nil
            edge.lineWidth = 0.75
        }
        glassEdge.strokeColor = NSColor.white.withAlphaComponent(0.21).cgColor
        rimMask.strokeColor = NSColor.white.cgColor
        rimTint.name = "dock.proximity.rim"
        rimTint.frame = designBounds
        rimTint.mask = rimMask
        rimTint.colors = [NSColor(srgbRed: 0.20, green: 0.85, blue: 0.94, alpha: 1).cgColor,
                          NSColor(srgbRed: 0.30, green: 0.48, blue: 0.98, alpha: 1).cgColor,
                          NSColor(srgbRed: 0.64, green: 0.38, blue: 0.94, alpha: 1).cgColor]
        rimTint.startPoint = CGPoint(x: 0, y: 0.3)
        rimTint.endPoint = CGPoint(x: 1, y: 0.7)
        rimTint.opacity = 0
        labels.layer?.addSublayer(glassEdge)
        labels.layer?.addSublayer(rimTint)
        for shape in [hoverShape, focusShape] {
            labels.layer?.addSublayer(shape)
            shape.actions = ["path": NSNull(), "hidden": NSNull()]
        }
        hoverShape.fillColor = NSColor.white.withAlphaComponent(0.07).cgColor
        focusShape.fillColor = nil
        focusShape.lineWidth = 1.5
        focusShape.strokeColor = NSColor.white.withAlphaComponent(0.85).cgColor
        for index in 0..<DockLayout.count {
            let field = NSTextField(labelWithString: "")
            field.alignment = .center
            field.lineBreakMode = .byClipping
            field.maximumNumberOfLines = 1
            field.setAccessibilityElement(false)
            field.tag = index
            labels.addSubview(field)
            fields.append(field)
        }
        metal.wantsLayer = true
        metal.translatesAutoresizingMaskIntoConstraints = false
        // This view's layout never follows the animated layer. The compositor
        // moves/deforms native glass without resizing the surrounding page.
        selector.frame = CGRect(x: DockLayout.center(0) - DockLayout.lensWidth / 2,
            y: (DockLayout.height - DockLayout.lensHeight) / 2,
            width: DockLayout.lensWidth, height: DockLayout.lensHeight)
        metal.layer = opticalLayer
        opticalLayer.isOpaque = false
        opticalLayer.pixelFormat = .bgra8Unorm
        opticalLayer.framebufferOnly = true
        opticalLayer.allowsNextDrawableTimeout = true
        opticalLayer.maximumDrawableCount = 3
        metal.setAccessibilityElement(false)
        if let device = MTLCreateSystemDefaultDevice(),
           let url = Bundle.main.url(forResource:"DockOptics.metal", withExtension:"txt") {
            opticalLayer.device = device
            renderer = DockOpticalRenderer(layer: opticalLayer, device: device, sourceURL: url)
        }
        // Remember the visible shape at mouse-down, before SwiftUI's 4 pt
        // drag threshold. A lens animating under an outside press must not
        // turn that press into an eligible drag later.
        pressMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            guard let self, event.window === self.window else { return event }
            self.updatePresentationLens(self.currentMotion())
            self.interaction?.pressedLens = self.interaction?.presentationLens
            return event
        }
        for name in [NSWindow.didUpdateNotification, NSWindow.didMoveNotification, NSWindow.didResizeNotification,
                     NSWindow.didChangeScreenNotification, NSWindow.didChangeBackingPropertiesNotification,
                     NSWindow.didEndLiveResizeNotification, NSWindow.didEnterFullScreenNotification,
                     NSWindow.didExitFullScreenNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(windowGeometryChanged(_:)), name: name, object: nil)
        }
        for name in [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification,
                     NSWindow.didChangeOcclusionStateNotification, NSWindow.didBecomeKeyNotification,
                     NSWindow.didResignKeyNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(windowActivityChanged(_:)), name: name, object: nil)
        }
    }
    @objc private func windowGeometryChanged(_ note: Notification) {
        guard let changed = note.object as? NSWindow, changed === window else { return }
        if note.name == NSWindow.didUpdateNotification, let host = labels.superview,
           convert(bounds, to: host) == labels.frame, lensPlane.frame == labels.frame,
           labels.isHidden == shouldHideOverlays, lensPlane.isHidden == labels.isHidden { return }
        scheduleOverlayUpdate()
    }
    @objc private func windowActivityChanged(_ note: Notification) {
        if let changed = note.object as? NSWindow, changed !== window { return }
        visibilityChanged()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        synchronizeOverlays()
        scheduleOverlayUpdate()
        visibilityChanged()
    }
    override func viewDidHide() { super.viewDidHide(); synchronizeOverlays() }
    override func viewDidUnhide() { super.viewDidUnhide(); synchronizeOverlays() }
    override func updateTrackingAreas() { super.updateTrackingAreas(); synchronizeOverlays() }
    private func scheduleOverlayUpdate() {
        guard !overlayUpdatePending else { return }
        overlayUpdatePending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.overlayUpdatePending = false
            self.synchronizeOverlays()
        }
    }
    private func detachOverlays() {
        for token in geometryObservers { NotificationCenter.default.removeObserver(token) }
        geometryObservers.removeAll()
        toolbarAncestors.removeAll()
        labels.removeFromSuperview()
        lensPlane.removeFromSuperview()
    }
    private func trackToolbarAncestors(to frameView: NSView) {
        var views: [NSView] = []
        var node: NSView? = self
        while let view = node {
            views.append(view)
            if view === frameView { break }
            node = view.superview
        }
        let identifiers = views.map(ObjectIdentifier.init)
        guard identifiers != toolbarAncestors else { return }
        for token in geometryObservers { NotificationCenter.default.removeObserver(token) }
        geometryObservers.removeAll()
        toolbarAncestors = identifiers
        for view in views {
            view.postsFrameChangedNotifications = true
            view.postsBoundsChangedNotifications = true
            for name in [NSView.frameDidChangeNotification, NSView.boundsDidChangeNotification] {
                geometryObservers.append(NotificationCenter.default.addObserver(forName: name, object: view, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.scheduleOverlayUpdate() }
                })
            }
        }
    }
    private var overlaysPresented = true
    func setOverlayVisibility(_ visible: Bool, reduced: Bool) {
        guard overlaysPresented != visible else { return }
        overlaysPresented = visible
        if visible { carrier.isHidden = false }
        // Both of these planes are siblings of the title-bar host. SwiftUI's
        // opacity on the toolbar item alone cannot fade them.
        NSAnimationContext.runAnimationGroup { context in
            context.duration = window == nil ? 0 : (reduced ? 0.12 : 0.20)
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            carrier.animator().alphaValue = visible ? 1 : 0
            labels.animator().alphaValue = visible ? 1 : 0
            lensPlane.animator().alphaValue = visible ? 1 : 0
        } completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, !self.overlaysPresented else { return }
                self.carrier.isHidden = true
            }
        }
    }
    private var shouldHideOverlays: Bool {
        isHiddenOrHasHiddenAncestor || visibleRect.isEmpty || window?.toolbar?.isVisible == false
    }
    private func synchronizeOverlays() {
        guard !dismantled, let frameView = window?.contentView?.superview, isDescendant(of: frameView) else {
            detachOverlays()
            return
        }
        if lensPlane.superview !== frameView || labels.superview !== frameView {
            detachOverlays()
            frameView.addSubview(lensPlane, positioned: .above, relativeTo: nil)
            frameView.addSubview(labels, positioned: .above, relativeTo: lensPlane)
            let mask: NSView.AutoresizingMask = [.minXMargin, .maxXMargin, frameView.isFlipped ? .maxYMargin : .minYMargin]
            lensPlane.autoresizingMask = mask
            labels.autoresizingMask = mask
        }
        // Toolbar items run a separate layout engine from the theme frame.
        // Track real geometry changes without constraints across those engines.
        trackToolbarAncestors(to: frameView)
        let target = convert(bounds, to: frameView)
        let hidden = shouldHideOverlays
        for plane in [lensPlane, labels] {
            if plane.frame != target { plane.frame = target }
            if plane.bounds != designBounds { plane.bounds = designBounds }
            if plane.isHidden != hidden { plane.isHidden = hidden }
        }
        lensPlane.synchronizeArea()
    }
    override func layout() {
        super.layout()
        let radius = bounds.height / 2
        carrier.layer?.cornerRadius = radius
        if #available(macOS 26, *), let glass = carrier as? NSGlassEffectView, glass.cornerRadius != radius {
            glass.cornerRadius = radius
        }
        metal.frame = designBounds
        synchronizeOverlays()
        for (index, field) in fields.enumerated() {
            let height = ceil(field.intrinsicContentSize.height)
            field.frame = CGRect(x: DockLayout.center(index) - DockLayout.slot / 2, y: (designBounds.height - height) / 2,
                                 width: DockLayout.slot, height: height)
        }
        let scale = window?.backingScaleFactor ?? 2
        if opticalLayer.contentsScale != scale { opticalLayer.contentsScale = scale }
        let drawableSize = CGSize(width: bounds.width * scale, height: bounds.height * scale)
        if opticalLayer.drawableSize != drawableSize { opticalLayer.drawableSize = drawableSize }
        if motion.isDragging { setModelGeometry(currentMotion(), synchronizeView: false) }
        renderer?.redraw()
    }
    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        needsLayout = true
    }
    func setLight(lit: Bool, animating: Bool, reducedMotion: Bool, opaque: Bool) {
        let nextOpacity: Float = lit ? (opaque ? 0.32 : 0.23) : 0
        if rimTint.opacity != nextOpacity {
            let previous = rimTint.presentation()?.opacity ?? rimTint.opacity
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            rimTint.opacity = nextOpacity
            CATransaction.commit()
            if animating {
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = previous
                fade.toValue = nextOpacity
                fade.duration = lit ? 0.7 : 1.1
                fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                rimTint.add(fade, forKey: "light")
            } else {
                rimTint.removeAnimation(forKey: "light")
            }
        }
        if !reducedMotion && animating {
            if rimTint.animation(forKey: "drift") == nil {
                let drift = CAAnimationGroup()
                drift.animations = ["startPoint", "endPoint"].map { key in
                    let animation = CABasicAnimation(keyPath: key)
                    let point = key == "startPoint" ? rimTint.startPoint : rimTint.endPoint
                    animation.fromValue = CGPoint(x: point.x - 0.18, y: point.y)
                    animation.toValue = CGPoint(x: point.x + 0.18, y: point.y)
                    animation.duration = .pi / 0.4
                    return animation
                }
                drift.duration = .pi / 0.4
                drift.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                drift.autoreverses = true
                drift.repeatCount = .infinity
                rimTint.add(drift, forKey: "drift")
            }
        } else {
            rimTint.removeAnimation(forKey: "drift")
        }
    }
    func setLabels(_ titles: [String], highlighted: Int?, hovered: Int?, focused: Int?, enabled: Bool) {
        for (index, field) in fields.enumerated() where index < titles.count {
            if field.stringValue != titles[index] { field.stringValue = titles[index] }
            field.font = .systemFont(ofSize: 16, weight: highlighted == index ? .semibold : .medium)
            let opacity: CGFloat = enabled ? (highlighted == index || hovered == index ? 1 : 0.78) : 0.5
            field.textColor = .white.withAlphaComponent(opacity)
        }
        func ring(_ shape: CAShapeLayer, at index: Int?) {
            guard let index else { shape.isHidden = true; return }
            let height = DockLayout.lensHeight - 6
            let box = CGRect(x: DockLayout.center(index) - DockLayout.slot / 2 + 3,
                             y: (DockLayout.height - height) / 2, width: DockLayout.slot - 6, height: height)
            shape.path = CGPath(roundedRect: box, cornerWidth: height / 2, cornerHeight: height / 2, transform: nil)
            shape.isHidden = false
        }
        ring(hoverShape, at: hovered == highlighted ? nil : hovered)
        ring(focusShape, at: focused)
        needsLayout = true
    }
    func stop() {
        dismantled = true
        detachOverlays()
        stopDragFrames()
        if let pressMonitor { NSEvent.removeMonitor(pressMonitor) }
        pressMonitor = nil
        selector.layer?.removeAnimation(forKey: "dock.motion")
        interaction?.prepareSelection = nil
        interaction?.updateDrag = nil
        renderer?.stop(); renderer = nil
        NotificationCenter.default.removeObserver(self)
    }
    func update(selected: Int?, reducedMotion: Bool, opaque: Bool, interaction: DockDragInteraction) {
        self.interaction = interaction
        interaction.prepareSelection = { [weak self] index in
            guard let self, let window, window.attachedSheet == nil else { return false }
            selectImmediately(index)
            return true
        }
        interaction.updateDrag = { [weak self] position in self?.dragImmediately(to: position) }
        let selectionVisibilityChanged = selector.isHidden != (selected == nil)
        selector.isHidden = selected == nil
        metal.isHidden = opaque || selected == nil || !visible
        let selected = selected ?? selectedIndex
        let policyChanged = selectionVisibilityChanged || self.reducedMotion != reducedMotion || reducesTransparency != opaque
        self.reducedMotion = reducedMotion; self.reducesTransparency = opaque
        guard policyChanged || selectedIndex != selected || (playback == nil && !motion.isDragging) else { return }
        motion = currentMotion()
        selectedIndex = selected
        if let position = interaction.dragPosition {
            motion.drag(to: position, reducedMotion: reducedMotion)
        } else {
            motion.select(selected, reducedMotion: reducedMotion)
            if reducedMotion { motion.finish() }
        }
        setDockGlass(carrier, opaque: opaque, selector: false)
        setDockGlass(selectorGlass, opaque: opaque, selector: true)
        if motion.isDragging { startDragFrames(); drawDragFrame() }
        else { playMotion() }
    }
    private var visible: Bool {
        overlaysPresented && NSApp.isActive && window?.isKeyWindow == true && window?.occlusionState.contains(.visible) == true
    }
    private func currentMotion() -> DockMotion {
        if motion.isDragging {
            var value = DockHeldFrame(motion).value(at: CACurrentMediaTime() - dragFrameTime)
            if let pendingDragPosition { value.drag(to: pendingDragPosition, reducedMotion: reducedMotion) }
            return value
        }
        return playback?.value(at: CACurrentMediaTime() - playbackStart) ?? motion
    }
    private func visibilityChanged() {
        motion = currentMotion()
        playback = nil
        stopDragFrames()
        metal.isHidden = !visible || reducesTransparency || selector.isHidden
        if !visible { settleWhileInactive(); return }
        if motion.isDragging { startDragFrames(); drawDragFrame() }
        else { playMotion() }
    }
    private func settleWhileInactive() {
        // A paused drawable or an unfinished spring can point to the previous
        // page indefinitely while the window is in the background.
        motion.select(selectedIndex, reducedMotion: true)
        motion.finish()
        playback = nil
        stopDragFrames()
        selector.layer?.removeAnimation(forKey: "dock.motion")
        setModelGeometry(motion)
        updatePresentationLens(motion)
        metal.isHidden = true
        renderer?.pause()
    }
    private func selectImmediately(_ index: Int) {
        motion = currentMotion()
        stopDragFrames()
        selectedIndex = index
        motion.select(index, reducedMotion: reducedMotion)
        playMotion()
        // The route has not changed yet. Commit this small animation before
        // SwiftUI starts layout/rasterization of the requested page.
        CATransaction.flush()
    }
    private func dragImmediately(to position: Double) {
        pendingDragPosition = position
        guard !motion.isDragging else { return }
        motion = currentMotion()
        playback = nil
        motion.drag(to: position, reducedMotion: reducedMotion)
        selector.layer?.removeAnimation(forKey: "dock.motion")
        dragFrameTime = CACurrentMediaTime()
        startDragFrames()
        drawDragFrame()
    }
    private func startDragFrames() {
        guard visible, dragDisplayLink == nil else { return }
        dragFrameTime = CACurrentMediaTime()
        let link = displayLink(target: self, selector: #selector(drawDragFrame))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: Float(opticalFPS))
        // Mouse tracking uses a different run-loop mode from ordinary clicks.
        link.add(to: .main, forMode: .common)
        dragDisplayLink = link
    }
    private func stopDragFrames() {
        dragDisplayLink?.invalidate(); dragDisplayLink = nil
        pendingDragPosition = nil
    }
    @objc private func drawDragFrame() {
        let now = CACurrentMediaTime()
        motion = DockHeldFrame(motion).value(at: now - dragFrameTime)
        if let pendingDragPosition { motion.drag(to: pendingDragPosition, reducedMotion: reducedMotion) }
        pendingDragPosition = nil
        dragFrameTime = now
        // Move only the composited layer; no NSView frame/layout or SwiftUI
        // publication for pointer coordinates, and no replacement trajectory.
        setModelGeometry(motion, synchronizeView: false)
        updatePresentationLens(motion)
        if visible && !reducesTransparency && !selector.isHidden {
            renderer?.hold(DockHeldFrame(motion), start: now, fps: opticalFPS)
        } else { renderer?.pause() }
    }
    private var opticalFPS: Int {
        let thermal = ProcessInfo.processInfo.thermalState
        return ProcessInfo.processInfo.isLowPowerModeEnabled || thermal == .serious || thermal == .critical ? 30 : 60
    }
    private func transform(_ value: DockMotion) -> CATransform3D {
        let rotated = CATransform3DMakeRotation(value.tilt, 0, 0, 1)
        return CATransform3DScale(rotated, 1 + value.stretch, 1 / (1 + value.stretch), 1)
    }
    private func setModelGeometry(_ value: DockMotion, synchronizeView: Bool = true) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let origin = CGPoint(x: value.visiblePosition - DockLayout.lensWidth / 2,
                             y: (DockLayout.height - DockLayout.lensHeight) / 2)
        let frame = CGRect(origin: origin, size: CGSize(width: DockLayout.lensWidth, height: DockLayout.lensHeight))
        if synchronizeView && selector.frame != frame { selector.frame = frame }
        selector.layer?.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        selector.layer?.position = CGPoint(x: value.visiblePosition, y: DockLayout.height / 2)
        selector.layer?.transform = transform(value)
        selector.layer?.opacity = reducesTransparency ? 1 : Float(0.88 + value.energy * 0.08)
        CATransaction.commit()
    }
    private func updatePresentationLens(_ value: DockMotion) {
        interaction?.presentationLens = DockLensGeometry(
            center: CGPoint(x: value.visiblePosition, y: DockLayout.height / 2),
            width: DockLayout.lensWidth * (1 + value.stretch),
            height: DockLayout.lensHeight / (1 + value.stretch), angle: value.tilt)
    }
    private func playMotion() {
        guard visible else { settleWhileInactive(); return }
        metal.isHidden = reducesTransparency || selector.isHidden
        let track = DockMotionPlayback(motion)
        playback = track
        playbackStart = CACurrentMediaTime()
        updatePresentationLens(motion)
        setModelGeometry(track.frames.last ?? motion)
        selector.layer?.removeAnimation(forKey: "dock.motion")
        if visible, !reducedMotion, track.frames.count > 1 {
            let position = CAKeyframeAnimation(keyPath: "position")
            position.values = track.frames.map { NSValue(point: CGPoint(x: $0.visiblePosition, y: DockLayout.height / 2)) }
            let shape = CAKeyframeAnimation(keyPath: "transform")
            shape.values = track.frames.map { NSValue(caTransform3D: transform($0)) }
            let opacity = CAKeyframeAnimation(keyPath: "opacity")
            opacity.values = track.frames.map { reducesTransparency ? 1 : 0.88 + $0.energy * 0.08 }
            let group = CAAnimationGroup()
            for animation in [position, shape, opacity] {
                animation.duration = track.duration
                animation.calculationMode = .linear
            }
            group.animations = [position, shape, opacity]
            group.duration = track.duration
            group.beginTime = selector.layer?.convertTime(playbackStart, from: nil) ?? playbackStart
            selector.layer?.add(group, forKey: "dock.motion")
        }
        if visible && !reducesTransparency && !selector.isHidden {
            renderer?.play(track, start: playbackStart, fps: opticalFPS)
        } else { renderer?.pause() }
    }
}

/// Only this serial lane acquires drawables or compiles/encodes Metal work.
/// No AppKit view or mutable motion state crosses the thread boundary.
private final class DockOpticalRenderer: @unchecked Sendable {
    private let lane = DispatchQueue(label: "studio.dataflow.navigation.optics", qos: .userInteractive)
    private let updates = DockFrameMailbox<PlaybackRequest>()
    private let redraws = DockFrameMailbox<Bool>()
    private struct PlaybackRequest: Sendable {
        var track: DockMotionPlayback? = nil
        var held: DockHeldFrame? = nil
        var start: Double = 0
        var fps: Int = 60
    }
    private var timer: DispatchSourceTimer?
    private var active: PlaybackRequest?
    private let layer: CAMetalLayer
    private let device: MTLDevice
    private let sourceURL: URL
    private var pipeline: MTLRenderPipelineState?
    private var commands: MTLCommandQueue?
    private var attemptedSetup = false

    init(layer: CAMetalLayer, device: MTLDevice, sourceURL: URL) {
        self.layer = layer; self.device = device; self.sourceURL = sourceURL
    }
    func play(_ track: DockMotionPlayback, start: Double, fps: Int) {
        submit(PlaybackRequest(track: track, start: start, fps: fps))
    }
    func hold(_ frame: DockHeldFrame, start: Double, fps: Int) {
        submit(PlaybackRequest(held: frame, start: start, fps: fps))
    }
    func pause() { submit(PlaybackRequest()) }
    func redraw() {
        guard redraws.submit(true) else { return }
        lane.async { [self] in
            while redraws.take() != nil { renderCurrentFrame() }
        }
    }
    private func submit(_ request: PlaybackRequest) {
        guard updates.submit(request) else { return }
        lane.async { [self] in
            while let request = updates.take() {
                let fpsChanged = active?.fps != request.fps
                active = request
                guard request.track != nil || request.held != nil else {
                    timer?.cancel(); timer = nil
                    continue
                }
                if fpsChanged { timer?.cancel(); timer = nil }
                guard timer == nil else { continue }
                let source = DispatchSource.makeTimerSource(queue: lane)
                source.schedule(deadline: .now(), repeating: .nanoseconds(1_000_000_000 / request.fps), leeway: .milliseconds(1))
                source.setEventHandler { [weak self] in
                    autoreleasepool { self?.renderCurrentFrame() }
                }
                timer = source
                source.resume()
            }
        }
    }
    func stop() {
        updates.stop()
        redraws.stop()
        lane.async { [self] in timer?.cancel(); timer = nil; active = nil }
    }

    private func renderCurrentFrame() {
        guard let active else { return }
        let elapsed = CACurrentMediaTime() - active.start
        guard let value = active.held?.value(at: elapsed) ?? active.track?.value(at: elapsed) else { return }
        draw(DockUniforms(motion: value))
        if value.settled { timer?.cancel(); timer = nil }
    }

    private func draw(_ frame: DockUniforms) {
        dispatchPrecondition(condition: .notOnQueue(.main))
        if !attemptedSetup {
            attemptedSetup = true
            do {
                let library = try device.makeLibrary(source: String(contentsOf: sourceURL, encoding: .utf8), options: nil)
                let descriptor = MTLRenderPipelineDescriptor()
                descriptor.vertexFunction = library.makeFunction(name: "dockVertex")
                descriptor.fragmentFunction = library.makeFunction(name: "dockOptics")
                descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
                pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
                commands = device.makeCommandQueue()
            } catch { NSLog("Dock optical overlay unavailable; using native glass: %@", String(describing: error)) }
        }
        guard let pipeline, let commands, let drawable = layer.nextDrawable(),
              let command = commands.makeCommandBuffer() else { return }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)
        guard let encoder = command.makeRenderCommandEncoder(descriptor: pass) else { return }
        var uniforms = frame
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<DockUniforms>.stride, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        command.present(drawable); command.commit()
    }
}

private struct DockUniforms: Sendable {
    var geometry: SIMD4<Float>
    var movement: SIMD4<Float>
    var outer: SIMD4<Float>
    var inner: SIMD4<Float>
    var surface: SIMD4<Float>
    var chrome: SIMD4<Float>
    var lens: SIMD4<Float>
    init(motion: DockMotion) {
        geometry = .init(Float(DockLayout.width), Float(DockLayout.height), Float(motion.visiblePosition), Float(motion.energy))
        movement = .init(Float(motion.stretch), Float(motion.tilt), Float(motion.elapsed), 0.65)
        let a = DockOptics.carrier, b = DockOptics.selector
        outer = .init(a.light, a.refraction, a.depth, a.dispersion)
        inner = .init(b.light, b.refraction, b.depth, b.dispersion)
        surface = .init(a.spread, b.spread, a.frost, b.frost)
        chrome = .init(0.14, 2.54, 1.35, 1.6)
        lens = .init(Float(DockLayout.lensWidth), Float(DockLayout.lensHeight), 0, 0)
    }
}

