import SwiftUI
import MapKit

struct EventTag:View {
    let symbol:String
    let label:String
    var color:Color = .timeInk
    var body:some View {
        Label(label,systemImage:symbol)
            .font(.system(size:12.5,weight:.regular))
            .foregroundStyle(color).lineLimit(2)
            .fixedSize(horizontal:false,vertical:true)
    }
}
struct VisitSignals:View {
    let visit:TripSchedule.Visit
    var locked=false
    var body:some View {
        if let rise=visit.sunrise {
            EventTag(symbol:"sunrise.fill",label:"预计日出 "+TripClock.label(rise),color:Color.solarInk)
        }
        if let sunset=visit.visibleSunset {
            EventTag(symbol:"sunset.fill",label:"预计日落 "+TripClock.label(sunset),color:Color.solarInk)
        } else if let target=visit.target {
            EventTag(symbol:"calendar.badge.clock",label:"计划到达 "+TripClock.label(target),color:Color.clockInk)
        }
        if visit.meal { EventTag(symbol:"fork.knife",label:"用餐") }
        if locked { EventTag(symbol:"lock.fill",label:"已锁定",color:Color.disclosureInk) }
    }
}
struct PauseLine:View {
    let segment:TripSchedule.Interval
    var body:some View {
        let meal=segment.title.contains("餐")
        EventTag(symbol:meal ? "fork.knife" : segment.title.contains("等候") ? "hourglass" : "cup.and.saucer",
                 label:segment.range+"  "+segment.title,color:Color.clockInk)
    }
}

struct LegView:View {
    @ObservedObject var scene:MapScene
    let visit:TripSchedule.Visit
    var compact=false
    @State private var expanded=false
    @EnvironmentObject private var ws:Workspace
    private func navigate(_ key:MapLeg,transit:Bool=false) {
        if !key.open(in:scene,transit:transit) { ws.notify("暂时无法打开地图。") }
    }
    var body:some View {
        if let key=visit.leg {
            VStack(alignment:.leading,spacing:8) {
                if let road=visit.road {
                    Button { expanded.toggle() } label: {
                        HStack(alignment:.firstTextBaseline,spacing:7) {
                            Image(systemName:key.symbol).frame(width:15)
                            Text(key.title+" "+MapScene.distance(road.distance)+"，约 "+MapScene.duration(road.minutes+visit.buffer))
                                .multilineTextAlignment(.leading).fixedSize(horizontal:false,vertical:true)
                            Image(systemName:expanded ? "chevron.up" : "chevron.down").font(.system(size:10))
                                .foregroundStyle(Color.disclosureInk)
                        }.frame(minHeight:27).contentShape(Rectangle())
                    }.buttonStyle(.plain).foregroundStyle(Color.transferInk)
                        .help(expanded ? "收起分段路线" : "展开分段路线")
                        .accessibilityValue(expanded ? "已展开" : "已收起")
                    if (!compact && !road.name.isEmpty) || visit.buffer>0 {
                        HStack(alignment:.firstTextBaseline,spacing:7) {
                            Image(systemName:compact ? "clock" : "road.lanes").frame(width:15)
                            Text([compact || road.name.isEmpty ? nil : "经"+road.name,
                                  visit.buffer>0 ? "含上下车 \(visit.buffer) 分钟" : nil]
                                .compactMap { $0 }.joined(separator:"，"))
                                .fixedSize(horizontal:false,vertical:true)
                        }.foregroundStyle(Color.quiet)
                    }
                    if expanded {
                        VStack(alignment:.leading,spacing:9) {
                            ForEach(road.steps.indices,id:\.self) { i in
                                let step=road.steps[i]
                                HStack(alignment:.firstTextBaseline,spacing:8) {
                                    Text("\(i+1)").monospacedDigit().foregroundStyle(Color.quiet).frame(width:18,alignment:.trailing)
                                    Text(step.instruction).lineSpacing(3)
                                        .fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
                                    Spacer(minLength:0)
                                    if step.metres>=1 { Text(MapScene.distance(step.metres)).foregroundStyle(Color.quiet).fixedSize() }
                                }
                            }
                            Button { navigate(key) } label: {
                                Label(road.terminalGap==nil ? "用地图导航" : "在地图中核对终点",systemImage:"arrow.up.right")
                            }.buttonStyle(CapsuleAction(subtle:true,height:29))
                        }.foregroundStyle(Color.readingInk)
                    }
                }
                if let reserve=visit.reserve {
                    HStack(alignment:.firstTextBaseline,spacing:7) {
                        Image(systemName:"clock.badge.questionmark").frame(width:15)
                        Text(reserve.title)
                        if !compact && !scene.resolving && !scene.routing {
                            Button("重试") { scene.retry() }.buttonStyle(.plain).foregroundStyle(Color.disclosureInk)
                        }
                    }.foregroundStyle(Color.clockInk)
                    if visit.road==nil && (scene.routing || scene.resolving) {
                        Text("正在查路线").foregroundStyle(Color.quiet).padding(.leading,22)
                    } else {
                        Text(reserve.explanation).foregroundStyle(Color.quiet).padding(.leading,22)
                            .fixedSize(horizontal:false,vertical:true)
                    }
                }
                let alternative=scene.itinerary?.transit?.first {
                    $0.from==scene.info.rows[key.from-1].label && $0.to==scene.info.rows[key.to-1].label
                }
                let rail=alternative != nil || scene.instruction(key).contains("地铁")
                if let alternative {
                    HStack(spacing:4) {
                        Label("地铁备选，经"+alternative.station,systemImage:"tram")
                            .fixedSize(horizontal:false,vertical:true)
                        if !compact { SourceLinks(ids:alternative.sources) }
                    }.foregroundStyle(Color.readingInk)
                }
                if scene.places[key.from] != nil && scene.places[key.to] != nil && (rail || (expanded && key.mode=="drive")) {
                    Button { navigate(key,transit:true) } label: {
                        Label(rail ? "在地图中查地铁" : "在地图中查公交和地铁",systemImage:"arrow.up.right")
                    }.buttonStyle(.plain).foregroundStyle(Color.disclosureInk).frame(minHeight:24)
                }
            }.font(.system(size:compact ? 12.5 : 13))
                .onChange(of:visit.leg) { expanded=false }
        }
    }
}

