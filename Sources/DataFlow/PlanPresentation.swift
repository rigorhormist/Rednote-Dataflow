import AppKit
import SwiftUI

/// All of the station lists open and close as a unit.
struct PlanPresentation:Equatable {
    var vertical=false
    var showingStops=true
    var showingCalendar=false
    mutating func orient(_ showMap:Bool) {
        showingCalendar=false
        vertical=showMap
        showingStops = !showMap
    }
}

struct PlanScrollGesture {
    var distance:CGFloat=0
    var previous:TimeInterval = -.infinity
    var changed:TimeInterval = -.infinity
    var draining=false
    enum Action { case pass, absorb, showMap, showTimeline }

    /// Never re-trigger on the momentum of the gesture that opened the map.
    mutating func handle(y:CGFloat,x:CGFloat,time:TimeInterval,precise:Bool,
                         began:Bool,inertia:Bool,vertical:Bool,atTop:Bool)->Action {
        let pause=time-previous>0.23
        previous=time
        if began || (pause && !inertia) { distance=0;draining=false }
        if draining || time-changed<0.44 { return .absorb }
        guard !inertia,abs(y)>abs(x)*1.3,vertical ? atTop && y>0 : y<0 else {
            distance=0
            return .pass
        }
        distance+=abs(y)
        if precise && distance<28 { return vertical ? .pass : .absorb }
        changed=time
        draining=true
        distance=0
        return vertical ? .showTimeline : .showMap
    }
}

/// Restrict wheel observation to the lower timeline canvas of the current
/// window. AppKit keeps native scrolling inside the map, menu and stop list.
struct PlanScrollRegion:NSViewRepresentable {
    let vertical:Bool
    let top:Bool
    let enabled:Bool
    let change:(Bool)->Void
    func makeNSView(context:Context)->Region { Region() }
    func updateNSView(_ view:Region,context:Context) { view.state=self }
    static func dismantleNSView(_ view:Region,coordinator:()) { view.stop() }
    final class Region:NSView {
        var state:PlanScrollRegion?
        private var monitor:Any?
        private var gesture=PlanScrollGesture()
        #if DEBUG
        static weak var reviewTarget:Region?
        func reviewScroll(_ amount:CGFloat) -> Bool {
            guard window != nil,bounds.width>340,bounds.height>80,let state,state.enabled else { return false }
            return process(y:amount,x:0,stamp:ProcessInfo.processInfo.systemUptime,
                           precise:true,began:true,inertia:false,state:state)
        }
        #endif
        override func hitTest(_ point:NSPoint)->NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            #if DEBUG
            Self.reviewTarget=self
            #endif
            monitor=NSEvent.addLocalMonitorForEvents(matching:.scrollWheel) { [weak self] event in
                guard let self,let state=self.state,state.enabled,event.window===self.window,
                      !self.isHiddenOrHasHiddenAncestor,self.window?.attachedSheet==nil else { return event }
                let p=self.convert(event.locationInWindow,from:nil)
                guard self.bounds.contains(p) else { return event }
                let left=max(366,self.bounds.width*0.445)
                if state.vertical && p.x>left {
                    if self.gesture.draining && !event.momentumPhase.isEmpty { return nil }
                    return event
                }
                // The preference field keeps native multiline scrolling.
                if p.y<68 && self.window?.firstResponder is NSTextView { return event }
                let handled=self.process(y:event.scrollingDeltaY,x:event.scrollingDeltaX,stamp:event.timestamp,
                    precise:event.hasPreciseScrollingDeltas,began:event.phase.contains(.began),
                    inertia:!event.momentumPhase.isEmpty,state:state)
                return handled ? nil : event
            }
        }
        private func process(y:CGFloat,x:CGFloat,stamp:TimeInterval,precise:Bool,began:Bool,inertia:Bool,state:PlanScrollRegion)->Bool {
            switch gesture.handle(y:y,x:x,time:stamp,precise:precise,began:began,
                                  inertia:inertia,vertical:state.vertical,atTop:state.top) {
            case .pass:return false
            case .absorb:return true
            case .showMap:state.change(true)
            case .showTimeline:state.change(false)
            }
            return true
        }
        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor);self.monitor=nil }
        }
    }
}

struct TripTransition:ViewModifier {
    let key:String
    let group:Namespace.ID
    @Environment(\.accessibilityReduceMotion) private var reduced
    func body(content:Content)->some View {
        if reduced { content }
        else { content.matchedGeometryEffect(id:key,in:group,properties:.position) }
    }
}

/// Only the identity of a stop travels across the screen. Reveal the secondary
/// details once the time, marker and name have nearly reached their new home.
struct TripSupplement:ViewModifier {
    @State private var visible=false
    @Environment(\.accessibilityReduceMotion) private var reduced
    func body(content:Content)->some View {
        content.opacity(visible || reduced ? 1 : 0)
            .onAppear {
                withAnimation(reduced ? nil : .easeOut(duration:0.14).delay(0.29)) { visible=true }
            }
    }
}
