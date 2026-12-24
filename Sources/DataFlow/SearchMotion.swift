import SwiftUI

struct BotProgress:View {
    static let caption="正在阅读小红书"
    var onBrowse:(()->Void)?
    var body:some View {
        VStack(spacing:10) {
            SwirlBot().frame(width:116,height:116)
            Text(Self.caption).font(.system(size:16)).foregroundStyle(.white)
                .accessibilityIdentifier("search.phase")
            if let onBrowse {
                Button("查看笔记",action:onBrowse)
                    .buttonStyle(CapsuleAction(subtle:true,height:31))
            }
        }
    }
}

/// Share a clock origin and isolate animation invalidations to two small canvases.
/// There is no timer in the resting app or when Reduce Motion is on.
private struct ProcessingFrame<Content:View>:View {
    @EnvironmentObject private var ws:Workspace
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.scenePhase) private var phase
    @ViewBuilder var draw:(TimeInterval,Bool)->Content
    private var stopped:Bool {
        reduced || phase == .background || ws.detail != nil || ws.panel != nil ||
        ws.page != .search || ws.expanded || !ws.busy
    }
    private var fixed:TimeInterval? {
        #if DEBUG
        if let sample=ws.motionSample { return sample }
        #endif
        return stopped ? 0.46 : nil
    }
    var body:some View {
        Group {
            if let fixed { draw(fixed,false) }
            else {
                TimelineView(.animation(minimumInterval:1.0/45)) { clock in
                    draw(max(0,clock.date.timeIntervalSince(ws.beganProcessing)),true)
                }
            }
        }.accessibilityHidden(true)
    }
}

// Native port of Arcspot DesignLibrary / Bloub / swirl (states.ts, decor.ts,
// face.ts), MIT © 2026 Jérémy Perret. See Resources/Bloub-LICENSE.txt.
// These are the original seeded RINGS[0...2] and their three gradient stops.
enum Bloub {
    struct Ring {
        let radius,flatten,tilt,speed,phase,sweep,width:Double
        let colors:[Color]
    }
    static let rings=[
        Ring(radius:1.37431559,flatten:0.27493661,tilt:0.11163715,speed:3.53125150,
             phase:3.52158056,sweep:0.74528791,width:0.05260622,
             colors:[Color(rgb:0xd37169),Color(rgb:0xd3a969),Color(rgb:0xc5d369)]),
        Ring(radius:1.34780307,flatten:0.31694401,tilt:1.00931099,speed:3.41125222,
             phase:6.14690801,sweep:0.64680766,width:0.06018400,
             colors:[Color(rgb:0xadd369),Color(rgb:0x72d369),Color(rgb:0x69d39b)]),
        Ring(radius:1.39602549,flatten:0.40733768,tilt:1.10397642,speed:3.68066443,
             phase:1.06276436,sweep:0.84125990,width:0.05617754,
             colors:[Color(rgb:0x69d39e),Color(rgb:0x69d2d3),Color(rgb:0x699cd3)])
    ]
    static let cycle=1.3
    static func opacity(_ i:Int,_ t:Double) -> Double {
        min(1,max(0,(t-Double(i)*0.06)/0.14))*min(1,max(0,(1.22-t)/0.34))
    }

    private struct Orbit {
        var front=Path(),back=Path()
        let brush:GraphicsContext.Shading
        let pen:StrokeStyle
        let alpha:Double
        init(_ i:Int,_ t:Double) {
            let seed=rings[i]
            alpha=opacity(i,t)
            let a=seed.radius*100
            let u=cos(seed.tilt),v=sin(seed.tilt)
            brush = .linearGradient(Gradient(colors:seed.colors),
                    startPoint:CGPoint(x:-a*u,y:10-a*v),endPoint:CGPoint(x:a*u,y:10+a*v))
            pen=StrokeStyle(lineWidth:seed.width*100,lineCap:.round,lineJoin:.round)
            let spin=seed.phase+t*seed.speed*2*Double.pi
            var previous:Bool?
            for j in 0...64 {
                let theta=spin+Double(j)/64*seed.sweep*2*Double.pi
                let x=cos(theta),y=sin(theta)*seed.flatten
                let point=CGPoint(x:a*(x*u-y*v),y:10+a*(x*v+y*u))
                let behind=y<0
                if behind {
                    if previous==true { back.addLine(to:point) } else { back.move(to:point) }
                } else {
                    if previous==false { front.addLine(to:point) } else { front.move(to:point) }
                }
                previous=behind
            }
        }
    }