/// The inset belongs to the reading pane, never the map or the scrolling
/// title. ScrollView reserves its measured height, including the clearances.
struct JourneySave:View {
    @ObservedObject var scene:MapScene
    @ObservedObject var store:PlanLibrary
    @EnvironmentObject private var ws:Workspace
    var body:some View {
        if let route=scene.itinerary,let key=ws.planKey(for:scene) {
            let saved=store.archive.plans.contains { $0.source==key }
            let canCombine=scene.routes.count>1 && !store.archive.plans.contains {
                $0.source==key && store.archive.trip($0.id) != nil
            }
            let count=DayLabel.companions(scene.routes.map(\.label),selected:scene.activeRoute ?? 0).count
            GlassEffectContainer(spacing:6) {
                HStack(spacing:10) {
                    JourneyAction(title:saved ? "查看规划" : "存入规划",
                                  symbol:saved ? "calendar.badge.checkmark" : "calendar.badge.plus") {
                        ws.saveItinerary(scene)
                    }
                    .help(saved ? "打开已存的「\(route.label)」" : "将「\(route.label)」存入规划")
                    .accessibilityValue(route.label)
                    .accessibilityIdentifier("journey.save")
                    if canCombine {
                        JourneyAction(title:count>1 ? "合并 \(count) 天" : "合并行程",
                                      symbol:"calendar.day.timeline.left") {
                            ws.combining=store.selection(for:scene,source:key)
                        }
                        .help("选择多条行程合并为一个规划")
                        .disabled(store.pending).accessibilityIdentifier("journey.combine")
                    }
                }
                .frame(maxWidth:canCombine ? 290 : 140)
            }
            .padding(.horizontal,6).padding(.top,16).padding(.bottom,18)
            .frame(maxWidth:.infinity,alignment:.center)
            .background {
                LinearGradient(stops:[.init(color:Color.readingGround.opacity(0),location:0),
                                      .init(color:Color.readingGround.opacity(0.93),location:0.32),
                                      .init(color:Color.readingGround,location:0.9)],
                               startPoint:.top,endPoint:.bottom)
                    .allowsHitTesting(false)
            }
        }
    }
}

