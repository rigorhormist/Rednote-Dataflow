import AppKit
import SwiftUI

/// Stillroom's window-level attachment keeps the same glass in the title bar
/// and content area. NSToolbar itself clips its items to the row during resize.
struct ToolAnchor:NSViewRepresentable {
    @ObservedObject var ws:Workspace
    let metrics:ToolMetrics
    let reduced:Bool
    let visible:Bool

    func makeNSView(context:Context)->ToolAnchorView { ToolAnchorView() }
    func updateNSView(_ view:ToolAnchorView,context:Context) {
        view.update(WorkspaceTools(ws:ws,metrics:metrics,reduced:reduced,visible:visible))
    }
    static func dismantleNSView(_ view:ToolAnchorView,coordinator:()) { view.detach() }
}

@MainActor final class ToolAnchorView:NSView {
    private var host:ToolHost?
    private var monitor:Any?
    override var isFlipped:Bool { true }
    override func hitTest(_ point:NSPoint)->NSView? { nil }
    override func isAccessibilityElement()->Bool { false }

    func update(_ menu:WorkspaceTools) {
        if let host {
            let old=host.rootView
            // Replacing the host on each search update resets text editing,
            // focus and the glass identity halfway through an expansion.
            if old.ws !== menu.ws || old.metrics != menu.metrics ||
               old.reduced != menu.reduced || old.visible != menu.visible {
                host.rootView=menu
            }
        } else {
            let view=ToolHost(rootView:menu)
            view.safeAreaRegions=[]
            view.sizingOptions=[]
            view.wantsLayer=true
            view.layer?.backgroundColor=NSColor.clear.cgColor
            host=view
        }
        synchronize()
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self)
        if let window {
            for name in [NSWindow.didUpdateNotification,NSWindow.didResizeNotification,
                         NSWindow.didChangeScreenNotification,NSWindow.didEndLiveResizeNotification] {
                NotificationCenter.default.addObserver(self,selector:#selector(synchronize),name:name,object:window)
            }
        }
        synchronize()
    }
    override func layout() { super.layout(); synchronize() }
    override func viewDidHide() { super.viewDidHide(); synchronize() }
    override func viewDidUnhide() { super.viewDidUnhide(); synchronize() }

    @objc private func synchronize() {
        guard let host,let frame=window?.contentView?.superview,isDescendant(of:frame) else {
            host?.removeFromSuperview()
            stopMonitoring()
            return
        }
        if host.superview !== frame { frame.addSubview(host,positioned:.above,relativeTo:nil) }
        let hidden=isHiddenOrHasHiddenAncestor || window?.toolbar?.isVisible==false || visibleRect.isEmpty
        if host.isHidden != hidden { host.isHidden=hidden }
        let anchor=convert(bounds,to:frame)
        let size=host.rootView.metrics.canvas
        let pad=ToolMetrics.bleed
        let y=frame.isFlipped ? anchor.minY-pad : anchor.maxY-size.height+pad
        let target=CGRect(x:anchor.maxX+pad-size.width,y:y,width:size.width,height:size.height)
        if host.frame != target { host.frame=target }
        if !hidden && host.rootView.visible && host.rootView.ws.tool != nil { startMonitoring() }
        else { stopMonitoring() }
    }

    private func startMonitoring() {
        guard monitor==nil else { return }
        monitor=NSEvent.addLocalMonitorForEvents(matching:[.leftMouseDown,.rightMouseDown,.otherMouseDown,.keyDown,.scrollWheel]) { [weak self] event in
            guard let self,let host=self.host,host.rootView.ws.tool != nil else { return event }
            let ws=host.rootView.ws
            if event.type == .keyDown {
                guard event.window === self.window || (event.window==nil && self.window?.isKeyWindow==true),
                      event.modifierFlags.intersection([.command,.option,.control]).isEmpty,
                      (self.window?.firstResponder as? NSTextView)?.hasMarkedText() != true else { return event }
                if event.keyCode==53 { ws.tool=nil; return nil }
                return event
            }
            guard event.window === self.window else { return event }
            if !host.accepts(host.convert(event.locationInWindow,from:nil)) {
                ws.tool=nil
                // Don't accidentally open a note under the pointer on dismissal.
                if event.type == .leftMouseDown,let content=self.window?.contentView,
                   content.visibleRect.contains(content.convert(event.locationInWindow,from:nil)),
                   event.locationInWindow.y < (self.window?.contentLayoutRect.maxY ?? 0) { return nil }
            }
            return event
        }
    }
    private func stopMonitoring() {
        if let monitor { NSEvent.removeMonitor(monitor); self.monitor=nil }
    }
    #if DEBUG
    /// Verify the window titlebar actually routes each click to the hosting
    /// view. This catches visually correct tools left behind an NSToolbar.
    static func check(in window:NSWindow,tool:WorkspaceTool?) throws {
        guard let frame=window.contentView?.superview,
              let host=frame.subviews.compactMap({ $0 as? ToolHost }).first(where:{ !$0.isHidden }) else {
            throw FlowError("工具区未挂载。")
        }
        let metrics=host.rootView.metrics
        let chrome=metrics.chrome
        let pad=ToolMetrics.bleed
        func receives(_ dx:CGFloat,_ dy:CGFloat)->Bool {
            let point=CGPoint(x:host.bounds.maxX-pad-dx,
                              y:host.isFlipped ? pad+dy : host.bounds.maxY-pad-dy)
            guard let hit=frame.hitTest(host.convert(point,to:frame.superview)) else { return false }
            return hit === host || hit.isDescendant(of:host)
        }
        for i in 0..<4 {
            let x=chrome.groupPadding+CGFloat(i)*(chrome.toolButtonWidth+chrome.buttonSpacing)
            guard receives(x+chrome.toolButtonWidth/2,chrome.controlHeight/2) else {
                throw FlowError("工具区第 \(i+1) 个控件无法接收点击。")
            }
        }
        guard receives(79,metrics.top+35)==(tool != nil),
              !receives(metrics.strip.width+35,metrics.strip.height/2) else {
            throw FlowError("工具区的点击范围与外形不一致。")
        }
    }
    #endif
    func detach() {
        stopMonitoring()
        NotificationCenter.default.removeObserver(self)
        host?.removeFromSuperview()
        host=nil
    }
}

@MainActor private final class ToolHost:NSHostingView<WorkspaceTools> {
    func accepts(_ point:NSPoint)->Bool {
        guard rootView.visible else { return false }
        let metrics=rootView.metrics
        let size=metrics.size(rootView.ws.tool)
        let x=point.x-(bounds.maxX-ToolMetrics.bleed-size.width)
        let y=(isFlipped ? point.y-bounds.minY : bounds.maxY-point.y)-ToolMetrics.bleed
        let rect=CGRect(origin:.zero,size:size)
        guard rect.contains(CGPoint(x:x,y:y)) else { return false }
        return ToolOutline(strip:metrics.strip).path(in:rect).contains(CGPoint(x:x,y:y))
    }
    override func hitTest(_ point:NSPoint)->NSView? {
        guard !isHidden,accepts(convert(point,from:superview)) else { return nil }
        return super.hitTest(point)
    }
}
