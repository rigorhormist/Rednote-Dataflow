import SwiftUI

struct PlanTimeline:View {
    @ObservedObject var store:PlanLibrary
    @ObservedObject var scene:MapScene
    let plan:SavedPlan
    let schedule:TripSchedule
    let group:Namespace.ID
    @Binding var atTop:Bool
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body:some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment:.leading,spacing:0) {
                    Color.clear.frame(height:3).id("schedule")
                    if let applied=plan.applied {
                        HStack {
                            Text("具体行程").font(.system(size:19,weight:.medium)).foregroundStyle(Color.focusInk)
                                .accessibilityAddTraits(.isHeader)
                            Spacer()
                            if store.previous != nil {
                                Button { store.undo() } label: {
                                    Label(store.trip==nil ? "撤销应用" : "撤销全程",systemImage:"arrow.uturn.backward")
                                }.buttonStyle(CapsuleAction(subtle:true,height:30)).disabled(store.pending)
                            }
                        }.padding(.bottom,10)
                        if let advice=applied.overnight {
                            NightAdvice(title:"住宿与次日安排",text:advice).padding(.bottom,12)
                        } else if store.dayIndex>0,store.days.indices.contains(store.dayIndex-1),
                                  let previous=store.days[store.dayIndex-1].applied?.overnight {
                            NightAdvice(title:"从前一晚出发",text:previous).padding(.bottom,12)
                        }
                        ScheduleTable(plan:plan,times:schedule,suggestion:applied)
                        Line().padding(.vertical,18)
                        Text("调整时间轴").font(.system(size:18,weight:.medium)).foregroundStyle(Color.focusInk)
                            .padding(.bottom,15).accessibilityAddTraits(.isHeader)
                    }
                    if !schedule.warnings.isEmpty {
                        VStack(alignment:.leading,spacing:7) {
                            ForEach(schedule.warnings,id:\.self) { text in
                                EventTag(symbol:"clock.badge.exclamationmark",label:text)
                            }
                            if let start=schedule.suggestedDeparture {
                                Button("改为 "+TripClock.label(start)+" 出发") {
                                    store.edit { $0.settings.start=nil }
                                }.buttonStyle(CapsuleAction(selected:true,height:29)).disabled(store.pending)
                            }
                        }.padding(.bottom,15)
                    }
                    VStack(alignment:.leading,spacing:0) {
                        ForEach(schedule.visits) { visit in
                            if plan.active.indices.contains(visit.id) {
                                TimelineVisit(store:store,scene:scene,plan:plan,
                                              visit:visit,base:plan.active[visit.id],group:group).id("stop-\(visit.number)-\(visit.id)")
                            }
                        }
                    }.daylightRail(schedule.visits,horizontal:false)
                }.padding(.horizontal,6).padding(.trailing,6).padding(.bottom,12)
            }
            .scrollBounceBehavior(.basedOnSize)
            .onScrollGeometryChange(for:Bool.self) { p in
                p.contentOffset.y+p.contentInsets.top<=1
            } action:{ _,value in atTop=value }
            .onAppear { atTop=true }
            .onChange(of:scene.selected) { _,number in
                if let number,let visit=schedule.visits.first(where:{ $0.number==number }) {
                    withAnimation(WorkspaceMotion.selection(reduced)) {
                        proxy.scrollTo("stop-\(number)-\(visit.id)",anchor:.center)
                    }
                }
            }
            .onChange(of:plan.applied) { _,applied in
                if applied != nil { proxy.scrollTo("schedule",anchor:.top) }
            }
        }
    }
}

