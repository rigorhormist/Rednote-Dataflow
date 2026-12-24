import AppKit
import SwiftUI

// Arcspot Bloub preview, DesktopBehavior.swift and face.ts.
// MIT © 2026 Jérémy Perret. See Resources/Bloub-LICENSE.txt.
struct BloubGaze:Equatable {
    var yaw:Double
    var pitch:Double
    static let rest=BloubGaze(yaw:28.49,pitch:28.62)

    /// AppKit window coordinates have their origin at the bottom left.
    static func toward(_ delta:CGSize) -> Self {
        let yaw=max(-60,min(60,delta.width/6)),pitch=max(-35,min(35,delta.height/8))
        // Keep both eyes legible even in the 37 pt control. Preserve the
        // original response nearby and soften large turns toward the rim.
        let turn=hypot(yaw,pitch)
        let gain=turn<=30 ? 1 : (30+12*tanh((turn-30)/12))/turn
        return Self(yaw:yaw*gain,pitch:pitch*gain)
    }

    /// Place each eye on the sphere and project its two tangent axes. Turning
    /// away narrows the far eye, even when looking up or down at the same time.
    var eyes:[CGAffineTransform] {
        typealias Vector=SIMD3<Double>
        func spin(_ a:Vector,_ b:Vector,_ degrees:Double) -> (Vector,Vector) {
            let radians=degrees * .pi/180
            let c=cos(radians),s=sin(radians)
            return (a*c+b*s,b*c-a*s)
        }
        let (front,side)=spin(Vector(0,0,1),Vector(1,0,0),yaw)
        let (vertical,face)=spin(Vector(0,1,0),front,pitch)
        let (right,down)=spin(side,vertical,-13)
        return [-15.46,15.46].map { angle in
            let (center,tangent)=spin(face,right,angle)
            return CGAffineTransform(a:tangent.x,b:tangent.y,c:down.x,d:down.y,
                                     tx:100*center.x,ty:100*center.y)
        }
    }
}

struct GazeMotion {
    private(set) var pose=BloubGaze.rest
    private var previous:TimeInterval?

    mutating func step(toward target:BloubGaze?,at now:TimeInterval) -> BloubGaze {
        defer { previous=now }
        let destination=target ?? .rest
        guard let previous,now>=previous,now-previous<0.5 else {
            pose=destination
            return pose
        }
        let mix=1-exp(-(now-previous)/(target==nil ? 0.105 : 0.052))
        pose.yaw+=(destination.yaw-pose.yaw)*mix
        pose.pitch+=(destination.pitch-pose.pitch)*mix
        return pose
    }
}

/// This view never receives clicks. Its only job is to locate the current bot
/// in its own window, including the smaller version in the floating control.
@MainActor
final class BloubTracker {
    weak var anchor:NSView?
    private var motion=GazeMotion()

    func gaze(at time:TimeInterval,active:Bool) -> BloubGaze {
        #if DEBUG
        if let point=VisualReview.pointer,let anchor {
            return motion.step(toward:Self.target(at:point,inside:anchor),at:time)
        }
        #endif
        guard active else {
            motion=GazeMotion()
            return .rest
        }
        let target:BloubGaze?
        if let anchor,let window=anchor.window,window.isKeyWindow,
           window.occlusionState.contains(.visible),!anchor.isHiddenOrHasHiddenAncestor {
            target=Self.target(at:window.mouseLocationOutsideOfEventStream,inside:anchor)
        } else { target=nil }
        return motion.step(toward:target,at:time)
    }

    static func target(at point:CGPoint,inside anchor:NSView) -> BloubGaze? {
        guard let window=anchor.window,let content=window.contentView,
              content.bounds.contains(content.convert(point,from:nil)),!anchor.bounds.isEmpty else { return nil }
        let local=anchor.convert(point,from:nil)
        let dy=local.y-anchor.bounds.midY
        return .toward(CGSize(width:local.x-anchor.bounds.midX,height:anchor.isFlipped ? -dy : dy))
    }
}

struct BloubAnchor:NSViewRepresentable {
    let tracker:BloubTracker
    private final class Anchor:NSView {
        override func hitTest(_ point:NSPoint) -> NSView? { nil }
    }
    func makeNSView(context:Context) -> NSView {
        let view=Anchor()
        tracker.anchor=view
        return view
    }
    func updateNSView(_ view:NSView,context:Context) { tracker.anchor=view }
}
