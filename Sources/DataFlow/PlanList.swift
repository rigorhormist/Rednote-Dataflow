import SwiftUI

/// Saved schedules can be browsed even when the search has been deleted or
/// maps are offline. Only opening a plan starts its scene.
struct PlanList:View {
    @ObservedObject var store:PlanLibrary
    @FocusState private var searching:Bool
    @EnvironmentObject private var ws:Workspace

    var body:some View {
        let items=store.visiblePlans
        VStack(alignment:.leading,spacing:0) {
            HStack(spacing:14) {
                Text("我的规划").font(.system(size:24,weight:.medium)).accessibilityAddTraits(.isHeader)
                Text("\(items.count)").font(.system(size:17)).monospacedDigit()
                    .foregroundStyle(Color.quiet).accessibilityLabel("共 \(items.count) 个规划")
                Spacer(minLength:12)
                if store.rows.count>1 {
                    Button { ws.combining=store.selection() } label:{
                        Label("合并行程",systemImage:"calendar.badge.plus")
                    }.buttonStyle(CapsuleAction(selected:true,height:35))
                        .accessibilityIdentifier("plans.combine")
                }
                search
                Menu {
                    Picker("排序",selection:$store.order) {
                        ForEach(PlanLibrary.Order.allCases,id:\.self) { option in
                            Text(option.rawValue).tag(option)
                        }
                    }.pickerStyle(.inline)
                } label: {
                    HStack(spacing:7) {
                        Image(systemName:"arrow.up.arrow.down").font(.system(size:13))
                        Text(store.order.rawValue).font(.system(size:14))
                    }.frame(minHeight:34).contentShape(Rectangle())
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .help("排列规划").accessibilityLabel("排列规划").accessibilityValue(store.order.rawValue)
                    .accessibilityIdentifier("plans.sort")
            }.padding(.horizontal,16).padding(.top,12).padding(.bottom,20)
            if let error=store.storageError {
                EventTag(symbol:"exclamationmark.triangle",label:error).padding(.horizontal,16).padding(.bottom,12)
            }
            Line()
            if items.isEmpty {
                VStack(spacing:15) {
                    Text("没有匹配的规划").font(.system(size:18,weight:.medium))
                    Button("清除搜索") { store.query="";searching=true }.buttonStyle(CapsuleAction())
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing:0) {
                            ForEach(items) { plan in
                                PlanListRow(store:store,plan:plan).id(plan.id)
                            }
                        }.padding(.bottom,24)
                    }
                    .onAppear {
                        if let id=store.trip?.days.first ?? store.archive.selected,items.contains(where:{ $0.id==id }) {
                            proxy.scrollTo(id)
                        }
                    }
                    .onChange(of:store.query) { if let first=store.visiblePlans.first { proxy.scrollTo(first.id,anchor:.top) } }
                    .onChange(of:store.order) { if let first=store.visiblePlans.first { proxy.scrollTo(first.id,anchor:.top) } }
                }
            }
        }
        .frame(maxWidth:1040,maxHeight:.infinity,alignment:.topLeading)
        .frame(maxWidth:.infinity,alignment:.top)
        .ground(.notes)
        .accessibilityIdentifier("plans.list")
    }

    private var search:some View {
        HStack(spacing:8) {
            Button { searching=true } label: {
                Image(systemName:"magnifyingglass").frame(width:22,height:30)
            }.buttonStyle(.plain).foregroundStyle(Color.disclosureInk)
                .keyboardShortcut("f",modifiers:.command).accessibilityLabel("查找规划")
            TextField("查找行程或地点",text:$store.query).textFieldStyle(.plain)
                .focused($searching).accessibilityIdentifier("plans.search")
                .onSubmit {
                    if let first=store.visiblePlans.first { store.openRow(first.id) }
                }
                .onExitCommand {
                    if store.query.isEmpty { searching=false }
                    else { store.query="" }
                }
            if !store.query.isEmpty {
                IconButton("清除搜索","xmark.circle.fill",dimension:26,size:14) { store.query="";searching=true }
            }
        }
        .font(.system(size:14))
        .padding(.horizontal,10).frame(width:226,height:36)
        .background(.white.opacity(0.07),in:Capsule())
        .overlay { Capsule().strokeBorder(searching ? Color.focusInk : .separatorLine,lineWidth:searching ? 1.5 : 1) }
    }
}

private struct PlanListRow:View {
    @ObservedObject var store:PlanLibrary
    let plan:SavedPlan
    @State private var hovered=false

    private var days:[SavedPlan] { store.archive.members(plan.id) }
    private var stops:[Insight.Row] { days.flatMap { day in day.active.map { day.stops[$0] } } }
    private var names:[String] { stops.map(\.label) }
    private var city:String { stops.first?.locality ?? "" }
    private var fullRoute:String { names.joined(separator:"、") }

    var body:some View {
        VStack(spacing:0) {
            HStack(spacing:12) {
                Button { store.openRow(plan.id) } label: { summary }
                    .buttonStyle(.plain).multilineTextAlignment(.leading)
                    .accessibilityLabel("打开规划，"+plan.title)
                    .accessibilityValue("\(plan.settings.day.formatted(.dateTime.year().month().day()))，\(city)，\(days.count) 天，\(stops.count) 站，\(fullRoute)")
                    .accessibilityIdentifier("plans.open.\(plan.id)")
                    .help(plan.title+"，"+fullRoute)
                SavedPlanMenu(store:store,plan:plan) {
                    Image(systemName:"ellipsis").font(.system(size:16,weight:.medium))
                        .frame(width:32,height:34).contentShape(Rectangle())
                }
            }.padding(.leading,16).padding(.trailing,8)
                .background(.white.opacity(hovered ? 0.055 : 0),in:RoundedRectangle(cornerRadius:14))
                .onHover { hovered=$0 }
            Line()
        }
    }

