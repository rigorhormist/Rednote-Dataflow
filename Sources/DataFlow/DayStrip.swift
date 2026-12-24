import SwiftUI

struct DayStrip:View {
    @ObservedObject var store:PlanLibrary
    @ObservedObject var scene:MapScene
    let plan:SavedPlan
    let schedule:TripSchedule
    let group:Namespace.ID
    let showMap:()->Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var first:Int?=0
    var body:some View {
        GeometryReader { geometry in
            let width=geometry.size.width
            let tight=geometry.size.height<295
            let count=max(1,min(schedule.visits.count,max(2,Int(width/196))))
            let column=(width-22)/CGFloat(count)
            let more=schedule.visits.count>count
            VStack(alignment:.leading,spacing:tight ? 2 : 10) {
                HStack(spacing:11) {
                    Text("时间轴").font(.system(size:17,weight:.medium))
                        .accessibilityAddTraits(.isHeader)
                    Text(scene.summary).font(.system(size:13)).foregroundStyle(Color.quiet).lineLimit(1)
                    if !schedule.warnings.isEmpty {
                        Image(systemName:"clock.badge.exclamationmark").foregroundStyle(Color.timeInk)
                            .help(schedule.warnings.joined(separator:"\n"))
                    }
                    Spacer()
                    if more {
                        arrow(-1,count:count)
                        Text("\((first ?? 0)+1)–\(min((first ?? 0)+count,schedule.visits.count)) / \(schedule.visits.count)")
                            .font(.system(size:12)).monospacedDigit().foregroundStyle(Color.quiet)
                        arrow(1,count:count)
                    }
                }.padding(.horizontal,10).frame(minHeight:23).modifier(TripSupplement())
                if !tight,let text=schedule.warnings.first {
                    EventTag(symbol:"clock.badge.exclamationmark",label:text).padding(.leading,10)
                }
                Spacer(minLength:0)
                ScrollView(.horizontal) {
                    HStack(alignment:.top,spacing:0) {
                        ForEach(schedule.visits) { visit in
                            if plan.active.indices.contains(visit.id) {
                                TimelineVisit(store:store,scene:scene,plan:plan,visit:visit,base:plan.active[visit.id],
                                              group:group,horizontal:true,compact:tight)
                                    .frame(width:column,alignment:.topLeading).id(visit.id)
                            }
                        }
                    }.scrollTargetLayout().daylightRail(schedule.visits,horizontal:true)
                }
                .scrollBounceBehavior(.basedOnSize,axes:.horizontal)
                .scrollPosition(id:$first,anchor:.leading)
                .scrollTargetBehavior(.viewAligned)
                .frame(width:width-22)
                .clipped()
                .padding(.horizontal,11)
                Spacer(minLength:0)
                if !store.showing {
                    MapRevealCue(hasTable:plan.applied != nil,tight:tight,show:showMap)
                        .frame(maxWidth:.infinity).modifier(TripSupplement())
                }
            }
            .frame(width:width,height:geometry.size.height,alignment:.top)
        }
    }
    private func arrow(_ direction:Int,count:Int)->some View {
        let offset=first ?? 0
        let last=max(0,schedule.visits.count-count)
        return IconButton(direction<0 ? "上一段" : "下一段",direction<0 ? "chevron.left" : "chevron.right",dimension:28,size:12) {
            withAnimation(WorkspaceMotion.selection(reduced)) {
                first=min(last,max(0,offset+direction*count))
            }
        }.disabled(direction<0 ? offset==0 : offset>=last)
    }
}

struct ScrollCuePhase {
    let sweep:Double
    let drop:Double
    init(elapsed:TimeInterval) {
        let phase=elapsed.truncatingRemainder(dividingBy:3.7)
        let move=min(1,phase/2.25)
        sweep = -0.38+1.76*move
        let bob=min(1,max(0,(phase-0.65)/2.25))
        drop=(1-cos(.pi*2*bob))/2
    }
}

/// Keep the moving highlight confined to the glyphs and the one chevron.
private struct MapRevealCue:View {
    let hasTable:Bool
    let tight:Bool
    let show:()->Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.controlActiveState) private var activity
    @State private var start=Date()
    @State private var hovered=false
    private var active:Bool {
        #if DEBUG
        if Bundle.main.bundleIdentifier=="studio.dataflow.review" { return !reduced }
        #endif
        return !reduced && activity != .inactive
    }
    private var title:String { hasTable ? "向下滚动查看行程和地图" : "向下滚动查看地图" }
    var body:some View {
        Button(action:show) {
            TimelineView(.animation(minimumInterval:1.0/30,paused:!active)) { context in
                let phase=ScrollCuePhase(elapsed:active ? max(0,context.date.timeIntervalSince(start)) : 0)
                let ink=hovered ? Color.white : Color.disclosureInk
                VStack(spacing:tight ? 2 : 5) {
                    Text(title).font(.system(size:tight ? 12.5 : 14,weight:.regular))
                        .tracking(0.7)
                        .foregroundStyle(LinearGradient(colors:[ink,.white,.white,ink],
                          startPoint:UnitPoint(x:phase.sweep-0.29,y:0.53),
                          endPoint:UnitPoint(x:phase.sweep+0.29,y:0.47)))
                    Image(systemName:"chevron.down")
                        .font(.system(size:tight ? 14 : 17,weight:.medium))
                        .foregroundStyle(ink.opacity(0.82+0.18*phase.drop))
                        .offset(y:(tight ? 3 : 5)*phase.drop)
                }
                .padding(.bottom,tight ? 3 : 7)
                .frame(minWidth:165,minHeight:tight ? 36 : 50)
                .contentShape(Rectangle())
            }
        }.buttonStyle(.plain).onHover { hovered=$0 }
            .accessibilityLabel(hasTable ? "显示具体行程和地图" : "显示竖向时间轴和地图")
            .accessibilityIdentifier("plan.revealMap")
    }
}
