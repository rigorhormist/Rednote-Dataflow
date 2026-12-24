import SwiftUI

struct PlanningPage:View {
    @ObservedObject var store:PlanLibrary
    @EnvironmentObject private var ws:Workspace
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body:some View {
        Group {
            if store.listing && !store.archive.plans.isEmpty {
                PlanList(store:store)
                    .transition(reduced ? .opacity : .move(edge:.leading).combined(with:.opacity))
            } else if let plan=store.current,let scene=store.scene {
                PlanWorkspace(store:store,scene:scene,plan:plan)
                    .id(plan.id).accessibilityHidden(store.expanded)
                    .padding(.bottom,store.showing && !store.expanded ? 65 : 0)
                    .animation(WorkspaceMotion.selection(reduced),value:store.showing)
            } else {
                VStack(spacing:12) {
                    Hint(title:store.readOnly ? "无法打开规划" : "还没有规划",
                         detail:store.storageError ?? "选好行程后，点路书左下角的「存入规划」。",
                         symbol:"calendar.badge.plus")
                    if !store.readOnly {
                        if let scene=ws.currentMap,let trip=scene.itinerary {
                            Button("存入「\(trip.label)」") { ws.saveItinerary(scene) }
                                .buttonStyle(CapsuleAction(primary:true))
                        } else {
                            Button("搜索行程") { ws.focusSearch() }.buttonStyle(CapsuleAction(primary:true))
                        }
                    }
                }.frame(maxWidth:.infinity,maxHeight:.infinity).ground(.notes)
            }
        }.environment(\.locale,Locale(identifier:"zh_CN"))
            .animation(WorkspaceMotion.selection(reduced),value:store.listing)
    }
}

private struct PlanWorkspace:View {
    @ObservedObject var store:PlanLibrary
    @ObservedObject var scene:MapScene
    let plan:SavedPlan
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Namespace private var transit
    @State private var atTop=true
    @State private var filter=""
    @State private var filtering=false
    private var vertical:Bool { store.layout.vertical }
    private var motion:Animation { WorkspaceMotion.expand(reduced) }
    private var timelineTransition:AnyTransition {
        if reduced { return .opacity }
        return .asymmetric(insertion:.opacity.animation(.easeOut(duration:0.11)),
                           removal:.opacity.animation(.easeOut(duration:0.07)))
    }
    private func orient(_ show:Bool) {
        withAnimation(motion) {
            atTop=true
            store.layout.orient(show)
        }
    }
    private func stopHeight(_ size:CGSize)->CGFloat {
        let count=max(1,min(plan.stops.count,4,Int(size.width/196)))
        let depth=plan.stops.map { max(2,$0.details?.count ?? 0) }.max() ?? 1
        let ideal=CGFloat(61+31*depth)
        let available=size.height-(store.trip==nil ? 0 : 44)
        let maximum=max(91,min(312,available*(vertical ? 0.34 : 0.39),available-(vertical ? 318 : 356)))
        return plan.stops.count<=count ? min(ideal,maximum) : maximum
    }
    var body:some View {
        let schedule=TripSchedule(scene:scene,settings:plan.adjusted())
        GeometryReader { layout in
            let tight=layout.size.height<640
            VStack(spacing:0) {
                PlanHeading(store:store,plan:plan,schedule:schedule,filter:$filter,filtering:$filtering,
                            width:layout.size.width)
                    .padding(.bottom,tight ? 6 : 10)
                if store.trip != nil {
                    TripDays(store:store,plan:plan,width:layout.size.width)
                        .padding(.bottom,tight ? 5 : 10)
                }
                if let text=store.storageError {
                    EventTag(symbol:"exclamationmark.triangle",label:text).padding(.bottom,6)
                }
                Line()
                if store.layout.showingStops {
                    VStack(spacing:0) {
                        StopChoices(store:store,plan:plan,width:layout.size.width,height:stopHeight(layout.size),query:filter)
                            .ground(.top)
                        Line()
                    }.transition(reduced ? .opacity : .asymmetric(
                        insertion:.opacity.animation(.easeOut(duration:0.16).delay(0.21)),
                        removal:.opacity.animation(.easeOut(duration:0.065))))
                }
                GeometryReader { box in
                    let gutter:CGFloat=box.size.width<1000 ? 22 : 34
                    let left=max(366,box.size.width*0.445)
                    let hiddenStopsHeight=store.layout.showingStops && !vertical ? stopHeight(layout.size)+1 : 0
                    ZStack(alignment:.topLeading) {
                        VStack(alignment:.leading,spacing:tight ? 6 : 10) {
                            if vertical {
                                PlanTimeline(store:store,scene:scene,plan:plan,schedule:schedule,
                                             group:transit,atTop:$atTop)
                                    .transition(timelineTransition)
                            } else {
                                DayStrip(store:store,scene:scene,plan:plan,schedule:schedule,
                                         group:transit,showMap:{ orient(true) })
                                    .transition(timelineTransition)
                            }
                            if !store.showing {
                                PlanComposer(store:store,scene:scene,plan:plan,compact:vertical && left<415)
                                    .frame(maxWidth:vertical ? .infinity : min(735,box.size.width-36))
                                    .frame(maxWidth:.infinity)
                            }
                        }.frame(width:vertical ? left : box.size.width,height:box.size.height,alignment:.topLeading)
                            .ground(.notes)
                        // Let MapKit fit and draw at the post-collapse size.
                        // Moving this view never replaces its native map.
                        planMap
                            .frame(width:max(0,box.size.width-left-gutter),height:box.size.height+hiddenStopsHeight)
                            .offset(x:vertical || reduced ? left+gutter : box.size.width+95,y:-hiddenStopsHeight)
                            .opacity(reduced && !vertical ? 0 : 1)
                            .allowsHitTesting(vertical).accessibilityHidden(!vertical)
                            .animation(reduced ? nil : .timingCurve(0.18,0.71,0.23,1,duration:0.47).delay(0.055),value:vertical)
                    }
                }
                .clipped()
                .background(PlanScrollRegion(vertical:vertical,top:atTop,
                                             enabled:!store.showing && !store.layout.showingCalendar,change:orient))
                .padding(.vertical,tight ? 10 : 16)
            }
            .animation(motion,value:store.layout.vertical)
            .animation(WorkspaceMotion.close(reduced),value:store.layout.showingStops)
            .onChange(of:store.layout.showingStops) { _,shown in
                if !shown { filter="";filtering=false }
            }
            .overlayPreferenceValue(CalendarAnchor.self) { anchor in
                if store.layout.showingCalendar,let anchor {
                    PlanningCalendarOverlay(store:store,scene:scene,plan:plan,anchor:anchor)
                        .transition(.opacity)
                }
            }
            .animation(reduced ? nil : .easeOut(duration:0.16),value:store.layout.showingCalendar)
            .task(id:scene.id) { scene.start() }
        }
    }