    static func paint(_ context:inout GraphicsContext,size:CGSize,elapsed:TimeInterval,gaze:BloubGaze) {
        let t=elapsed.truncatingRemainder(dividingBy:cycle)
        let scale=min(size.width,size.height)/360
        context.translateBy(x:size.width/2,y:size.height/2)
        context.scaleBy(x:scale,y:scale)
        let arcs=rings.indices.compactMap { opacity($0,t)>0 ? Orbit($0,t) : nil }
        for arc in arcs {
            context.opacity=arc.alpha
            context.stroke(arc.back,with:arc.brush,style:arc.pen)
        }
        context.opacity=1
        let sphere=Path(ellipseIn:CGRect(x:-100,y:-100,width:200,height:200))
        context.fill(sphere,with:.color(Color(rgb:0xf1efe9)))
        var face=context
        face.clip(to:sphere)
        let eye=Path(roundedRect:CGRect(x:-9.3,y:-20.6,width:18.6,height:41.2),cornerRadius:9.3)
        for transform in gaze.eyes { face.fill(eye.applying(transform),with:.color(Color(rgb:0x202127))) }
        for arc in arcs {
            context.opacity=arc.alpha
            context.stroke(arc.front,with:arc.brush,style:arc.pen)
        }
    }
}

struct SwirlBot:View {
    @State private var tracker=BloubTracker()
    var body:some View {
        ProcessingFrame { time,active in
            let gaze=tracker.gaze(at:time,active:active)
            Canvas { context,size in Bloub.paint(&context,size:size,elapsed:time,gaze:gaze) }
        }
        .background { BloubAnchor(tracker:tracker).allowsHitTesting(false).accessibilityHidden(true) }
    }
}

/// Trace by arc length, starting at the upper-left tangent and moving right.
/// The path wraps through zero without reversing or sweeping across the input.
struct HaloTrack {
    let rect:CGRect
    var radius:CGFloat { rect.height/2 }
    var straight:CGFloat { max(0,rect.width-rect.height) }
    var perimeter:CGFloat { 2*(straight + .pi*radius) }

    func point(_ progress:CGFloat) -> CGPoint {
        var d=(progress-floor(progress))*perimeter
        if d<straight { return CGPoint(x:rect.minX+radius+d,y:rect.minY) }
        d-=straight
        if d < .pi*radius {
            let a=d/radius
            return CGPoint(x:rect.maxX-radius+radius*sin(a),y:rect.midY-radius*cos(a))
        }
        d -= .pi*radius
        if d<straight { return CGPoint(x:rect.maxX-radius-d,y:rect.maxY) }
        let a=(d-straight)/radius
        return CGPoint(x:rect.minX+radius-radius*sin(a),y:rect.midY+radius*cos(a))
    }

    // Overlapping soft radial gradients, with no outline or bright leading
    // edge. The raised cosine has zero slope at both ends of the moving light.
    static let period:TimeInterval=7.2
    static let spread:CGFloat=54
    static let extent:CGFloat=0.58
    static let padding:CGFloat=spread+5

    static func falloff(_ t:CGFloat) -> CGFloat {
        guard (0...1).contains(t) else { return 0 }
        return 0.5-0.5*cos(t*2 * .pi)
    }

    private static let brushes:[Gradient]=(0...24).map { step in
        let t=Double(step)/24
        let tint=Color(red:0.62-0.20*t,green:0.60+0.23*t,blue:1)
        return Gradient(stops:[
            .init(color:tint,location:0),
            .init(color:tint.opacity(0.94),location:0.11),
            .init(color:tint.opacity(0.76),location:0.22),
            .init(color:tint.opacity(0.51),location:0.34),
            .init(color:tint.opacity(0.30),location:0.46),
            .init(color:tint.opacity(0.12),location:0.62),
            .init(color:tint.opacity(0.035),location:0.79),
            .init(color:tint.opacity(0),location:1)
        ])
    }

    func glow(_ context:inout GraphicsContext,elapsed:TimeInterval) {
        guard rect.width>=rect.height,rect.height>0 else { return }
        let length=perimeter*Self.extent
        let count=max(1,Int(ceil(length/13)))
        let spacing=length/CGFloat(count)
        let phase=elapsed/Self.period
        let radius=Self.spread
        for i in 0..<count {
            let fraction=(CGFloat(i)+0.5)/CGFloat(count)
            let center=point(phase+(fraction-0.5)*Self.extent)
            let gradient=Self.brushes[Int((fraction*24).rounded())]
            // Normalize the overlap for compact, multi-line and wide fields.
            context.opacity=Self.falloff(fraction)*spacing*0.0066
            let rect=CGRect(x:center.x-radius,y:center.y-radius,width:radius*2,height:radius*2)
            context.fill(Path(rect),with:.radialGradient(gradient,center:center,startRadius:0,endRadius:radius))
        }
    }
}

struct SearchHalo:View {
    var body:some View {
        ProcessingFrame { time,_ in
            Canvas { context,size in
                let inset=HaloTrack.spread
                let track=HaloTrack(rect:CGRect(origin:.zero,size:size).insetBy(dx:inset,dy:inset))
                track.glow(&context,elapsed:time)
            }
        }
        .padding(-HaloTrack.padding)
        .allowsHitTesting(false)
    }
}