    private var summary:some View {
        HStack(spacing:24) {
            VStack(alignment:.leading,spacing:6) {
                Text(plan.settings.day,format:.dateTime.month(.abbreviated).day())
                    .font(.system(size:17,weight:.medium)).foregroundStyle(Color.clockInk)
                if days.count>1,let last=days.last {
                    Text("至 \(last.settings.day,format:.dateTime.month(.abbreviated).day())")
                        .font(.system(size:13)).foregroundStyle(Color.quiet)
                } else {
                    Text(plan.settings.day,format:.dateTime.year().weekday(.abbreviated))
                        .font(.system(size:13)).foregroundStyle(Color.quiet)
                }
            }.frame(width:96,alignment:.leading)
            VStack(alignment:.leading,spacing:9) {
                HStack(spacing:8) {
                    Text(plan.title).font(.system(size:18,weight:.medium))
                        .foregroundStyle(hovered ? Color.focusInk : Color.white)
                        .lineLimit(1).truncationMode(.middle)
                    if days.allSatisfy({ $0.applied != nil }) {
                        Image(systemName:"calendar.badge.checkmark").font(.system(size:14))
                            .foregroundStyle(Color.transferInk).accessibilityLabel("已应用时间表")
                    }
                }
                path
            }.frame(maxWidth:.infinity,alignment:.leading)
            VStack(alignment:.trailing,spacing:7) {
                Text(city).lineLimit(1).font(.system(size:15)).foregroundStyle(Color.readingInk)
                Text(days.count>1 ? "\(days.count) 天  \(stops.count) 站" : "\(stops.count) 站")
                    .monospacedDigit().font(.system(size:13)).foregroundStyle(Color.quiet)
            }.frame(maxWidth:120,alignment:.trailing)
            Image(systemName:"chevron.right").font(.system(size:14,weight:.medium))
                .foregroundStyle(hovered ? Color.focusInk : Color.quiet)
        }.frame(maxWidth:.infinity,minHeight:94).contentShape(Rectangle())
    }

    @ViewBuilder private var path:some View {
        if days.count>1 {
            let labels=days.prefix(4).map { day in
                let name=DayLabel(day.title).name
                if !name.isEmpty,name != plan.title { return name }
                let selected=day.active.map { day.stops[$0].label }
                return selected.prefix(3).joined(separator:"、")
            }
            Text(labels.joined(separator:"   /   ")).lineLimit(1)
                .font(.system(size:14)).foregroundStyle(Color.readingInk)
        } else {
            singleDayPath
        }
    }
    private var singleDayPath:some View {
        let labels=names
        let loop=labels.first==labels.last
        let via=Array(labels.dropFirst().dropLast()).joined(separator:"、")
        return ViewThatFits(in:.horizontal) {
            HStack(spacing:8) {
                ForEach(labels.indices,id:\.self) { index in
                    if index>0 {
                        Image(systemName:"chevron.right").font(.system(size:10))
                            .foregroundStyle(Color.disclosureInk)
                    }
                    Text(labels[index])
                }
            }.fixedSize()
            HStack(spacing:9) {
                Text(labels.first ?? "").lineLimit(1)
                Image(systemName:loop ? "arrow.uturn.backward" : "arrow.right").font(.system(size:12))
                Text(loop ? "经"+via : labels.last ?? "").lineLimit(1)
            }
        }.font(.system(size:14)).foregroundStyle(Color.readingInk)
    }
}

/// The same menu edits a row by ID from the list or the open itinerary.
struct SavedPlanMenu<Content:View>:View {
    @ObservedObject var store:PlanLibrary
    let plan:SavedPlan
    var quickSwitch=false
    @ViewBuilder var label:()->Content
    @State private var deleting=false
    @State private var renaming=false
    @State private var separating=false
    @State private var newTitle=""
    private var title:String { newTitle.trimmingCharacters(in:.whitespacesAndNewlines) }
    private var name:String { store.archive.trip(plan.id)?.title ?? plan.title }

    var body:some View {
        Menu {
            if quickSwitch {
                Button("全部规划") { store.showList() }
                Divider()
                ForEach(store.rows) { saved in
                    Button { store.openRow(saved.id) } label: {
                        Label(saved.title,systemImage:saved.id==(store.trip?.days.first ?? plan.id) ? "checkmark" : "map")
                    }
                }
                Divider()
            }
            Button("重命名…") { newTitle=name;renaming=true }
            if store.archive.trip(plan.id) != nil {
                Button("拆为单日…") { separating=true }
            }
            Button("删除规划…",role:.destructive) { deleting=true }
        } label: { label() }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .disabled(store.pending)
        .help(quickSwitch ? "切换或管理「\(name)」" : "管理「\(name)」")
        .accessibilityLabel(quickSwitch ? "切换规划" : "管理规划").accessibilityValue(name)
        .alert("拆分「\(name)」？",isPresented:$separating) {
            Button("取消",role:.cancel) {}
            Button("拆为单日") { store.separate(plan.id) }
        } message:{ Text("每天的行程与时间表会保留，跨天住宿设置会移除。") }
        .alert("删除「\(name)」？",isPresented:$deleting) {
            Button("取消",role:.cancel) {}
            Button("删除",role:.destructive) { store.remove(plan.id) }
        } message:{ Text(store.archive.trip(plan.id)==nil ? "已存的行程和时间表将一起删除。" : "这份规划中所有日期的行程和时间表将一起删除。") }
        .alert("重命名规划",isPresented:$renaming) {
            TextField("名称",text:$newTitle)
            Button("取消",role:.cancel) {}
            Button("保存") { store.renamePlan(plan.id,to:title) }.disabled(title.isEmpty)
        }
    }
}