struct JourneyHeading:View {
    @ObservedObject var scene:MapScene
    let schedule:TripSchedule
    var compact=false
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            VStack(alignment:.leading,spacing:7) {
                Text(scene.title).foregroundStyle(Color.focusInk)
                    .font(.system(size:compact ? 18 : 22,weight:.medium))
                    .fixedSize(horizontal:false,vertical:true).accessibilityAddTraits(.isHeader)
                if let total=schedule.total {
                    Text(schedule.range+"   "+MapScene.duration(total))
                        .font(.system(size:13.5)).monospacedDigit().foregroundStyle(Color.clockInk)
                }
            }
            if let cells=scene.itinerary?.option?.cells,!cells.isEmpty {
                Text([cells.first,cells.count>2 ? cells.last : nil].compactMap { $0 }
                    .map { $0.trimmingCharacters(in:CharacterSet(charactersIn:"，。 ")) }
                    .joined(separator:"。")+"。")
                    .font(.system(size:14.5)).lineSpacing(5).foregroundStyle(Color.readingInk)
                    .fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
            }
            ForEach(schedule.warnings,id:\.self) { text in
                EventTag(symbol:"clock.badge.exclamationmark",label:text)
            }
        }
    }
}

struct RouteBook:View {
    @ObservedObject var scene:MapScene
    @EnvironmentObject private var ws:Workspace
    var compact=false
    var body:some View {
        let schedule=TripSchedule(scene:scene)
        VStack(alignment:.leading,spacing:19) {
            JourneyHeading(scene:scene,schedule:schedule,compact:compact)
            VStack(alignment:.leading,spacing:0) {
                ForEach(schedule.visits) { visit in
                    let row=scene.info.rows[visit.number-1]
                    HStack(alignment:.top,spacing:12) {
                        VStack(spacing:5) {
                            StopNumber(number:visit.id+1,selected:scene.selected==visit.number,size:23)
                            if visit.leg != nil { Line(vertical:true) }
                        }.frame(width:23)
                        VStack(alignment:.leading,spacing:7) {
                            HStack(alignment:.top,spacing:4) {
                                Button {
                                    scene.focus(visit.number)
                                    if compact { ws.expand() }
                                } label: {
                                    Text(row.label).font(.system(size:compact ? 16 : 17,weight:.medium))
                                        .multilineTextAlignment(.leading).fixedSize(horizontal:false,vertical:true)
                                        .foregroundStyle(scene.selected==visit.number ? Color.focusInk : .white)
                                }.buttonStyle(.plain).help("在地图上查看"+row.label)
                                SourceLinks(ids:row.references)
                                Spacer(minLength:2)
                            }
                            HStack(spacing:9) {
                                if visit.start != nil {
                                    Text(visit.timeRange)
                                        .monospacedDigit().foregroundStyle(Color.clockInk)
                                }
                                Text(visit.stay>0 ? "停留 "+MapScene.duration(visit.stay) : "途经").foregroundStyle(Color.quiet)
                            }.font(.system(size:13))
                            VisitSignals(visit:visit)
                            if scene.failed.contains(visit.number) {
                                EventTag(symbol:"mappin.slash",label:scene.locationStatus(visit.number))
                            } else if let found=scene.places[visit.number]?.name,found != row.label,
                                      scene.verified.contains(visit.number) || row.exit != nil || PlaceMatching.alternativeQuery(row.label) != nil ||
                                      (row.label.count<=3 && found.count>row.label.count+2) {
                                EventTag(symbol:"mappin",label:found,color:Color.quiet)
                            }
                            TipList(row:row,compact:compact)
                            ForEach(visit.breaks) { PauseLine(segment:$0) }
                            if let key=visit.leg {
                                LegView(scene:scene,visit:visit,compact:compact)
                                    .padding(.top,2).id(key)
                            }
                            ForEach(visit.afterTravel) { PauseLine(segment:$0) }
                        }.frame(maxWidth:.infinity,alignment:.leading)
                            .padding(.bottom,visit.leg==nil ? 0 : 20)
                    }.fixedSize(horizontal:false,vertical:true).id("visit-\(visit.id)")
                }
            }
        }.id(scene.layer)
    }
}

private struct JourneyAction:View {
    let title:String
    let symbol:String
    let action:()->Void
    @Environment(\.accessibilityReduceTransparency) private var solid

    var body:some View {
        Button(action:action) {
            HStack(spacing:8) {
                Image(systemName:symbol).font(.system(size:17,weight:.medium))
                    .frame(width:22,height:22).accessibilityHidden(true)
                Text(title).font(.system(size:15,weight:.medium))
                    .lineLimit(1).minimumScaleFactor(0.92)
            }.padding(.horizontal,8).frame(maxWidth:.infinity).frame(height:46)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain).foregroundStyle(.white)
        .background(Color.dockGround.opacity(solid ? 1 : 0.38),in:Capsule())
        .glassEffect(.regular.tint(.white.opacity(0.065)).interactive(),in:.capsule)
        .accessibilityLabel(title)
    }
}
