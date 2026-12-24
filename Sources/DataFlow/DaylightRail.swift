import SwiftUI

/// A narrow slice of sky. Sample both high sky and horizon at the same
/// solar elevation. These colours describe daylight, not a weather forecast.
struct SkyColor {
    let sky:Color
    let horizon:Color
    static let unknown=Self(sky:Color(rgb:0x717989),horizon:Color(rgb:0x8b929d))

    // Elevation, high sky, horizon. Dusk loses colour quickly after sunset.
    private static let palette:[(Double,Int,Int)]=[
        (-18,0x202e50,0x758ab2),
        (-12,0x243662,0x7b90b9),
        (-7,0x283f72,0x8999bf),
        (-5,0x344f83,0x9096b3),
        (-3,0x485d8a,0xc49484),
        (-1,0x667599,0xff9e59),
        (0,0x78859e,0xffb068),
        (3,0x849bb0,0xf6c48f),
        (7,0x8cacc6,0xe7d2b4),
        (12,0x84adce,0xc6d4db),
        (18,0x699bd0,0xb0d0e7),
        (26,0x477fba,0x94c2e5),
        (35,0x427cbb,0x88c3ef),
        (55,0x387fc6,0x80bff0),
        (90,0x3377bd,0x70b4eb)
    ]

    static func at(_ height:Double)->Self {
        let table=Self.palette
        let i=table.firstIndex(where:{ $0.0>=height }) ?? table.count-1
        let a=table[max(0,i-1)],b=table[i]
        let u=i==0 ? 0 : min(1,(height-a.0)/(b.0-a.0))
        return Self(sky:Color(rgb:a.1).mix(with:Color(rgb:b.1),by:u),
                    horizon:Color(rgb:a.2).mix(with:Color(rgb:b.2),by:u))
    }
}

/// Map each stop's times, including travel and breaks, onto its own part of
/// the continuous rail. The final interval goes all the way to departure.
struct SkyRibbon {
    struct Sample {
        let offset:CGFloat
        let color:SkyColor
    }
    struct Crossing:Identifiable {
        let minute:Int
        let offset:CGFloat
        let rising:Bool
        let radius:CGFloat
        var id:Int { minute }
    }
    var samples=[Sample]()
    var events=[Crossing]()

    init(visits:[TripSchedule.Visit],offsets:[CGFloat]) {
        guard visits.count+1==offsets.count else { return }
        for (i,visit) in visits.enumerated() {
            let x=offsets[i],width=offsets[i+1]-x
            guard width>0 else { continue }
            let end=i+1<visits.count ? visits[i+1].start : visit.end
            guard let a=visit.start,let b=end,a<=b,let location=visit.daylight else {
                samples.append(Sample(offset:x,color:.unknown))
                samples.append(Sample(offset:x+width,color:.unknown))
                continue
            }
            func position(_ minute:Int)->CGFloat {
                x+width*CGFloat(minute-a)/CGFloat(max(1,b-a))
            }
            for offset in (a/1440)...(b/1440) {
                let sky=location.offset(offset)
                let base=offset*1440
                let begin=max(a,base),finish=min(b,base+1440)
                var moments=Set(stride(from:begin,through:finish,by:max(8,(b-a)/56)))
                moments.insert(finish)
                for (time,rising) in [(sky.sunrise,true),(sky.sunset,false)] {
                    guard let time else { continue }
                    let minute=base+time
                    if (begin..<finish).contains(minute) {
                        let point=position(minute)
                        if point>x+12 && point<x+width-12 && point-(events.last?.offset ?? -20)>17 {
                            // A short vertical visit still needs some sky on both
                            // sides of the sun. Never light the entire interval.
                            let space=min(point-x,x+width-point)
                            let radius=min(44,space*0.68)
                            events.append(Crossing(minute:minute,offset:point,rising:rising,radius:radius))
                        }
                    }
                    for delta in [-24,-12,-5,0,5,12,24] where (begin...finish).contains(minute+delta) {
                        moments.insert(minute+delta)
                    }
                }
                for minute in moments.sorted() {
                    let color=SkyColor.at(sky.elevation(minute:minute-base))
                    samples.append(Sample(offset:position(minute),color:color))
                }
            }
            if a==b,let sample=samples.last {
                samples.append(Sample(offset:x+width,color:sample.color))
            }
        }
    }
}

