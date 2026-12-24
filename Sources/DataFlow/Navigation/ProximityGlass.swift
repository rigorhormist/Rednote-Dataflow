import AppKit
import SwiftUI

@MainActor final class DockLightActivity: ObservableObject {
    @Published private(set) var lit = false
    @Published private(set) var animating = false
    private var near = false
    private var held = false
    private var fadeTask: Task<Void, Never>?

    func proximity(_ inside: Bool) {
        near = inside
        if inside { wake() } else { releaseLater() }
    }
    func dragging(_ value: Bool) {
        held = value
        if value { wake() } else { releaseLater() }
    }
    func pulse() { wake(); releaseLater() }
    private func wake() {
        fadeTask?.cancel(); fadeTask = nil
        animating = true
        withAnimation(.easeInOut(duration: 0.7)) { lit = true }
    }
    private func releaseLater() {
        fadeTask?.cancel()
        guard !near && !held else { return }
        fadeTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(1.8))
                guard let self, !self.near, !self.held else { return }
                withAnimation(.easeInOut(duration: 1.1)) { self.lit = false }
                try await Task.sleep(for: .seconds(1.1))
                guard !self.lit else { return }
                self.animating = false
            } catch { } // A new hover/gesture superseded this fade.
        }
    }
    func stop() {
        fadeTask?.cancel(); fadeTask = nil
        near = false; held = false; lit = false; animating = false
    }
}

/// Low-intensity tint drift is independent of the moving optical lens.
struct DockBacklight: ViewModifier {
    @ObservedObject var activity: DockLightActivity
    var reducedTransparency: Bool
    var reducedMotion: Bool
    var drawsRim = false

    static func tint(_ time: Double, reducedMotion: Bool) -> LinearGradient {
        let drift = reducedMotion ? 0 : sin(time * 0.4) * 0.18
        return LinearGradient(colors: [
            Color(red: 0.20, green: 0.85, blue: 0.94),
            Color(red: 0.30, green: 0.48, blue: 0.98),
            Color(red: 0.64, green: 0.38, blue: 0.94)
        ], startPoint: UnitPoint(x: drift, y: 0.3),
           endPoint: UnitPoint(x: 1 + drift, y: 0.7))
    }
    func body(content: Content) -> some View {
        content
            .background {
                if !reducedTransparency {
                    TimelineView(.animation(minimumInterval: 1.0 / 30,
                        paused: reducedMotion || !activity.animating)) { context in
                        Capsule().stroke(Self.tint(context.date.timeIntervalSinceReferenceDate, reducedMotion: reducedMotion), lineWidth: 5)
                            .blur(radius: 9).opacity(0.32)
                    }
                    .opacity(activity.lit ? 1 : 0)
                    .allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .overlay {
                if drawsRim {
                    TimelineView(.animation(minimumInterval: 1.0 / 30,
                        paused: reducedMotion || !activity.animating)) { context in
                        Capsule().inset(by: 0.75)
                            .stroke(Self.tint(context.date.timeIntervalSinceReferenceDate, reducedMotion: reducedMotion), lineWidth: 0.75)
                            .opacity(reducedTransparency ? 0.32 : 0.23)
                    }
                    .opacity(activity.lit ? 1 : 0)
                    .allowsHitTesting(false).accessibilityHidden(true)
                }
            }
    }
}

/// Arcspot's expanded pointer sensor is independent of the control's activation area.
struct ProximityGlass: ViewModifier {
    var leadingReach: CGFloat = 18
    var trailingReach: CGFloat = 18
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    @Environment(\.accessibilityReduceTransparency) private var reducedTransparency
    @Environment(\.controlActiveState) private var windowState
    @Environment(\.isEnabled) private var enabled
    @StateObject private var activity = DockLightActivity()

    func body(content: Content) -> some View {
        let tracks = enabled && windowState != .inactive
        content
            .modifier(FloatingSurface())
            .modifier(DockBacklight(activity: activity, reducedTransparency: reducedTransparency,
                                    reducedMotion: reducedMotion, drawsRim: true))
            .background {
                if tracks {
                    CapsuleProximitySensor(activity: activity)
                        .padding(EdgeInsets(top: -18, leading: -leadingReach, bottom: -18, trailing: -trailingReach))
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .onChange(of: tracks) { _, active in if !active { activity.stop() } }
            .onDisappear { activity.stop() }
    }
}

private struct CapsuleProximitySensor: NSViewRepresentable {
    let activity: DockLightActivity
    func makeNSView(context: Context) -> CapsuleProximityView { CapsuleProximityView(frame: .zero) }
    func updateNSView(_ view: CapsuleProximityView, context: Context) { view.activity = activity }
}

@MainActor class CapsuleProximityView: NSView {
    weak var activity: DockLightActivity?
    var outerReach: CGFloat { 0 }
    override func isAccessibilityElement() -> Bool { false }
    private var area: NSTrackingArea?
    private weak var host: NSView?
    private var scrollObserver: NSObjectProtocol?
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if let scrollObserver { NotificationCenter.default.removeObserver(scrollObserver); self.scrollObserver = nil }
        detach()
        super.viewWillMove(toWindow: newWindow)
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let clip = enclosingScrollView?.contentView {
            clip.postsBoundsChangedNotifications = true
            scrollObserver = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification,
                object: clip, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.synchronizeArea() } }
        }
        synchronizeArea()
    }
    override func layout() { super.layout(); synchronizeArea() }
    override func updateTrackingAreas() { super.updateTrackingAreas(); synchronizeArea() }

    private func detach() {
        if let area { host?.removeTrackingArea(area) }
        area = nil
        host = nil
    }

    func synchronizeArea() {
        // The hosting view composites native glass above its background.
        // Register on the window frame, just like the navigation dock.
        guard let frame = window?.contentView?.superview, !isHiddenOrHasHiddenAncestor else { detach(); return }
        var rect = convert(bounds.intersection(visibleRect), to: frame)
            .insetBy(dx: -outerReach, dy: -outerReach).intersection(frame.bounds)
        if let clip = enclosingScrollView?.contentView { rect = rect.intersection(clip.convert(clip.bounds, to: frame)) }
        if host === frame, area?.rect == rect { return }
        detach()
        guard !rect.isEmpty else { return }
        let next = NSTrackingArea(rect: rect, options: [.mouseEnteredAndExited, .activeInKeyWindow],
                                  owner: self, userInfo: nil)
        frame.addTrackingArea(next)
        host = frame
        area = next
    }
    override func mouseEntered(with event: NSEvent) { activity?.proximity(true) }
    override func mouseExited(with event: NSEvent) { activity?.proximity(false) }
}