struct TimelineVisit:View {
    @ObservedObject var store:PlanLibrary
    @ObservedObject var scene:MapScene
    let plan:SavedPlan
    let visit:TripSchedule.Visit
    let base:Int
    let group:Namespace.ID
    var horizontal=false
    var compact=false
    @State private var timePanel=false
    @State private var lengthPanel=false
    private var locked:Bool { plan.settings.locks.contains(base) }
    private var chosen:Bool { visit.number==scene.selected }
    private var first:Bool { visit.id==0 }
    private var clock:Int? { first ? plan.settings.start : plan.settings.anchors[base] }
    private func anchor(_ value:Int?) {
        store.edit {
            if first { $0.settings.start=value }
            else { $0.settings.anchors[base]=value }
        }
    }
    private func setLength(_ value:Int) {
        guard !locked else { return }
        store.edit {
            $0.settings.stays[base]=value
            if $0.applied != nil { $0.applied=nil }
        }
    }
    private var length:Binding<Int> {
        Binding(get:{ visit.stay },set:setLength)
    }
    private var stayTitle:String {
        visit.stay==0 ? "途经" : "停留 "+MapScene.duration(visit.stay)
    }
    private var time:some View {
            Button { timePanel.toggle() } label: {
                Text(visit.arrivalLabel).font(.system(size:horizontal ? 21 : 17,weight:.medium)).monospacedDigit()
                    .foregroundStyle(Color.clockInk).multilineTextAlignment(.trailing)
                    .minimumScaleFactor(0.86)
                    .frame(width:horizontal ? nil : 60,alignment:horizontal ? .leading : .trailing).frame(minHeight:28).contentShape(Rectangle())
            }.buttonStyle(.plain).help(first ? "调整出发时间" : "设定到达时间")
                .accessibilityLabel(visit.name+(visit.estimatedArrival ? "预计到达时间 " : "到达时间 ")+TripClock.label(visit.start))
                .disabled(store.pending)
                .popover(isPresented:$timePanel) {
                    VStack(alignment:.leading,spacing:13) {
                        Text(visit.name).font(.system(size:15,weight:.medium))
                        HStack {
                            Text(first ? "出发" : "希望到达")
                            Spacer()
                            ClockInput(title:"时间",value:clock ?? visit.target ?? visit.start ?? 540) { anchor($0) }
                        }
                        if let sunset=visit.sunset {
                            EventTag(symbol:"sunset.fill",label:"预计日落 "+TripClock.label(sunset))
                        }
                        HStack {
                            Button("自动安排") { anchor(nil);timePanel=false }.disabled(clock==nil)
                            Spacer()
                            Button("完成") { timePanel=false }.keyboardShortcut(.defaultAction)
                        }
                    }.padding(17).frame(width:238)
                }
                .modifier(TripTransition(key:"hour-\(visit.id)",group:group))
    }
    private var title:some View {
                HStack(alignment:.top,spacing:5) {
                    Button {
                        if horizontal { store.layout.orient(true) }
                        scene.focus(visit.number)
                    } label: {
                        Text(visit.name).font(.system(size:horizontal ? 18 : 17,weight:.medium))
                            .multilineTextAlignment(.leading).fixedSize(horizontal:false,vertical:true)
                            .foregroundStyle(chosen ? Color.focusInk : .white)
                            .frame(minHeight:28).contentShape(Rectangle())
                    }.buttonStyle(.plain).modifier(TripTransition(key:"title-\(visit.id)",group:group)).help("在地图上查看"+visit.name)
                    Spacer(minLength:0)
                    IconButton(locked ? "解锁停留时长" : "锁定停留时长",locked ? "lock.fill" : "lock.open",
                               dimension:28,size:14,filled:locked) {
                        store.edit {
                            if locked { $0.settings.locks.remove(base) }
                            else { $0.settings.locks.insert(base) }
                        }
                    }.disabled(store.pending).modifier(TripSupplement())
                }
    }
    private var duration:some View {
                HStack(spacing:10) {
                    if locked {
                        Text(stayTitle).foregroundStyle(Color.readingInk)
                            .font(.system(size:13.5)).monospacedDigit().frame(minHeight:22)
                    } else {
                    Button { lengthPanel.toggle() } label: {
                        Text(stayTitle).foregroundStyle(Color.readingInk)
                            .font(.system(size:13.5)).monospacedDigit().frame(minHeight:22)
                    }.buttonStyle(.plain).disabled(store.pending)
                        .help("调整停留时长").popover(isPresented:$lengthPanel) {
                            VStack(alignment:.leading,spacing:8) {
                                Text(stayTitle).monospacedDigit()
                                Slider(value:Binding(get:{ Double(visit.stay) },set:{ setLength(Int($0)) }),
                                       in:0...360,step:5).accessibilityLabel("停留分钟")
                            }.frame(width:228).padding(16)
                        }
                        Stepper("调整"+visit.name+"停留时长",value:length,in:0...360,step:5)
                            .labelsHidden().controlSize(.small).disabled(store.pending)
                    }
                }
    }
    private var dot:some View {
        Circle().fill(Color.graphite.opacity(0.55))
            .overlay { Circle().strokeBorder(chosen ? Color.focusInk : Color.white.opacity(0.96),lineWidth:2.6) }
            .frame(width:17,height:17)
            .anchorPreference(key:RailNodes.self,value:.bounds) { [visit.id:$0] }
            .modifier(TripTransition(key:"node-\(visit.id)",group:group))
    }
    var body:some View {
        if horizontal { across }
        else { down }
    }
    private var across:some View {
        VStack(alignment:.leading,spacing:compact ? 3 : 8) {
            HStack(alignment:.firstTextBaseline,spacing:8) {
                time
                Spacer(minLength:0)
                Group {
                    if let reserve=visit.reserve,let total=visit.travelMinutes {
                        Text((visit.road==nil ? "预留 " : "约 ")+MapScene.duration(total))
                            .foregroundStyle(Color.disclosureInk).font(.system(size:12.5))
                            .help(reserve.title+"。"+reserve.explanation)
                    } else if let leg=visit.leg,let road=visit.road {
                        Label(MapScene.duration(visit.travelMinutes ?? road.minutes),systemImage:leg.symbol)
                            .font(.system(size:12.5)).foregroundStyle(Color.transferInk)
                            .help(leg.title+" "+MapScene.distance(road.distance)+(visit.buffer>0 ? "，含上下车 \(visit.buffer) 分钟" : ""))
                    } else if let end=visit.end,end != visit.start {
                        Text(TripClock.label(end)).monospacedDigit().foregroundStyle(Color.clockInk)
                            .font(.system(size:14)).accessibilityLabel("结束 "+TripClock.label(end))
                    }
                }.lineLimit(1).minimumScaleFactor(0.86).modifier(TripSupplement())
            }.frame(height:30,alignment:.center)
                .padding(.trailing,visit.leg==nil ? 10 : 22)
            dot
            VStack(alignment:.leading,spacing:compact ? 4 : 8) {
                title
                VStack(alignment:.leading,spacing:compact ? 4 : 8) {
                    duration
                    VisitSignals(visit:visit)
                    if !compact && store.layout.showingStops {
                        let selected=plan.selected(base)
                        if !selected.isEmpty {
                            Text(selected.map(\.label).joined(separator:"、")).lineLimit(2)
                                .font(.system(size:13.5)).lineSpacing(3).foregroundStyle(Color.quiet)
                        }
                    }
                    ForEach(visit.breaks) { PauseLine(segment:$0) }
                    ForEach(visit.afterTravel) { PauseLine(segment:$0) }
                }.modifier(TripSupplement())
            }.padding(.trailing,19)
        }
    }
    private var down:some View {
        HStack(alignment:.top,spacing:13) {
            time
            dot.padding(.top,6)
            VStack(alignment:.leading,spacing:6) {
                title
                VStack(alignment:.leading,spacing:6) {
                    duration
                    VisitSignals(visit:visit)
                    if let key=visit.leg {
                        Line().padding(.top,4)
                        ForEach(visit.breaks) { PauseLine(segment:$0) }
                        LegView(scene:scene,visit:visit,compact:true).id(key)
                        ForEach(visit.afterTravel) { PauseLine(segment:$0) }
                        Line()
                    }
                }.modifier(TripSupplement())
            }.padding(.bottom,visit.leg==nil ? 3 : 11)
        }.fixedSize(horizontal:false,vertical:true)
    }
}