struct RailNodes:PreferenceKey {
    static let defaultValue=[Int:Anchor<CGRect>]()
    static func reduce(value:inout [Int:Anchor<CGRect>],nextValue:()->[Int:Anchor<CGRect>]) {
        value.merge(nextValue(),uniquingKeysWith:{ _,next in next })
    }
}

extension View {
    func daylightRail(_ visits:[TripSchedule.Visit],horizontal:Bool)->some View {
        backgroundPreferenceValue(RailNodes.self) { anchors in
            GeometryReader { proxy in
                let frames=visits.compactMap { visit in anchors[visit.id].map { proxy[$0] } }
                if frames.count==visits.count,let first=frames.first {
                    let offsets=frames.map { horizontal ? $0.midX-first.midX : $0.midY-first.midY }
                    let length=horizontal ? proxy.size.width-first.midX-13 : proxy.size.height-first.midY-10
                    if length>0 {
                        DaylightRail(visits:visits,offsets:offsets+[length],horizontal:horizontal)
                            .frame(width:horizontal ? length : 20,height:horizontal ? 20 : length)
                            .position(x:first.midX+(horizontal ? length/2 : 0),
                                      y:first.midY+(horizontal ? 0 : length/2))
                            .modifier(TripSupplement())
                    }
                }
            }.allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}

/// Preserve the same horizon in either orientation. The sun sits directly
/// on the horizon at the crossing, without a cutout or a gap in the stroke.
private struct DaylightRail:View {
    let sky:Gradient
    let horizon:Gradient
    let events:[SkyRibbon.Crossing]
    let horizontal:Bool

    init(visits:[TripSchedule.Visit],offsets:[CGFloat],horizontal:Bool) {
        self.horizontal=horizontal
        let strip=SkyRibbon(visits:visits,offsets:offsets)
        let length=max(1,offsets.last ?? 0)
        func gradient(_ key:KeyPath<SkyColor,Color>)->Gradient {
            Gradient(stops:strip.samples.map { point in
                .init(color:point.color[keyPath:key],location:point.offset/length)
            })
        }
        sky=gradient(\.sky)
        horizon=gradient(\.horizon)
        events=strip.events
    }

    private func band(_ gradient:Gradient)->LinearGradient {
        LinearGradient(gradient:gradient,startPoint:horizontal ? .leading : .top,
                       endPoint:horizontal ? .trailing : .bottom)
    }

    var body:some View {
        let thickness:CGFloat=horizontal ? 11 : 9
        ZStack(alignment:.topLeading) {
            band(sky)
            band(horizon).mask {
                LinearGradient(colors:[.clear,.white.opacity(0.24),.white],
                               startPoint:horizontal ? .top : .leading,endPoint:horizontal ? .bottom : .trailing)
            }
            ForEach(events) { event in
                let cross=thickness*0.84
                let x=horizontal ? event.offset : cross,y=horizontal ? cross : event.offset
                RadialGradient(colors:[Color(rgb:0xffdf99),Color(rgb:0xffab5f).opacity(0.75),.clear],
                               center:.center,startRadius:3,endRadius:25)
                    .frame(width:50,height:50)
                    .scaleEffect(x:horizontal ? event.radius/25 : 0.63,y:horizontal ? 0.63 : event.radius/25)
                    .position(x:x,y:y)
                Circle().fill(Color(rgb:0xfff5ce)).frame(width:9,height:9).position(x:x,y:y)
            }
        }
        .frame(width:horizontal ? nil : thickness,height:horizontal ? thickness : nil)
        .clipShape(Capsule())
        .overlay { Capsule().strokeBorder(.white.opacity(0.13),lineWidth:0.6) }
        .frame(maxWidth:.infinity,maxHeight:.infinity)
    }
}