    private var planMap:some View {
        VStack(spacing:8) {
            AtlasCanvas(scene:scene,interactive:true)
                .overlay(alignment:.bottomLeading) {
                    if let n=scene.selected { PinDetails(scene:scene,number:n).padding(10) }
                }
            JourneyControls(scene:scene,editing:true) { mode in
                store.edit { $0.settings.mode=mode }
            }.disabled(store.pending)
                .overlay {
                    HStack(spacing:5) {
                        Text(scene.summary).lineLimit(2).foregroundStyle(Color.quiet)
                        if scene.hasFailures && !store.pending {
                            Button("重试") { scene.retry() }.buttonStyle(.plain).foregroundStyle(Color.focusInk)
                                .disabled(scene.resolving || scene.routing)
                        }
                    }.font(.system(size:12.5)).padding(.leading,99).padding(.trailing,39)
                        .frame(maxWidth:.infinity)
                }
        }.ground(.right)
    }
}

private struct PlanHeading:View {
    @ObservedObject var store:PlanLibrary
    let plan:SavedPlan
    let schedule:TripSchedule
    @Binding var filter:String
    @Binding var filtering:Bool
    let width:CGFloat
    @FocusState private var searchFocus:Bool
    @State private var timePanel=false
    private var dayTitle:String {
        let formatter=DateFormatter()
        formatter.locale=Locale(identifier:"zh_CN")
        formatter.dateFormat=Calendar.current.isDate(plan.settings.day,equalTo:Date(),toGranularity:.year)
            ? "M月d日 EEE" : "yyyy年M月d日 EEE"
        return formatter.string(from:plan.settings.day)
    }
    var body:some View {
        HStack(spacing:width<1000 ? 8 : 15) {
            Button { store.showList() } label: {
                HStack(spacing:6) {
                    Image(systemName:"list.bullet").font(.system(size:16))
                    if width>=1000 { Text("全部规划").font(.system(size:14)) }
                }.frame(minWidth:30,minHeight:34).contentShape(Rectangle())
            }.buttonStyle(.plain).foregroundStyle(Color.disclosureInk).fixedSize()
                .disabled(store.pending).help("返回全部规划")
                .accessibilityLabel("全部规划").accessibilityIdentifier("plan.list")
            SavedPlanMenu(store:store,plan:plan,quickSwitch:true) {
                HStack(spacing:8) {
                    Text(store.trip?.title ?? plan.title).font(.system(size:width<1000 ? 18 : 22,weight:.medium))
                        .lineLimit(1).frame(maxWidth:max(110,width*0.3-(width<1000 ? 72 : 110)))
                    Image(systemName:"chevron.down").font(.system(size:13)).foregroundStyle(Color.quiet)
                }
            }
            Button { store.layout.showingStops.toggle() } label: {
                HStack(spacing:6) {
                    Text("具体地点")
                    Text("\(plan.active.reduce(0){ $0+plan.selected($1).count })")
                        .monospacedDigit().foregroundStyle(Color.quiet)
                    Image(systemName:store.layout.showingStops ? "chevron.up" : "chevron.down").font(.system(size:10))
                }.font(.system(size:13.5)).frame(height:32).contentShape(Rectangle())
            }.buttonStyle(.plain).foregroundStyle(Color.disclosureInk).fixedSize()
                .help(store.layout.showingStops ? "收起所有具体地点" : "展开所有具体地点")
                .accessibilityIdentifier("plan.toggleStops")
                .accessibilityValue(store.layout.showingStops ? "已展开" : "已收起")
                .disabled(store.pending)
            if store.layout.showingStops {
                if filtering {
                    TextField("筛选地点",text:$filter).textFieldStyle(.roundedBorder)
                        .frame(width:width<1000 ? 97 : 153).focused($searchFocus)
                        .onAppear { searchFocus=true }
                        .onExitCommand { filter="";filtering=false }
                }
                IconButton(filtering ? "关闭筛选" : "筛选地点",filtering ? "xmark" : "magnifyingglass",dimension:26,size:13) {
                    filter="";filtering.toggle()
                }
            }
            Spacer(minLength:0)
            if !filtering || width>=1000 {
            Button { store.layout.showingCalendar.toggle() } label: {
                HStack(spacing:8) {
                    Image(systemName:"calendar")
                    Text(dayTitle)
                    Image(systemName:"chevron.down").font(.system(size:10,weight:.medium))
                        .rotationEffect(.degrees(store.layout.showingCalendar ? 180 : 0))
                        .foregroundStyle(Color.disclosureInk)
                }.font(.system(size:14,weight:.medium)).padding(.horizontal,15).frame(height:36)
                    .contentShape(Capsule())
            }.buttonStyle(.plain).help("出行日期").fixedSize().disabled(store.pending)
                .glassEffect(.regular.interactive(),in:.capsule)
                .anchorPreference(key:CalendarAnchor.self,value:.bounds) { $0 }
                .accessibilityLabel("出行日期").accessibilityValue(dayTitle)
                .accessibilityIdentifier("plan.calendar")
            }
            Button { timePanel.toggle() } label: {
                HStack(spacing:9) {
                    Text(schedule.range).monospacedDigit().font(.system(size:16,weight:.medium))
                        .foregroundStyle(Color.clockInk)
                    Image(systemName:"chevron.down").font(.system(size:11))
                }.frame(height:34).contentShape(Rectangle())
            }.buttonStyle(.plain).help("调整出发和结束时间").fixedSize().disabled(store.pending)
                .popover(isPresented:$timePanel) {
                    TripPreferences(store:store,plan:plan,schedule:schedule).padding(18)
                }
            IconButton(store.layout.vertical ? "横向时间轴" : "时间轴与地图",
                       store.layout.vertical ? "arrow.left.and.right" : "map",dimension:32,size:16) {
                store.layout.orient(!store.layout.vertical)
            }.keyboardShortcut("m",modifiers:[.command,.shift]).accessibilityIdentifier("plan.orient")
        }.frame(minHeight:36)
    }
}

