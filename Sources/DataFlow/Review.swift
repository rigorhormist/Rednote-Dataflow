#if DEBUG
import SwiftUI
import ScreenCaptureKit

/// Enabled exclusively in the separately identified local visual test target.
/// Renders the current results without issuing, saving or removing any searches.
@MainActor
enum VisualReview {
    private(set) static var pointer:CGPoint?

    static func run(_ ws:Workspace) async {
        guard Bundle.main.bundleIdentifier == "studio.dataflow.review",
              let folder=ProcessInfo.processInfo.environment["DATAFLOW_REVIEW_FOLDER"] else { return }
        do {
            guard ws.ready, !ws.busy, let current=ws.result else {
                throw FlowError(ws.startupFailure ?? "请先完成一次搜索，再检查布局。")
            }
            try await Task.sleep(for:.milliseconds(550))
            guard let window=NSApp.windows.first(where:{ $0.isVisible && $0.contentView != nil && $0.frame.width >= 855 }) else {
                throw FlowError("没有可供检查的主窗口。")
            }
            let root=URL(fileURLWithPath:folder,isDirectory:true)
            try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
            func resize(_ w:CGFloat,_ h:CGFloat) {
                let visible=window.screen?.visibleFrame ?? NSRect(x:0,y:0,width:w,height:h)
                window.setFrame(NSRect(x:visible.midX-w/2,y:visible.midY-h/2,width:w,height:h),
                                display:true,animate:false)
            }
            func capture(_ name:String,_ delay:Int=850) async throws {
                if let only=ProcessInfo.processInfo.environment["DATAFLOW_RECAPTURE"] {
                    if !only.split(separator:",").contains(Substring(name)) {
                        try await Task.sleep(for:.milliseconds(350))
                        return
                    }
                }
                if ProcessInfo.processInfo.environment["DATAFLOW_REVIEW_TRIP"] != nil ||
                    ProcessInfo.processInfo.environment["DATAFLOW_RECAPTURE"] != nil {
                    // ScreenCaptureKit can read an occluded window, but MapKit
                    // suspends its Metal layer when the window is on another Space.
                    window.level = .floating
                    window.orderFrontRegardless()
                }
                try await Task.sleep(for:.milliseconds(delay))
                if !name.hasPrefix("tool-"),name != "motion",name != "review-bar",let scene=ws.page == .planning ? ws.plans.scene : ws.currentMap,
                   ws.page != .planning || (ws.plans.layout.vertical && !ws.plans.expanded),
                   ws.page == .planning || ws.page == .search,ws.detail==nil,!ws.collapsed,!scene.places.isEmpty {
                    let interactive=ws.expanded || ws.page == .planning
                    let start=ContinuousClock.now
                    let budget:Duration=ProcessInfo.processInfo.environment["DATAFLOW_REVIEW_TRIP"] != nil ? .seconds(2) : .seconds(10)
                    while scene.renderedFrame[interactive] != scene.cameraRevision && start.duration(to:.now) < budget {
                        try await Task.sleep(for:.milliseconds(120))
                    }
                    let done=scene.renderedFrame[interactive]==scene.cameraRevision
                    if !done { print("Map completion callback pending for",name) }
                    try await Task.sleep(for:.milliseconds(380))
                }
                if ProcessInfo.processInfo.environment["DATAFLOW_REVIEW_CONTENT"]=="1" ||
                   ProcessInfo.processInfo.environment["DATAFLOW_REVIEW_WORKSPACE"]=="1" {
                    try ToolAnchorView.check(in:window,tool:ws.tool)
                }
                print("Visible",name,window.occlusionState.contains(.visible),window.isKeyWindow,window.isOnActiveSpace)
                let own=try await SCShareableContent.currentProcess
                // The sheet window is composited with its parent by ScreenCaptureKit.
                let subject=(name=="merge-picker" || name.hasPrefix("accounts")) ? window.attachedSheet : window
                guard let subject,let target=own.windows.first(where:{ $0.windowID==subject.windowNumber }) else {
                    throw FlowError("未找到测试窗口。")
                }
                let filter=SCContentFilter(desktopIndependentWindow:target)
                let config=SCStreamConfiguration()
                config.showsCursor=false
                config.width=Int(window.frame.width)
                config.height=Int(window.frame.height)
                config.ignoreShadowsSingleWindow=true
                config.ignoreGlobalClipSingleWindow=true
                let image:CGImage
                do { image=try await SCScreenshotManager.captureImage(contentFilter:filter,configuration:config) }
                catch {
                    try await Task.sleep(for:.milliseconds(450))
                    image=try await SCScreenshotManager.captureImage(contentFilter:filter,configuration:config)
                }
                guard let png=NSBitmapImageRep(cgImage:image).representation(using:.png,properties:[:]) else {
                    throw FlowError("无法保存预览。")
                }
                try png.write(to:root.appending(path:name+".png"),options:.atomic)
                print("\(name) \(image.width) × \(image.height)")
            }
            if ProcessInfo.processInfo.environment["DATAFLOW_REVIEW_WORKSPACE"]=="1" {
                // The review service supplies only synthetic records. No maps,
                // account access, searches or saved plans are needed here.
                window.ignoresMouseEvents=true
                // The review app's preferences may outlive its temporary HOME.
                UserDefaults.standard.set(true,forKey:"workspace.sidebar")
                UserDefaults.standard.set(Double(WorkbenchMetrics.defaultWidth),forKey:"workspace.record.width")
                ws.placement = .right
                resize(1350,850)
                ws.newSearch()
                try await capture("start")
                ws.panel = .account
                try await capture("accounts")
                ws.account=Account(logged:false,name:"",state:.saved)
                ws.codex=CodexStatus(available:true,logged:true,embedded:true,method:"chatgpt",personal:false)
                try await capture("accounts-saved",550)
                ws.account=Account(logged:true,name:"山野散步",state:.checked)
                ws.settings.mode="keyword"
                try await capture("accounts-connected",550)
                ws.settings.mode="codex"
                ws.panel=nil
                try await Task.sleep(for:.milliseconds(350))
                await ws.refreshAccounts()
                ws.query="每天通勤戴耳机超过两小时，粗镜腿和耳挂会不会相互挤压？\n把地铁和办公室分开比较，列出有半年使用经历的作者和反例。"
                try await capture("multiline")
                ws.query=""
                ws.showTool(.settings)
                try await capture("settings")
                ws.showTool(.more)
                try await capture("more")
                ws.back()
                try await Task.sleep(for:.milliseconds(350))
                let record=ProcessInfo.processInfo.environment["DATAFLOW_REVIEW_RECORD"]=="1"
                let clip=ReviewRecording()
                if record {
                    try await clip.start(window:window,url:root.appending(path:"workspace.mp4"))
                    try await Task.sleep(for:.milliseconds(600))
                }
                try await ws.recall("past-1")
                try await ws.recall(current.id)
                try await Task.sleep(for:.milliseconds(300))
                window.makeFirstResponder(nil)
                try await capture("workspace",800)
                ws.showTool(.layout)
                try await capture("layout")
                ws.back()
                ws.setPage(.drafts)
                try await capture("drafts")
                ws.setPage(.planning)
                try await capture("planning")
                ws.setPage(.search)
                if record {
                    try await Task.sleep(for:.milliseconds(900))
                    try await clip.stop()
                }
                resize(1170,760)
                try await capture("standard")
                resize(855,660)
                try await capture("compact")
                ws.panel = .account
                try await capture("accounts-compact",850)
                // Drive the real SwiftUI action against the isolated review service.
                guard let sheet=window.attachedSheet else { throw FlowError("未找到账号面板。") }
                let point=NSPoint(x:sheet.frame.width-79,y:sheet.frame.height-90)
                for kind in [NSEvent.EventType.leftMouseDown,.leftMouseUp] {
                    if let event=NSEvent.mouseEvent(with:kind,location:point,modifierFlags:[],
                        timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:sheet.windowNumber,
                        context:nil,eventNumber:1,clickCount:1,pressure:1) { sheet.sendEvent(event) }
                }
                try await capture("accounts-scan",1200)
                ws.panel=nil
                try await Task.sleep(for:.milliseconds(350))
                resize(1586,992)
                try await capture("wide")
                UserDefaults.standard.set(false,forKey:"workspace.sidebar")
                try await capture("collapsed")
                UserDefaults.standard.removeObject(forKey:"workspace.sidebar")
                UserDefaults.standard.removeObject(forKey:"workspace.record.width")
                try "done".write(to:root.appending(path:".complete"),atomically:true,encoding:.utf8)
                NSApp.terminate(nil)
                return
            }
            if ProcessInfo.processInfo.environment["DATAFLOW_REVIEW_CONTENT"]=="1" {
                guard let scene=ws.currentMap,scene.routes.count>=2 else { throw FlowError("请指定含多条路线的搜索") }
                window.ignoresMouseEvents=true
                window.collectionBehavior=[.moveToActiveSpace,.fullScreenAuxiliary,.ignoresCycle]
                window.level = .floating
                window.orderFrontRegardless()
                ws.placement = .right
                scene.show(.route(0))
                resize(1440,940)
                try await Task.sleep(for:.milliseconds(500))
                let began=ContinuousClock.now
                while (scene.resolving || scene.routing) && began.duration(to:.now)<(.seconds(80)) {
                    try await Task.sleep(for:.milliseconds(150))
                }
                try await capture("route-wide",800)
                let clip=ReviewRecording()
                let record=ProcessInfo.processInfo.environment["DATAFLOW_REVIEW_RECORD"]=="1"
                if record {
                    try await clip.start(window:window,url:root.appending(path:"tools.mp4"))
                    try await Task.sleep(for:.milliseconds(420))
                }
                ws.showTool(.layout)
                try await capture("tool-layout",700)
                ws.showTool(.recent)
                try await capture("tool-records",850)
                ws.showTool(.settings)
                try await capture("tool-settings",850)
                ws.showTool(.more)
                try await capture("tool-more",680)
                ws.back()
                try await Task.sleep(for:.milliseconds(500))
                if record { try await clip.stop() }
                ws.expand()
                try await capture("route-expanded",1100)
                ws.back()
                resize(855,642)
                try await capture("route-narrow",780)
                ws.showTool(.settings)
                try await capture("tool-small",650)
                ws.showTool(.recent)
                try await capture("tool-history-small",650)
                ws.showTool(.layout)
                try await capture("tool-choice-small",650)
                ws.back()
                ws.placement = .top
                guard let report=current.windows.first(where:{ $0.kind=="options" }) else { throw FlowError("需要方案对比") }
                ws.job=SearchJob(id:"review",phase:"正在生成地图",count:current.items.count,
                                 request:current.request,extending:false,analyzing:false,preview:nil,keywords:[],
                                 selected:true,title:current.title,report:report)
                ws.preview=current.items
                ws.browsingWhileBusy=true
                try await capture("tool-in-progress",630)
                ws.placement = .right
                ws.preview=[]; ws.job=nil
                try "done".write(to:root.appending(path:".complete"),atomically:true,encoding:.utf8)
                NSApp.terminate(nil)
                return
            }
            if let original=ProcessInfo.processInfo.environment["DATAFLOW_REVIEW_MULTIDAY"] {
                guard let scene=ws.currentMap,scene.routes.count>=2 else { throw FlowError("请指定多日行程") }
                let copy=FileManager.default.temporaryDirectory.appending(path:UUID().uuidString)
                try FileManager.default.copyItem(at:URL(fileURLWithPath:original),to:copy)
                defer { try? FileManager.default.removeItem(at:copy) }
                let store=PlanLibrary(api:ws.api,file:copy)
                let count=store.rows.count
                ws.plans=store
                window.ignoresMouseEvents=true
                window.collectionBehavior=[.moveToActiveSpace,.fullScreenAuxiliary,.ignoresCycle]
                window.level = .floating
                window.orderFrontRegardless()
                ws.placement = .right
                resize(1440,940)
                func settled(_ map:MapScene?) async throws {
                    guard let map else { throw FlowError("缺少地图") }
                    map.start()
                    let began=ContinuousClock.now
                    while map.resolving || map.routing {
                        guard began.duration(to:.now)<(.seconds(150)) else { throw FlowError("地图查询超时") }
                        try await Task.sleep(for:.milliseconds(120))
                    }
                    print("Map",map.title,map.places.count,map.drawing.paths.count)
                }
                scene.show(.route(0))
                ws.expand()
                try await settled(scene)
                try await capture("route-merge")
                guard let key=ws.planKey(for:scene),let choice=store.selection(for:scene,source:key),
                      choice.chosen.count==2 else { throw FlowError("所选日期未正确归组") }
                print("Preselected",choice.title,choice.days.map(\.title))
                ws.combining=choice
                try await capture("merge-picker",1050)
                ws.combining=nil
                try await Task.sleep(for:.milliseconds(450))
                guard store.combine(choice),let night=store.night(after:0),!night.stay.isEmpty else {
                    throw FlowError(store.storageError ?? "未能合并并识别住宿地点")
                }
                print("Overnight",night.from,night.stay,night.to)
                ws.setPage(.planning,openPlan:true)
                try await settled(store.scene)
                try await capture("day-one")
                resize(855,670)
                store.switchDay(choice.chosen[1])
                try await settled(store.scene)
                try await capture("day-two")
                store.layout.orient(true)
                try await capture("day-map",1300)
                resize(1440,940)
                store.switchDay(choice.chosen[0])
                try await settled(store.scene)
                guard store.layout.vertical else { throw FlowError("切换日期丢失了地图状态") }
                let prior=try Data(contentsOf:copy)
                store.review()
                let began=ContinuousClock.now
                while store.reviewing {
                    guard began.duration(to:.now)<(.seconds(245)) else { throw FlowError("审查超时") }
                    try await Task.sleep(for:.milliseconds(160))
                }
                guard store.reviewPages.count==2,store.expanded,try Data(contentsOf:copy)==prior else {
                    throw FlowError(store.failure ?? "未能完成多日审查")
                }
                print("Review ready",store.reviewPages.map { $0.advice.visits.count },store.reviewPages.first?.advice.overnight ?? "")
                try await capture("whole-review")
                store.apply()
                guard store.days.allSatisfy({ $0.applied != nil }) else { throw FlowError("部分日期未应用") }
                try await capture("schedule")
                store.showList()
                try await capture("group-list")
                resize(855,640)
                try await capture("group-narrow")
                let reopened=PlanLibrary(api:ws.api,file:copy)
                reopened.openRow(choice.chosen[0])
                guard reopened.rows.count==count+1,reopened.days.map(\.id)==choice.chosen,
                      reopened.days.allSatisfy({ $0.applied != nil }) else { throw FlowError("重新打开未还原行程") }
                print("Reopened",reopened.rows.count,"plans",reopened.days.count,"days",reopened.days.map(\.title))
                try FileManager.default.removeItem(at:copy)
                try "done".write(to:root.appending(path:".complete"),atomically:true,encoding:.utf8)
                NSApp.terminate(nil)
                return
            }
            if let original=ProcessInfo.processInfo.environment["DATAFLOW_REVIEW_LIST"] {
                guard let scene=ws.currentMap,scene.routes.count>1 else { throw FlowError("需要多条路线") }
                let copy=FileManager.default.temporaryDirectory.appending(path:UUID().uuidString)
                try FileManager.default.copyItem(at:URL(fileURLWithPath:original),to:copy)
                defer { try? FileManager.default.removeItem(at:copy) }
                let store=PlanLibrary(api:ws.api,file:copy)
                let count=store.archive.plans.count
                ws.plans=store
                window.ignoresMouseEvents=true
                window.collectionBehavior=[.moveToActiveSpace,.fullScreenAuxiliary,.ignoresCycle]
                window.level = .floating
                window.orderFrontRegardless()
                ws.placement = .right
                resize(1440,940)
                func settleMap() async throws {
                    scene.start()
                    let began=ContinuousClock.now
                    while scene.resolving || scene.routing {
                        guard began.duration(to:.now) < .seconds(150) else { throw FlowError("地图查询超时") }
                        try await Task.sleep(for:.milliseconds(120))
                    }
                    print("Map",scene.title,scene.places.count,scene.drawing.paths.count)
                }
                try await settleMap()
                try await capture("preview")
                ws.expand()
                try await capture("route")
                resize(855,640)
                scene.show(.route(scene.routes.count-1))
                try await settleMap()
                try await capture("narrow")
                guard let last=scene.itinerary?.stops.last else { throw FlowError("没有末站") }
                scene.focus(last)
                try await capture("end",1000)
                scene.show(.route(0))
                try await settleMap()
                guard let key=ws.planKey(for:scene) else { throw FlowError("行程来源异常") }
                let existed=store.archive.plans.contains { $0.source==key }
                ws.saveItinerary(scene)
                guard ws.page == .planning,!store.listing,let selected=store.current,selected.source==key,
                      store.archive.plans.count==count+(existed ? 0 : 1) else { throw FlowError("没有存入规划") }
                store.layout.orient(true)
                store.layout.showingCalendar=true
                ws.setPage(.search)
                ws.expand()
                try await capture("already-saved")
                ws.saveItinerary(scene)
                guard ws.page == .planning,!store.listing,store.layout==PlanPresentation(),
                      store.current?.id==selected.id,store.archive.plans.count==count+(existed ? 0 : 1)
                    else { throw FlowError("重新打开规划未回到横向时间轴") }
                print("Reopened the same route from search with horizontal timeline and closed calendar")
                try await capture("opened")
                ws.back()
                guard store.listing,ws.page == .planning else { throw FlowError("无法返回列表") }
                try await capture("narrow-list")
                ws.setPage(.search)
                let reopened=PlanLibrary(api:ws.api,file:copy)
                ws.plans=reopened
                resize(1440,940)
                ws.setPage(.planning)
                guard reopened.listing,reopened.visiblePlans.count==store.archive.plans.count else {
                    throw FlowError("重新打开后列表内容与保存前不同")
                }
                try await capture("list")
                reopened.query=selected.stops[0].label
                try await capture("search")
                guard reopened.visiblePlans.contains(where:{ $0.id==selected.id }) else { throw FlowError("地点检索失败") }
                reopened.query=""
                reopened.select(selected.id)
                guard !reopened.listing,reopened.current?.id==selected.id else { throw FlowError("未能重新查看行程") }
                print("Saved and reopened",reopened.archive.plans.count,"plans")
                ws.back()
                try FileManager.default.removeItem(at:copy)
                try "done".write(to:root.appending(path:".complete"),atomically:true,encoding:.utf8)
                NSApp.terminate(nil)
                return
            }
            if ProcessInfo.processInfo.environment["DATAFLOW_REVIEW_PLACES"]=="1",
               ProcessInfo.processInfo.environment["DATAFLOW_REVIEW_TRIP"]==nil {
                guard let scene=ws.currentMap else { throw FlowError("需要带地图的搜索结果") }
                window.ignoresMouseEvents=true
                resize(1440,940)
                ws.placement = .right
                ws.expand()
                scene.start()
                let begin=ContinuousClock.now
                var last=""
                while scene.resolving || scene.routing {
                    let stage=scene.lookupStatus+" "+String(scene.places.count)
                    if stage != last {
                        print(stage,begin.duration(to:.now))
                        last=stage
                    }
                    guard begin.duration(to:.now) < .seconds(200) else { throw FlowError("地点核对超时") }
                    try await Task.sleep(for:.milliseconds(120))
                }
                print("Located",scene.places.count,"of",scene.all.count,"sections",scene.drawing.paths.count,
                      "of",scene.currentLegs.count,"verified",scene.verified.sorted(),begin.duration(to:.now))
                for n in scene.all {
                    print(n,scene.info.rows[n-1].label,scene.places[n]?.name ?? scene.locationStatus(n))
                }
                try await capture("matched",1300)
                if let n=scene.displayed.first(where:{ scene.verified.contains($0) && scene.places[$0]?.name != scene.info.rows[$0-1].label }) {
                    scene.focus(n)
                    try await capture("pin",1100)
                }
                if ProcessInfo.processInfo.environment["DATAFLOW_REVIEW_WORLD"]=="1" {
                    guard let city=scene.worldCenter else { throw FlowError("未找到城市范围") }
                    print("City",city.name,city.region,city.zone)
                    for index in scene.routes.indices {
                        scene.show(.all)
                        ws.focusSection=nil
                        try await Task.sleep(for:.milliseconds(640))
                        window.contentView?.layoutSubtreeIfNeeded()
                        if index==0 { try await capture("article") }
                        ws.expand(0)
                        try await Task.sleep(for:.milliseconds(380))
                        scene.show(.route(index))
                        while scene.resolving || scene.routing {
                            guard begin.duration(to:.now)<(.seconds(225)) else { throw FlowError("道路查询超时") }
                            try await Task.sleep(for:.milliseconds(200))
                        }
                        print("Reopened",scene.title,scene.summary,scene.drawing.paths.map { $0.line.pointCount })
                        if index==1 { resize(855,670);try await capture("world-narrow") }
                    }
                    print("Repeated all-analysis transitions completed",scene.routes.count)
                }
                try "done".write(to:root.appending(path:".complete"),atomically:true,encoding:.utf8)
                NSApp.terminate(nil)
                return
            }
            if let file=ProcessInfo.processInfo.environment["DATAFLOW_REVIEW_TRIP"] {
                window.ignoresMouseEvents=true
                window.collectionBehavior=[.moveToActiveSpace,.fullScreenAuxiliary,.ignoresCycle]
                window.level = .floating
                window.orderFrontRegardless()
                resize(1440,900)
                ws.placement = .right
                func settle(_ scene:MapScene) async throws {
                    scene.start()
                    let begun=ContinuousClock.now
                    while scene.resolving || scene.routing {
                        guard begun.duration(to:.now) < .seconds(65) else { throw FlowError("路线查询超时") }
                        try await Task.sleep(for:.milliseconds(120))
                    }
                    let schedule=TripSchedule(scene:scene)
                    print(scene.title,scene.summary,scene.displayed.map { scene.places[$0]?.name ?? "未定位" },
                          scene.drawing.paths.map { $0.line.pointCount },schedule.range,schedule.warnings)
                }
                let fixture=URL(fileURLWithPath:file)
                if ProcessInfo.processInfo.environment["DATAFLOW_REVIEW_SAVED"]=="1" {
                    // Use the same decoding and recomputation as a restart, but
                    // never let the review edit the original plan archive.
                    let scratch=FileManager.default.temporaryDirectory.appending(path:UUID().uuidString)
                    try FileManager.default.copyItem(at:fixture,to:scratch)
                    defer { try? FileManager.default.removeItem(at:scratch) }
                    let store=PlanLibrary(api:ws.api,file:scratch)
                    ws.plans=store
                    guard let plan=store.current,let saved=store.scene else { throw FlowError("没有已存的行程") }
                    ws.setPage(.planning,openPlan:true)
                    try await settle(saved)
                    let day=TripSchedule(scene:saved,settings:plan.adjusted())
                    print("Saved",day.range,day.warnings)
                    for v in day.visits {
                        print(v.name,v.timeRange,"stay",v.stay,"via",v.leg?.mode ?? "end",
                              "road",v.road?.minutes ?? 0,"boarding",v.buffer,"reserve",v.reserve?.minutes ?? 0,
                              "gap",v.road?.terminalGap ?? 0,"sunset",v.sunset ?? -1)
                    }
                    guard day.visits.count==plan.active.count,day.end != nil,
                          day.visits.allSatisfy({ $0.start != nil && $0.stay==plan.duration(plan.active[$0.id]) }) else {
                        throw FlowError("缺少到达时刻或停留时间变化")
                    }
                    try await capture("horizontal",1200)
                    resize(1512,1030)
                    store.layout.orient(true)
                    if plan.applied != nil { try await capture("table",1250) }
                    store.edit { $0.applied=nil }
                    try await capture("vertical",1100)
                    resize(855,670)
                    try await capture("compact",1050)
                    if let last=day.visits.last { saved.focus(last.number) }
                    try await capture("ending",1100)
                    saved.fit()
                    store.layout.orient(false)
                    try await capture("compact-horizontal",1050)
                    try FileManager.default.removeItem(at:scratch)
                    try "done".write(to:root.appending(path:".complete"),atomically:true,encoding:.utf8)
                    NSApp.terminate(nil)
                    return
                }
                guard let scene=ws.currentMap,scene.routes.count>1 else { throw FlowError("没有行程") }
                let replay=FileManager.default.fileExists(atPath:file)
                if let data=try? Data(contentsOf:fixture) {
                    ws.plans=PlanLibrary(api:ws.api,file:nil,reviewer:{ _,_ in
                        try await Task.sleep(for:.seconds(3))
                        return try JSONDecoder().decode(PlanSuggestion.self,from:data)
                    })
                } else if ProcessInfo.processInfo.environment["DATAFLOW_LIVE_REVIEW"] != "1" {
                    throw FlowError("缺少审查预览。")
                }
                ws.expand()
                try await settle(scene)
                try await capture("guide",1600)
                scene.show(.route(1))
                try await settle(scene)
                try await capture("second",1400)
                ws.back()
                try await capture("second-preview",900)
                ws.expand()
                resize(855,640)
                try await capture("compact-guide",1450)
                resize(1440,900)
                scene.show(.route(0))
                try await settle(scene)
                ws.saveItinerary(scene)
                let store=ws.plans
                guard let saved=store.scene,ws.page == .planning else { throw FlowError(store.storageError ?? "无法保存") }
                try await settle(saved)
                store.edit {
                    $0.preference="想多留半小时看海，不要错过日落。"
                    $0.settings.locks.insert(0)
                    if let point=$0.stops.first?.details?.last { $0.choose(point,at:0,on:false) }
                }
                try await capture("planning",1450)
                guard !store.layout.vertical && store.layout.showingStops else { throw FlowError("没有横向时间轴") }
                store.layout.showingCalendar=true
                try await capture("calendar",620)
                ws.back()
                guard !store.layout.showingCalendar,ws.page == .planning else { throw FlowError("无法关闭日历") }
                try await Task.sleep(for:.milliseconds(460))
                func scroll(_ direction:CGFloat) throws {
                    guard let target=PlanScrollRegion.Region.reviewTarget,target.reviewScroll(direction),
                          store.layout.vertical==(direction<0),store.layout.showingStops==(direction>0)
                        else { throw FlowError("时间轴未切换") }
                }
                try scroll(-52)
                try await capture("motion",172)
                try await capture("vertical",1300)
                try scroll(52)
                try await Task.sleep(for:.milliseconds(600))
                store.layout.showingStops=false
                try await capture("collapsed")
                store.layout.showingStops=true
                resize(855,640)
                try await capture("compact-plan",1200)
                store.layout.showingCalendar=true
                try await capture("compact-calendar",610)
                store.layout.showingCalendar=false
                try await Task.sleep(for:.milliseconds(460))
                try scroll(-43)
                try await capture("compact-vertical",1300)
                resize(1440,900)
                try await Task.sleep(for:.milliseconds(1750))
                store.review()
                try await capture("review-bar",900)
                while store.reviewing { try await Task.sleep(for:.milliseconds(150)) }
                guard let value=store.proposal,store.expanded,store.current?.applied==nil else {
                    throw FlowError(store.failure ?? "未自动展开审查建议")
                }
                if !FileManager.default.fileExists(atPath:file) {
                    try JSONEncoder().encode(value).write(to:fixture,options:.atomic)
                }
                let preview=TripSchedule(scene:saved,settings:store.current?.adjusted(for:value))
                print("Preview",preview.range,preview.visits.map { [$0.start ?? -1,$0.end ?? -1] })
                try await capture("review-full",900)
                store.togglePreview()
                try await capture("review-folded",850)
                store.togglePreview()
                try await Task.sleep(for:.milliseconds(650))
                store.apply()
                let confirmed=TripSchedule(scene:saved,settings:store.current?.adjusted())
                guard store.current?.applied==value && !store.showing else { throw FlowError("未应用审查建议") }
                guard preview.visits.map(\.start)==confirmed.visits.map(\.start),
                      preview.visits.map(\.end)==confirmed.visits.map(\.end) else { throw FlowError("时间不一致") }
                try await capture("applied",1150)
                resize(855,640)
                try await capture("compact-applied",1150)
                store.undo()
                guard store.current?.applied==nil else { throw FlowError("未撤销建议") }
                if replay,let movie=ProcessInfo.processInfo.environment["DATAFLOW_TRIP_MOVIE"] {
                    resize(1440,900)
                    store.layout.orient(false)
                    try await Task.sleep(for:.seconds(1))
                    let recording=ReviewRecording()
                    try await recording.start(window:window,url:URL(fileURLWithPath:movie))
                    try await Task.sleep(for:.milliseconds(1350))
                    store.layout.showingCalendar=true
                    try await Task.sleep(for:.milliseconds(1690))
                    store.layout.showingCalendar=false
                    try await Task.sleep(for:.milliseconds(2100))
                    try scroll(-56)
                    try await Task.sleep(for:.milliseconds(2050))
                    try scroll(56)
                    try await Task.sleep(for:.milliseconds(1400))
                    try scroll(-50)
                    try await Task.sleep(for:.milliseconds(1450))
                    store.review()
                    while store.reviewing { try await Task.sleep(for:.milliseconds(80)) }
                    guard store.expanded else { throw FlowError("审查没有完成") }
                    try await Task.sleep(for:.milliseconds(2400))
                    store.apply()
                    try await Task.sleep(for:.milliseconds(1900))
                    try await recording.stop()
                }
                if ProcessInfo.processInfo.environment["DATAFLOW_REVIEW_SKY"]=="1" {
                    // Compare lighting on the same real, unconstrained route.
                    resize(1440,900)
                    scene.show(.route(1))
                    try await settle(scene)
                    guard store.add(scene,key:"review-light"),let other=store.scene else {
                        throw FlowError("未能切换日照样例")
                    }
                    try await settle(other)
                    for (name,start) in [("dawn",395),("afternoon",840),("evening",1035)] {
                        store.edit { $0.settings.start=start }
                        let day=TripSchedule(scene:other,settings:store.current?.adjusted())
                        let samples=day.visits.map { visit in
                            Int(visit.daylight?.elevation(minute:visit.start ?? 0).rounded() ?? -100)
                        }
                        print("Sky",name,day.range,samples)
                        try await capture(name,850)
                    }
                }
                try "done".write(to:root.appending(path:".complete"),atomically:true,encoding:.utf8)
                NSApp.terminate(nil)
                return
            }
            if ProcessInfo.processInfo.environment["DATAFLOW_REVIEW_READING"] != nil {
                window.ignoresMouseEvents=true
                // An occluded window may have a complete SwiftUI hierarchy
                // but no MapKit Metal tiles submitted to the compositor.
                window.orderFrontRegardless()
                resize(1440,900)
                ws.placement = .right
                let covers=Array(current.items.prefix(10))
                let started=ContinuousClock.now
                ws.currentMap?.start()
                while started.duration(to:.now) < .seconds(38) {
                    let ready=await availableCovers(covers)==covers.count
                    if ready,ws.currentMap?.resolving != true,ws.currentMap?.routing != true { break }
                    try await Task.sleep(for:.milliseconds(200))
                }
                print("Assets ready",await availableCovers(covers),"of",covers.count,"covers",ws.currentMap?.places.count ?? 0,"pins")
                try await capture("desktop",2400)
                if let i=ws.sections.firstIndex(where:{ $0.kind=="plan" }) {
                    ws.focusSection=i
                    try await capture("itinerary")
                }
                ws.resultMode = .select(Set(current.items.prefix(3).map(\.id)))
                try await capture("selection")
                ws.resultMode = .browse
                ws.findInResults()
                ws.filter.text="水晶"
                try await capture("find")
                ws.back()
                ws.filter=NoteFilter()
                ws.expand()
                try await capture("expanded",1300)
                ws.back()
                if let available=current.items.first(where:{ $0.hasDetail && !$0.isVideo }) {
                    ws.show(available)
                    try await capture("reader",1500)
                    ws.back()
                }
                ws.placement = .left
                try await capture("left",1000)
                ws.placement = .top
                try await capture("top",1100)
                ws.placement = .right
                let tracking=ProcessInfo.processInfo.environment["DATAFLOW_REVIEW_GAZE"]=="1"
                let cursor=NSImageView(image:NSCursor.arrow.image)
                func pointTo(_ point:CGPoint) {
                    guard tracking,let content=window.contentView else { return }
                    // Simulate a window-local pointer in the QA app, never move the system cursor.
                    pointer=point
                    if cursor.superview==nil { content.addSubview(cursor) }
                    let hot=NSCursor.arrow.hotSpot
                    let p=content.convert(point,from:nil)
                    let size=NSCursor.arrow.image.size
                    cursor.frame=CGRect(x:p.x-hot.x,y:p.y-(content.isFlipped ? hot.y : size.height-hot.y),
                                        width:size.width,height:size.height)
                }
                ws.motionSample=0
                let phase=tracking ? "正在并行阅读  4 / 30" : "正在分析笔记"
                ws.job=SearchJob(id:"local-review",phase:phase,count:current.items.count,
                                 request:current.request,extending:false,analyzing:true,preview:nil,keywords:[])
                if tracking {
                    try await Task.sleep(for:.milliseconds(450))
                    pointTo(CGPoint(x:243,y:536))
                }
                ws.motionSample=0.46
                try await capture("progress",1150)
                pointTo(CGPoint(x:815,y:215))
                ws.motionSample=tracking ? 4.94 : 1.96
                try await capture("progress-next",460)
                if let path=ProcessInfo.processInfo.environment["DATAFLOW_REVIEW_MOTION"] {
                    // Step the two production canvases together for a repeatable
                    // recording of this window alone, independent of display FPS.
                    let dir=URL(fileURLWithPath:path,isDirectory:true)
                    try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
                    let own=try await SCShareableContent.currentProcess
                    if let target=own.windows.first(where:{ $0.windowID==window.windowNumber }) {
                        let filter=SCContentFilter(desktopIndependentWindow:target)
                        let config=SCStreamConfiguration()
                        config.showsCursor=false
                        config.width=Int(window.frame.width)
                        config.height=Int(window.frame.height)
                        config.ignoreShadowsSingleWindow=true
                        let frames=tracking ? Int(HaloTrack.period*30) : 168
                        for frame in 0..<frames {
                            let angle=Double(frame) * 2 * .pi / Double(frames)
                            pointTo(CGPoint(x:508-324*cos(angle),y:364+233*sin(2*angle)))
                            ws.motionSample=Double(frame)/30
                            try await Task.sleep(for:.milliseconds(37))
                            let snap=try await SCScreenshotManager.captureImage(contentFilter:filter,configuration:config)
                            let data=NSBitmapImageRep(cgImage:snap).representation(using:.png,properties:[:])
                            try data?.write(to:dir.appending(path:String(format:"%03d.png",frame)))
                        }
                    }
                }
                if tracking {
                    ws.browsingWhileBusy=true
                    // The floating control gets a new AppKit anchor. Let it lay
                    // out before sampling the pointer with the clock paused.
                    try await Task.sleep(for:.milliseconds(450))
                    pointTo(CGPoint(x:186,y:255))
                    ws.motionSample=8.12
                    try await capture("progress-mini",1100)
                    ws.browsingWhileBusy=false
                    resize(855,670)
                    try await Task.sleep(for:.milliseconds(450))
                    pointTo(CGPoint(x:454,y:389))
                    ws.motionSample=6.94
                    try await capture("progress-compact",950)
                    cursor.removeFromSuperview()
                    pointer=nil
                    try "done".write(to:root.appending(path:".complete"),atomically:true,encoding:.utf8)
                    NSApp.terminate(nil)
                    return
                }
                ws.job=nil
                ws.motionSample=nil
                ws.showTool(.settings)
                try await capture("settings")
                ws.back()
                resize(855,640)
                ws.placement = .left
                try await capture("compact-left",1200)
                ws.placement = .top
                try await capture("compact-top",1300)
                ws.placement = .right
                try await capture("compact",1200)
                ws.resultMode = .select(Set(ws.notes.map(\.id)))
                try await capture("compact-selected")
                ws.resultMode = .browse
                resize(1586,992)
                try await capture("reference",2100)
                if let file=ProcessInfo.processInfo.environment["DATAFLOW_REVIEW_VARIANTS"] {
                    // Render another analysis of the exact same selection.
                    let raw=try JSONSerialization.jsonObject(with:Data(contentsOf:URL(fileURLWithPath:file)))
                    if let data=raw as? [String:Any],let blocks=data["windows"] {
                        let sections=try JSONDecoder().decode([Insight].self,from:JSONSerialization.data(withJSONObject:blocks))
                        if let choice=sections.firstIndex(where:{ $0.kind=="options" }),
                           Set(sections.flatMap(\.sources)).isSubset(of:Set(ws.notes.map(\.id))) {
                            let sample=SearchResult(id:"review-options",title:current.title,stamp:current.stamp,
                                request:current.request,total:current.total,added:nil,partial:nil,calls:current.calls,
                                windows:sections,reviewed:current.reviewed,reading:nil,analysisIssue:nil,basedOn:nil,items:current.items)
                            ws.replaceReview(sample)
                            resize(1440,900)
                            try await Task.sleep(for:.milliseconds(450))
                            ws.focusSection=choice
                            try await capture("options",1800)
                            ws.expand(choice)
                            try await capture("options-wide",2800)
                        }
                    }
                }
                try "done".write(to:root.appending(path:".complete"),atomically:true,encoding:.utf8)
                NSApp.terminate(nil)
                return
            }
            if ProcessInfo.processInfo.environment["DATAFLOW_REVIEW_ANALYSIS"] != nil {
                // This is a non-interactive, disposable review window. Keep its size stable
                // while the installed copy remains usable.
                window.ignoresMouseEvents=true
                func waitForMap(_ scene:MapScene) async throws {
                    let t=ContinuousClock.now
                    scene.start()
                    while (scene.resolving || scene.routing) && t.duration(to:.now) < .seconds(30) {
                        try await Task.sleep(for:.milliseconds(100))
                    }
                    print("Map",scene.places.count,"of",scene.all.count,"located.",
                          scene.drawing.paths.count,"segments",scene.drawing.zones.count,"areas",
                          scene.segments.count,"roads",scene.summary)
                    for n in scene.all {
                        print(n,scene.info.rows[n-1].label,scene.places[n]?.name ?? "暂未定位")
                    }
                }
                let recapture=ProcessInfo.processInfo.environment["DATAFLOW_RECAPTURE"]
                let compactOnly=recapture == "compact-top"
                if compactOnly { resize(855,670) } else { resize(1440,900) }
                ws.placement = .right
                guard let scene=ws.currentMap else { throw FlowError("缺少地图数据。") }
                if compactOnly {
                    try await Task.sleep(for:.milliseconds(350))
                    ws.placement = .top
                    window.level = .floating
                    window.orderFrontRegardless()
                }
                try await waitForMap(scene)
                let coverStart=ContinuousClock.now
                let needsCovers=recapture==nil || compactOnly || recapture?.contains("desktop")==true
                let first=Array(current.items.prefix(needsCovers ? 8 : 0))
                while await availableCovers(first)<first.count && coverStart.duration(to:.now) < .seconds(38) {
                    try await Task.sleep(for:.milliseconds(260))
                }
                print("Initial covers",await availableCovers(first),first.count)
                if compactOnly {
                    try await capture("compact-top",2700)
                    try "done".write(to:root.appending(path:".complete"),atomically:true,encoding:.utf8)
                    NSApp.terminate(nil)
                    return
                }
                try await capture("desktop",1500)
                ws.expand()
                try await capture("guide",2300)
                if let n=scene.places.keys.sorted().max(by:{ lhs,rhs in
                    @MainActor func close(_ key:Int) -> Int {
                        guard let origin=scene.places[key] else { return 0 }
                        return scene.places.values.filter { $0.location.distance(from:origin.location)<=1000 }.count
                    }
                    return close(lhs)<close(rhs)
                }) {
                    scene.focus(n)
                    scene.setRadius(1000)
                    ws.focusSection=ws.selectedMap
                    try await capture("nearby",1800)
                    scene.fit()
                }
                if let i=ws.sections.firstIndex(where:{ $0.kind=="checklist" }) {
                    let key=String(i)+"/0"
                    if !ws.checked.contains(key) { ws.toggleCheck(key) }
                    ws.focusSection=i
                    if !scene.routes.isEmpty { scene.show(.route(0)) }
                    try await capture("checklist",1800)
                    ws.toggleCheck(key)
                    scene.show(.all)
                }
                ws.back()
                ws.placement = .left
                try await capture("left",1600)
                ws.placement = .top
                try await capture("top",1500)
                ws.placement = .right
                resize(855,670)
                try await Task.sleep(for:.milliseconds(450))
                ws.placement = .top
                try await capture("compact-top",1400)
                ws.placement = .left
                try await capture("compact-left",1350)
                ws.placement = .right
                try await capture("compact",1350)
                ws.expand(ws.selectedMap)
                try await capture("compact-guide",1600)
                if let value=ProcessInfo.processInfo.environment["DATAFLOW_REVIEW_PIN"],
                   let n=Int(value),scene.places[n] != nil {
                    scene.focus(n)
                    try await capture("compact-pin",1900)
                    scene.fit()
                    try await capture("compact-fit",1800)
                }
                ws.back()
                if let filename=ProcessInfo.processInfo.environment["DATAFLOW_REVIEW_SECOND"] {
                    let sample=try JSONDecoder().decode(SearchResult.self,from:Data(contentsOf:URL(fileURLWithPath:filename)))
                    ws.replaceReview(sample)
                    resize(1400,890)
                    ws.expand()
                    if let additional=ws.currentMap {
                        try await waitForMap(additional)
                        if !additional.routes.isEmpty {
                            additional.show(.route(0))
                            additional.setTravel("walk")
                            try await waitForMap(additional)
                        }
                        try await capture("walk",2200)
                        if !additional.areas.isEmpty {
                            ws.focusSection=ws.selectedMap
                            additional.show(.area(0))
                            try await capture("area",1700)
                        }
                    }
                }
                try "done".write(to:root.appending(path:".complete"),atomically:true,encoding:.utf8)
                NSApp.terminate(nil)
                return
            }
            resize(1586,992)
            ws.placement = .right
            try await capture("comparison",3700)
            resize(1440,900)
            try await capture("desktop",1000)
            ws.placement = .left
            try await capture("left")
            ws.placement = .top
            try await capture("top")
            ws.placement = .right
            ws.collapsed=true
            try await capture("collapsed")
            ws.collapsed=false
            ws.showTool(.settings)
            try await capture("settings")
            ws.back()
            if let cached=current.items.first(where:{ $0.hasDetail }) {
                ws.show(cached)
                try await capture("reader",1400)
                ws.back()
            }
            if ProcessInfo.processInfo.environment["DATAFLOW_TEST_OPEN"]=="1",
               let cold=current.items.first(where:{ !$0.hasDetail }) {
                let t=ContinuousClock.now
                ws.show(cold)
                try await capture("opening",950)
                print("First open captured",t.duration(to:.now))
                while ws.detail?.preview?.hasDetail != true && t.duration(to:.now) < .seconds(40) {
                    try await Task.sleep(for:.milliseconds(120))
                }
                guard ws.detail?.preview?.hasDetail==true else { throw FlowError("未完成详情加载。") }
                print("Full detail received",t.duration(to:.now))
                try await capture("opened")
                ws.back()
                try await Task.sleep(for:.milliseconds(450))
                let again=ContinuousClock.now
                if let cached=ws.notes.first(where:{ $0.id==cold.id }) {
                    ws.show(cached)
                    print("Detail available immediately",ws.detail?.preview?.photos != nil,again.duration(to:.now))
                }
                ws.back()
            }
            resize(920,700)
            try await capture("compact")
            resize(855,640)
            ws.placement = .left
            try await capture("compact-left")
            ws.placement = .top
            try await capture("compact-top")
            ws.placement = .right
            ws.showTool(.settings)
            try await capture("compact-settings")
            ws.back()
            ws.query = ""
            ws.result=nil
            try await capture("start")
            try "done".write(to:root.appending(path:".complete"),atomically:true,encoding:.utf8)
        } catch {
            if ws.panel != nil {
                ws.panel=nil
                try? await Task.sleep(for:.milliseconds(350))
            }
            FileHandle.standardError.write(Data("Visual review failed. \(error.localizedDescription)\n".utf8))
        }
        NSApp.terminate(nil)
    }
}
#endif