struct ClockInput:View {
    let title:String
    let value:Int
    let change:(Int)->Void
    var body:some View {
        DatePicker(title,selection:Binding(get:{
            Calendar.current.date(bySettingHour:value/60%24,minute:value%60,second:0,of:Date()) ?? Date()
        },set:{ date in
            let fields=Calendar.current.dateComponents([.hour,.minute],from:date)
            change((fields.hour ?? 0)*60+(fields.minute ?? 0))
        }),displayedComponents:.hourAndMinute)
            .datePickerStyle(.stepperField).labelsHidden().fixedSize()
            .accessibilityLabel(title)
    }
}

private struct TripPreferences:View {
    @ObservedObject var store:PlanLibrary
    let plan:SavedPlan
    let schedule:TripSchedule
    var body:some View {
        VStack(alignment:.leading,spacing:15) {
            Text("时间偏好").font(.system(size:16,weight:.medium))
            HStack {
                Text("出发")
                Spacer()
                if plan.settings.start != nil {
                    Button("自动") { store.edit { $0.settings.start=nil } }
                        .buttonStyle(.plain).foregroundStyle(Color.focusInk).help("按行程倒推出发时间")
                }
                ClockInput(title:"出发",value:schedule.start ?? 540) { t in store.edit { $0.settings.start=t } }
            }
            HStack {
                Toggle("期望结束",isOn:Binding(get:{ schedule.requestedFinish != nil },set:{ on in
                    store.edit {
                        $0.settings.finish=on ? min(1439,schedule.end ?? 1080) : nil
                        $0.settings.ignoreFinish = !on
                    }
                }))
                Spacer()
                if let finish=schedule.requestedFinish {
                    ClockInput(title:"期望结束",value:finish) { t in store.edit { $0.settings.finish=t } }
                }
            }
            Toggle("预留用餐时间",isOn:Binding(get:{ plan.settings.mealBreaks },
                   set:{ on in store.edit { $0.settings.mealBreaks=on } }))
            Text("优先保留体验，必要时适当延后结束。").font(.system(size:12.5)).foregroundStyle(Color.quiet)
        }.frame(width:265).font(.system(size:14))
    }
}
