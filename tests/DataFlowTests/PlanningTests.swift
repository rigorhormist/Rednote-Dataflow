import MapKit
import XCTest
@testable import DataFlow

final class PlanningTests:XCTestCase {
    private func guide(loop:Bool=false)->Insight {
        let labels=["东关街","南山路","银沙滩"]
        let rows=labels.enumerated().map { index,name in
            Insight.Row(label:name,text:"看点",date:nil,value:nil,locality:"大连",sources:["a"],cells:nil,
                        details:index==0 ? [.init(label:"北入口",minutes:5,sources:["a"]),
                                            .init(label:"十五号院",minutes:25,sources:["a"])] : [],
                        sunset:index==2)
        }
        let route=Insight.Route(label:"沿海",stops:loop ? [1,2,3,1] : [1,2,3],mode:"walk")
        return Insight(routes:[route],areas:[],kind:"map",title:"测试",summary:"",rows:rows,columns:nil,followups:[])
    }
    private func item(_ label:String,_ i:Int) -> MKMapItem {
        let pin=MKMapItem(location:CLLocation(latitude:38.90,longitude:121.6+Double(i)*0.002),
                          address:MKAddress(fullAddress:"辽宁省大连市",shortAddress:nil))
        pin.name=label
        pin.timeZone=TimeZone(identifier:"Asia/Shanghai")
        return pin
    }
    private func road(_ key:MapLeg,_ a:MKMapItem,_ b:MKMapItem) async throws -> RoadSection? {
        let coords=[a.location.coordinate,b.location.coordinate]
        return .init(name:"测试",line:MKPolyline(coordinates:coords,count:coords.count),distance:350,seconds:420)
    }
    @MainActor private func scene(_ info:Insight)->MapScene {
        MapScene(info,directions:road,lookup:{ [self.item(info.rows[$0-1].label,$0)] })
    }
    @MainActor private func settle(_ predicate:()->Bool) async throws {
        let deadline=ContinuousClock.now.advanced(by:.seconds(2))
        while !predicate() {
            if ContinuousClock.now>deadline { throw FlowError("未完成测试请求") }
            try await Task.sleep(for:.milliseconds(5))
        }
    }
    private func makePlan(loop:Bool=false)->SavedPlan {
        let info=guide(loop:loop)
        return SavedPlan(source:"example",route:info.routes![0],map:info,settings:ScheduleSettings())
    }
    private func suggestion(_ a:Int=25)->PlanSuggestion {
        .init(summary:"多留半小时看海",visits:[.init(number:1,stay:a,advice:"从北门进"),
                                   .init(number:2,stay:25,advice:"沿街走"),
                                   .init(number:3,stay:115,advice:"等到日落")])
    }
    func testCheckedDetailsDurationAndIntervals() throws {
        var plan=makePlan()
        let door=try XCTUnwrap(plan.selected(0).first)
        XCTAssertEqual(plan.duration(0),25)
        plan.choose(door,at:0,on:false)
        plan.choose(door,at:0,on:false)
        XCTAssertEqual(plan.duration(0),20)
        plan.choose(door,at:0,on:true)
        plan.settings.locks=[0]
        plan.addDetail("自己添加",at:0)
        plan.addDetail("自己添加",at:0)
        XCTAssertEqual(plan.duration(0),25)
        XCTAssertEqual(plan.selected(0).map(\.label),["北入口","自己添加"])
        let visit=TripSchedule.Visit(id:0,number:1,name:"东关街",start:500,stay:80)
        let parts=plan.intervals(for:visit)
        XCTAssertEqual(parts.map(\.minutes),[5,15,60])
        XCTAssertEqual(parts.last?.end,visit.end)
        XCTAssertFalse(plan.accepts(suggestion(30)))
        XCTAssertTrue(plan.accepts(suggestion()))
        let data=try JSONEncoder().encode(plan)
        XCTAssertTrue(try JSONDecoder().decode(SavedPlan.self,from:data).isValid)
        let snapshot=String(decoding:data,as:UTF8.self)
        for key in ["xsec_token","latitude","longitude","apiKey","cookie"] { XCTAssertFalse(snapshot.contains(key)) }
    }
    func testSkippingAStopRemapsTimesAndRepeatedVisits() {
        var plan=makePlan(loop:true)
        plan.settings.anchors=[2:940];plan.settings.locks=[2];plan.settings.stays=[2:95]
        plan.setStop(1,active:false)
        XCTAssertEqual(plan.active,[0,2,3])
        XCTAssertEqual(plan.map.routes?.first?.stops,[1,2,1])
        XCTAssertEqual(plan.map.rows.map(\.label),["东关街","银沙滩"])
        XCTAssertEqual(plan.adjusted().anchors,[1:940])
        XCTAssertEqual(plan.adjusted().locks,[1])
        XCTAssertEqual(plan.adjusted().stays[1],95)
        plan.setStop(2,active:false)
        XCTAssertFalse(plan.isValid)
    }
    @MainActor func testLibraryStorageReviewDoesNotApplyUntilAccepted() async throws {
        let directory=FileManager.default.temporaryDirectory.appending(path:UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:directory) }
        let file=directory.appending(path:"plans.json")
        let initial=scene(guide())
        initial.start()
        try await settle { initial.ready }
        var received=[String:Any]()
        let store=PlanLibrary(api:Service(),file:file,makeScene:scene) { _,data in
            received=data
            return self.suggestion()
        }
        XCTAssertTrue(store.add(initial,key:"search/a"))
        XCTAssertTrue(store.add(initial,key:"search/a"))
        XCTAssertEqual(store.archive.plans.count,1)
        let copy=try XCTUnwrap(store.scene)
        XCTAssertEqual(copy.drawing.paths.count,2)
        copy.start()
        try await settle { copy.ready }
        store.edit { $0.preference="慢慢逛";$0.settings.locks.insert(0) }
        let original=try Data(contentsOf:file)
        store.review()
        XCTAssertTrue(store.reviewing)
        XCTAssertFalse(store.expanded)
        XCTAssertFalse(store.layout.showingStops)
        try await settle { !store.reviewing }
        XCTAssertTrue(store.expanded)
        XCTAssertNil(store.current?.applied)
        XCTAssertEqual(try Data(contentsOf:file),original)
        XCTAssertEqual(received["preference"] as? String,"慢慢逛")
        XCTAssertTrue(JSONSerialization.isValidJSONObject(received))
        let stops=try XCTUnwrap(received["visits"] as? [[String:Any]])
        XCTAssertEqual(stops[0]["selected"] as? [String],["北入口"])
        XCTAssertEqual(stops[0]["locked"] as? Bool,true)
        XCTAssertEqual(stops[0]["travel"] as? Int,7)
        XCTAssertEqual(stops.last?["mode"] as? String,"end")
        store.togglePreview()
        XCTAssertFalse(store.expanded)
        store.edit { $0.preference="禁止修改" }
        XCTAssertEqual(store.current?.preference,"慢慢逛")
        store.togglePreview()
        let preview=TripSchedule(scene:copy,settings:store.current?.adjusted(for:store.proposal))
        store.apply()
        XCTAssertTrue(store.layout.vertical)
        XCTAssertFalse(store.showing)
        XCTAssertEqual(store.current?.duration(2),115)
        XCTAssertEqual(store.current?.applied,suggestion())
        XCTAssertEqual(TripSchedule(scene:copy,settings:store.current?.adjusted()).range,preview.range)
        let restored=PlanLibrary(api:Service(),file:file,makeScene:scene)
        XCTAssertEqual(restored.current?.applied,suggestion())
        XCTAssertFalse(restored.layout.vertical)
        XCTAssertEqual(restored.current?.preference,"慢慢逛")
        let meta=try FileManager.default.attributesOfItem(atPath:file.path)
        XCTAssertEqual(meta[.posixPermissions] as? Int,0o600)
        store.undo()
        XCTAssertNil(store.current?.applied)
        XCTAssertEqual(store.current?.duration(2),85)
        store.remove(try XCTUnwrap(store.current?.id))
        XCTAssertTrue(store.archive.plans.isEmpty)
        XCTAssertNil(store.scene)
    }
    @MainActor func testCancelledOrInvalidReviewCannotMutatePlan() async throws {
        let store=PlanLibrary(api:Service(),file:nil,makeScene:scene) { _,_ in
            try? await Task.sleep(for:.milliseconds(20))
            return self.suggestion(20)
        }
        XCTAssertTrue(store.add(scene(guide()),key:"one"))
        store.edit { $0.settings.locks.insert(0) }
        store.review()
        await Task.yield()
        store.dismiss()
        try await Task.sleep(for:.milliseconds(35))
        XCTAssertFalse(store.showing)
        store.review()
        try await settle { !store.reviewing }
        XCTAssertNotNil(store.failure)
        XCTAssertFalse(store.expanded)
        XCTAssertNil(store.proposal)
        XCTAssertEqual(store.current?.duration(0),25)
        store.dismiss()
        let second=PlanLibrary(api:Service(),file:nil,makeScene:scene,reviewer:{ _,_ in self.suggestion() })
        XCTAssertTrue(second.add(scene(guide()),key:"two"))
        second.review()
        try await settle { second.expanded }
        second.dismiss()
        second.apply()
        XCTAssertNil(second.current?.applied)
    }
    @MainActor func testMalformedArchiveIsPreserved() throws {
        let file=FileManager.default.temporaryDirectory.appending(path:UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:file) }
        let bytes=Data("{bad file".utf8)
        try bytes.write(to:file)
        let store=PlanLibrary(api:Service(),file:file)
        XCTAssertTrue(store.readOnly)
        XCTAssertFalse(store.add(scene(guide()),key:"new"))
        XCTAssertEqual(try Data(contentsOf:file),bytes)
    }

    @MainActor func testReviewExtendsDaylightAtSunsetAndRecalculatesAfterChangingDate() async throws {
        let scene=scene(guide())
        scene.start()
        try await settle { scene.ready }
        let day=try XCTUnwrap(TripMonth.calendar.date(from:DateComponents(year:2026,month:12,day:21,hour:12)))
        var settings=ScheduleSettings(day:day)
        let original=TripSchedule(scene:scene,settings:settings)
        settings.stays[2]=115
        let later=TripSchedule(scene:scene,settings:settings)
        XCTAssertEqual(original.end,later.end)
        let arrival=try XCTUnwrap(original.visits.last?.start)
        XCTAssertEqual(later.visits.last?.start,arrival-30)
        XCTAssertEqual(later.visits.last?.sunset,arrival+60)
        XCTAssertTrue(later.visits.allSatisfy { $0.afterTravel.isEmpty })
        XCTAssertEqual(later.visits[1].travelEnd,arrival-30)
        settings.day=try XCTUnwrap(TripMonth.calendar.date(byAdding:.month,value:-6,to:day))
        let summer=TripSchedule(scene:scene,settings:settings)
        XCTAssertGreaterThan(try XCTUnwrap(summer.visits.last?.start),arrival+90)
        settings.anchors[2]=985
        let anchored=TripSchedule(scene:scene,settings:settings)
        XCTAssertEqual(anchored.visits.last?.start,985)
        XCTAssertTrue(anchored.warnings.contains { $0.contains("错过日落") })
    }

    @MainActor func testEntireStopGridCollapsesWithoutChangingChoicesOrOtherPlans() async throws {
        let store=PlanLibrary(api:Service(),file:nil,makeScene:scene)
        XCTAssertTrue(store.add(scene(guide()),key:"a"))
        let id=try XCTUnwrap(store.current?.id)
        let door=try XCTUnwrap(store.current?.selected(0).first)
        store.edit {
            $0.preference="保留入口"
            $0.choose(door,at:0,on:false)
            for i in 1...46 { $0.addDetail("细节地点\(i)",at:0) }
            $0.settings.anchors[1]=730
            $0.settings.locks.insert(0)
        }
        XCTAssertEqual(store.current?.stops.first?.details?.count,48)
        let selected=try XCTUnwrap(store.current?.selected(0))
        XCTAssertEqual(selected.count,46)
        store.layout.showingStops=false
        store.layout.showingCalendar=true
        store.layout.orient(true)
        XCTAssertFalse(store.layout.showingCalendar)
        XCTAssertFalse(store.layout.showingStops)
        XCTAssertEqual(store.current?.selected(0),selected)
        XCTAssertTrue(store.add(scene(guide(loop:true)),key:"b"))
        XCTAssertEqual(store.layout,PlanPresentation())
        XCTAssertEqual(store.current?.preference,"")
        XCTAssertEqual(store.current?.stops.count,4)
        store.select(id)
        XCTAssertEqual(store.current?.selected(0),selected)
        XCTAssertEqual(store.current?.settings.anchors[1],730)
        XCTAssertEqual(store.current?.settings.locks,[0])
        XCTAssertEqual(store.current?.preference,"保留入口")
        XCTAssertTrue(store.layout.showingStops)
        XCTAssertFalse(store.layout.vertical)
    }

    @MainActor func testReviewFromPriorPlanCannotReplaceSelectedPlan() async throws {
        let store=PlanLibrary(api:Service(),file:nil,makeScene:scene) { _,_ in
            try? await Task.sleep(for:.milliseconds(25))
            return self.suggestion()
        }
        XCTAssertTrue(store.add(scene(guide()),key:"b"))
        let other=try XCTUnwrap(store.current?.id)
        XCTAssertTrue(store.add(scene(guide()),key:"a"))
        store.review()
        await Task.yield()
        store.select(other)
        try await Task.sleep(for:.milliseconds(60))
        XCTAssertFalse(store.showing)
        XCTAssertNil(store.proposal)
        XCTAssertEqual(store.current?.source,"b")
        XCTAssertNil(store.current?.applied)
        XCTAssertEqual(store.current?.duration(2),85)
    }

    @MainActor func testListReloadAndReturningToTheSamePlanDoesNotOverwriteChanges() throws {
        let directory=FileManager.default.temporaryDirectory.appending(path:UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:directory) }
        let file=directory.appending(path:"plans.json")
        let store=PlanLibrary(api:Service(),file:file,makeScene:scene)
        XCTAssertTrue(store.listing)
        let initial=scene(guide())
        XCTAssertTrue(store.add(initial,key:"one"))
        XCTAssertFalse(store.listing)
        let first=try XCTUnwrap(store.current?.id)
        store.edit { plan in
            plan.settings.stays[1]=85
            plan.settings.day=Date(timeIntervalSince1970:2_000_000_000)
            plan.addDetail("海边书店",at:0)
        }
        store.showList()
        XCTAssertTrue(store.listing)
        XCTAssertTrue(store.add(initial,key:"one"))
        XCTAssertFalse(store.listing)
        XCTAssertEqual(store.archive.plans.count,1)
        XCTAssertEqual(store.current?.duration(1),85)
        XCTAssertTrue(store.add(scene(guide(loop:true)),key:"two"))
        let second=try XCTUnwrap(store.current?.id)
        store.edit { $0.settings.day=Date(timeIntervalSince1970:1_800_000_000) }
        store.showList()
        store.renamePlan(first,to:"  老街散步  ")
        XCTAssertEqual(store.current?.id,second)
        let reopened=PlanLibrary(api:Service(),file:file,makeScene:scene)
        XCTAssertTrue(reopened.listing)
        XCTAssertEqual(reopened.visiblePlans.count,2)
        XCTAssertEqual(reopened.visiblePlans.first?.title,"老街散步")
        reopened.order = .day
        XCTAssertEqual(reopened.visiblePlans.map(\.id),[second,first])
        reopened.query="海边书店 大连"
        XCTAssertEqual(reopened.visiblePlans.map(\.id),[first])
        reopened.query="老街 南山路"
        XCTAssertEqual(reopened.visiblePlans.map(\.id),[first])
        reopened.query="其他行程"
        XCTAssertTrue(reopened.visiblePlans.isEmpty)
        reopened.query=""
        reopened.select(second)
        XCTAssertFalse(reopened.listing)
        reopened.showList()
        reopened.select(first)
        XCTAssertFalse(reopened.listing)
        XCTAssertEqual(reopened.current?.duration(1),85)
        XCTAssertEqual(reopened.current?.selected(0).last?.label,"海边书店")
        reopened.showList()
        reopened.remove(second)
        XCTAssertEqual(reopened.current?.id,first)
        XCTAssertEqual(PlanLibrary(api:Service(),file:file,makeScene:scene).visiblePlans.map(\.id),[first])
        reopened.remove(first)
        XCTAssertTrue(reopened.listing)
        XCTAssertTrue(reopened.archive.plans.isEmpty)
    }

    @MainActor func testReopeningCurrentRouteFromSearchRestoresTimelineAndKeepsEdits() async throws {
        let ws=Workspace(api:Service())
        let store=PlanLibrary(api:ws.api,file:nil,makeScene:scene) { _,_ in self.suggestion() }
        ws.plans=store
        let route=scene(guide())
        XCTAssertTrue(store.add(route,key:"same"))
        ws.setPage(.planning,openPlan:true)
        store.edit { $0.settings.stays[1]=85 }
        let id=try XCTUnwrap(store.current?.id)
        let original=store.scene
        store.layout.orient(true)
        store.layout.showingCalendar=true
        ws.setPage(.search)
        XCTAssertTrue(store.add(route,key:"same"))
        ws.setPage(.planning,openPlan:true)
        XCTAssertEqual(store.layout,PlanPresentation())
        XCTAssertFalse(store.listing)
        XCTAssertEqual(store.archive.plans.map(\.id),[id])
        XCTAssertEqual(store.current?.duration(1),85)
        XCTAssertTrue(store.scene === original)

        store.layout.orient(true)
        store.review()
        try await settle { store.proposal != nil }
        ws.setPage(.search)
        XCTAssertTrue(store.add(route,key:"same"))
        ws.setPage(.planning,openPlan:true)
        XCTAssertTrue(store.expanded)
        XCTAssertNotNil(store.proposal)
        XCTAssertTrue(store.layout.vertical)
        XCTAssertEqual(store.current?.duration(1),85)
    }

    @MainActor func testPlanningTabAndBackKeepTheReviewAndDoNotLeaveTheList() async throws {
        let ws=Workspace(api:Service())
        let store=PlanLibrary(api:Service(),file:nil,makeScene:scene) { _,_ in self.suggestion() }
        ws.plans=store
        XCTAssertTrue(store.add(scene(guide()),key:"visit"))
        let id=try XCTUnwrap(store.current?.id)
        ws.setPage(.planning)
        XCTAssertTrue(store.listing)
        store.select(id)
        store.layout.showingCalendar=true
        ws.back()
        XCTAssertFalse(store.layout.showingCalendar)
        XCTAssertFalse(store.listing)
        store.review()
        store.showList()
        XCTAssertFalse(store.listing)
        try await settle { store.proposal != nil }
        ws.setPage(.planning)
        XCTAssertTrue(store.expanded)
        XCTAssertFalse(store.listing)
        ws.back()
        XCTAssertFalse(store.expanded)
        XCTAssertNotNil(store.proposal)
        store.dismiss()
        ws.back()
        XCTAssertTrue(store.listing)
        XCTAssertEqual(ws.page,.planning)
        store.select(id)
        store.layout.orient(true)
        ws.setPage(.planning)
        XCTAssertTrue(store.listing)
        store.select(id)
        XCTAssertFalse(store.layout.vertical)
        ws.back()
        ws.back()
        XCTAssertEqual(ws.page,.search)
    }
}

extension PlanningTests {
    private func twoRoutes()->Insight {
        let old=guide()
        let hotel=Insight.Row(label:"海边小院",text:"前台可行李寄存",date:nil,value:nil,locality:"大连",
                              sources:["a"],cells:nil)
        let routes=[
            Insight.Route(label:"老城海边两日游 第1天",stops:[1,2,4],mode:"walk"),
            Insight.Route(label:"老城海边两日游 第2天",stops:[4,2,3],mode:"walk"),
            Insight.Route(label:"看海两日游 第1天",stops:[1,3,4],mode:"walk"),
            Insight.Route(label:"看海两日游 第2天",stops:[4,1,3],mode:"walk")
        ]
        return Insight(routes:routes,areas:[],kind:"map",title:"大连",summary:"",rows:old.rows+[hotel],columns:nil,followups:[])
    }

    func testRecognizeDaysWithoutMixingCompetingItineraries() {
        let labels=twoRoutes().routes!.map(\.label)
        XCTAssertEqual(DayLabel.companions(labels,selected:1),[0,1])
        XCTAssertEqual(DayLabel.companions(labels,selected:2),[2,3])
        XCTAssertEqual(DayLabel.companions(["第三天 海边","第一天 老城","第二天 运河"],selected:0),[1,2,0])
        XCTAssertEqual(DayLabel.companions(["Day 2 North","D1 Centre"],selected:0),[1,0])
        for names in [["周六","周日"],["第1天 老城","第1天 港口","第2天"],["D1","D3"]] {
            XCTAssertEqual(DayLabel.companions(names,selected:1),[1])
        }
    }

    @MainActor func testRegroupExistingDatesAndReopenWithoutLosingDayEdits() throws {
        let file=FileManager.default.temporaryDirectory.appending(path:UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:file) }
        let store=PlanLibrary(api:Service(),file:file,makeScene:scene)
        let original=scene(twoRoutes())
        original.show(.route(0))
        XCTAssertTrue(store.add(original,key:"s/0/0"))
        store.edit {
            $0.settings.stays[0]=45
            $0.settings.locks=[0]
            $0.addDetail("自选书店",at:0)
            $0.preference="下午再逛"
        }
        let first=try XCTUnwrap(store.current)
        original.show(.route(1))
        let untouched=try Data(contentsOf:file)
        var pick=try XCTUnwrap(store.selection(for:original,source:"s/0/1"))
        XCTAssertEqual(pick.days.map(\.source),["s/0/0","s/0/1"])
        XCTAssertEqual(pick.title,"老城海边两日游")
        XCTAssertEqual(pick.days.first?.id,first.id)
        pick.move(1,-1)
        XCTAssertEqual(pick.days.last?.id,first.id)
        pick.move(0,-1)
        pick.move(0,1)
        let day=try XCTUnwrap(TripMonth.calendar.date(from:DateComponents(year:2026,month:12,day:31)))
        pick.first=day
        XCTAssertEqual(try Data(contentsOf:file),untouched)
        XCTAssertTrue(store.combine(pick))
        XCTAssertEqual(store.days.map { TripClock.isoDate($0.settings.day) },["2026-12-31","2027-01-01"])
        XCTAssertEqual(store.archive.plans.count,2)
        XCTAssertEqual(store.rows.count,1)
        XCTAssertTrue(store.archive.valid)
        XCTAssertEqual(store.night(after:0)?.stay,"海边小院")
        XCTAssertEqual(store.night(after:0)?.sameStop,true)
        store.setNight(after:first.id,name:" 海滨广场 ")
        store.layout.orient(true)
        store.layout.showingCalendar=true
        store.switchDay(pick.chosen[1])
        XCTAssertEqual(store.dayIndex,1)
        XCTAssertTrue(store.layout.vertical)
        XCTAssertFalse(store.layout.showingCalendar)
        store.edit { $0.settings.day=day }
        XCTAssertEqual(store.days.map { TripClock.isoDate($0.settings.day) },["2026-12-30","2026-12-31"])
        store.renamePlan(first.id,to:"海风")
        let reloaded=PlanLibrary(api:Service(),file:file,makeScene:scene)
        XCTAssertEqual(reloaded.rows.map(\.title),["海风"])
        reloaded.openRow(first.id)
        XCTAssertEqual(reloaded.dayIndex,1)
        reloaded.showList()
        reloaded.query="海滨广场 自选书店"
        XCTAssertEqual(reloaded.visiblePlans.count,1)
        reloaded.openRow(first.id)
        XCTAssertEqual(reloaded.dayIndex,0)
        XCTAssertEqual(reloaded.current?.preference,"下午再逛")
        XCTAssertEqual(reloaded.current?.settings.locks,[0])
        XCTAssertEqual(reloaded.current?.duration(0),45)
        XCTAssertEqual(reloaded.night(after:0)?.stay,"海滨广场")
        XCTAssertTrue(reloaded.add(original,key:"s/0/1"))
        XCTAssertEqual(reloaded.dayIndex,1)
        XCTAssertEqual(reloaded.archive.plans.count,2)
        reloaded.separate(first.id)
        XCTAssertEqual(reloaded.rows.count,2)
        XCTAssertNil(reloaded.trip)
        var existing=reloaded.selection()
        for item in existing.options.reversed() { existing.toggle(item) }
        XCTAssertTrue(reloaded.combine(existing))
        XCTAssertEqual(reloaded.days.last?.id,first.id)
        reloaded.remove(first.id)
        XCTAssertTrue(reloaded.archive.plans.isEmpty)
        XCTAssertNil(reloaded.current)
        XCTAssertTrue(reloaded.archive.valid)
    }

    @MainActor func testCannotDuplicateDaysOrDisplacePartOfAnotherGroup() throws {
        let store=PlanLibrary(api:Service(),file:nil,makeScene:scene)
        let origin=scene(twoRoutes())
        var pick=try XCTUnwrap(store.selection(for:origin,source:"r/0/0"))
        let days=pick.options
        XCTAssertTrue(store.combine(pick))
        let old=store.trip?.id
        pick.chosen=[days[0].id,days[0].id]
        XCTAssertFalse(store.combine(pick))
        pick.chosen=[days[0].id,days[3].id]
        XCTAssertFalse(store.combine(pick))
        XCTAssertEqual(store.trip?.id,old)
        var invalid=store.archive
        invalid.trips?.append(.init(title:"重复",days:store.days.map(\.id)))
        XCTAssertFalse(invalid.valid)
        invalid=store.archive
        invalid.trips?[0].days[0]=UUID()
        XCTAssertFalse(invalid.valid)
        store.setNight(after:days[0].id,name:"海边")
        pick.chosen=[days[0].id,days[1].id,days[3].id]
        XCTAssertTrue(store.combine(pick))
        XCTAssertEqual(store.night(after:0)?.stay,"海边")
        XCTAssertNotNil(store.night(after:1))
        XCTAssertNil(store.night(after:2))
    }

    @MainActor func testWholeTripReviewPassesNightsAndAppliesAndRevertsAllDaysTogether() async throws {
        let file=FileManager.default.temporaryDirectory.appending(path:UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:file) }
        var seen=[String:Any]()
        var suggestedStart=0
        let store=PlanLibrary(api:Service(),file:file,tripReviewer:{ _,material in
            seen=material
            var first=self.suggestion(25), second=self.suggestion(55)
            first.departure=530
            first.overnight="住海边，次日寄存行李后出发。"
            let days=try XCTUnwrap(material["days"] as? [[String:Any]])
            let original=try XCTUnwrap((days[1]["plan"] as? [String:Any])?["start"] as? Int)
            suggestedStart=original+10
            second.departure=suggestedStart
            return [first,second]
        },makeScene:scene)
        let source=scene(twoRoutes())
        let pick=try XCTUnwrap(store.selection(for:source,source:"s/2/0"))
        XCTAssertTrue(store.combine(pick))
        store.edit { $0.settings.start=530;$0.settings.locks=[0];$0.preference="在海边慢慢走" }
        store.setNight(after:pick.chosen[0],name:"海滨附近")
        let original=try Data(contentsOf:file)
        store.review()
        store.edit { $0.preference="运行中不可改" }
        store.switchDay(pick.chosen[1])
        XCTAssertEqual(store.dayIndex,0)
        try await settle { !store.reviewing }
        XCTAssertNil(store.failure)
        XCTAssertTrue(store.expanded)
        XCTAssertTrue(JSONSerialization.isValidJSONObject(seen))
        let nights=try XCTUnwrap(seen["nights"] as? [[String:Any]])
        let days=try XCTUnwrap(seen["days"] as? [[String:Any]])
        XCTAssertEqual(days.count,2)
        XCTAssertEqual(days[0]["fixedStart"] as? Bool,true)
        XCTAssertEqual(days[1]["fixedStart"] as? Bool,false)
        XCTAssertEqual((days[0]["plan"] as? [String:Any])?["preference"] as? String,"在海边慢慢走")
        XCTAssertEqual(nights.count,1)
        XCTAssertEqual(nights[0]["sameStop"] as? Bool,true)
        XCTAssertEqual(nights[0]["lodging"] as? String,"海滨附近")
        XCTAssertEqual(nights[0]["specified"] as? Bool,true)
        XCTAssertNotNil(nights[0]["interval"] as? Int)
        XCTAssertEqual(try Data(contentsOf:file),original)
        XCTAssertEqual(store.reviewPages.map(\.id),pick.chosen)
        XCTAssertTrue(store.days.allSatisfy { $0.applied==nil })
        store.apply()
        XCTAssertEqual(store.days.map { $0.adjusted().start },[530,suggestedStart])
        XCTAssertEqual(store.days.map { $0.duration(0) },[25,55])
        XCTAssertNotNil(store.days.first?.applied?.overnight)
        let reopened=PlanLibrary(api:Service(),file:file,makeScene:scene)
        XCTAssertTrue(reopened.days.allSatisfy { $0.applied != nil })
        store.switchDay(pick.chosen[1])
        store.undo()
        XCTAssertEqual(store.dayIndex,1)
        XCTAssertTrue(store.days.allSatisfy { $0.applied==nil })
        XCTAssertNotEqual(store.days[1].duration(0),55)
        XCTAssertNil(store.previous)
        XCTAssertEqual(store.night(after:0)?.stay,"海滨附近")
    }

    @MainActor func testPartialOrInvalidDayAndCancelledTripNeverChangeSchedule() async throws {
        var answers=[PlanSuggestion]()
        let store=PlanLibrary(api:Service(),file:nil,tripReviewer:{ _,_ in answers },makeScene:scene)
        let pick=try XCTUnwrap(store.selection(for:scene(twoRoutes()),source:"test/1/0"))
        XCTAssertTrue(store.combine(pick))
        store.edit { $0.settings.start=550 }
        var day=suggestion()
        day.departure=550
        day.overnight="住在市区。"
        var bad=suggestion(50)
        bad.departure=1440
        for batch in [[day],[bad,day],[day,bad]] {
            answers=batch
            store.review()
            try await settle { !store.reviewing }
            XCTAssertNotNil(store.failure)
            XCTAssertTrue(store.reviewPages.isEmpty)
            store.apply()
            XCTAssertTrue(store.days.allSatisfy { $0.applied==nil })
            store.dismiss()
        }
        store.review()
        store.dismiss()
        try await Task.sleep(for:.milliseconds(30))
        XCTAssertFalse(store.pending)
        XCTAssertNil(store.failure)
        XCTAssertNil(store.proposal)
    }

    func testOvernightUsesElapsedMinutesEvenWhenClocksChange() throws {
        let calendar=TripMonth.calendar
        let before=try XCTUnwrap(calendar.date(from:DateComponents(year:2026,month:3,day:28)))
        let after=try XCTUnwrap(calendar.date(byAdding:.day,value:1,to:before))
        let london=try XCTUnwrap(TimeZone(identifier:"Europe/London"))
        let tokyo=try XCTUnwrap(TimeZone(identifier:"Asia/Tokyo"))
        XCTAssertEqual(Overnight.interval(day:before,end:1320,zone:london,nextDay:after,start:480,nextZone:london),540)
        XCTAssertEqual(Overnight.interval(day:before,end:1320,zone:london,nextDay:after,start:480,nextZone:tokyo),60)
    }
}

extension PlanningTests {
    @MainActor func testMiddleDayReviewKeepsBothNightsThroughReorderAndRelaunch() async throws {
        let file=FileManager.default.temporaryDirectory.appending(path:UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:file) }
        var received=[[String:Any]]()
        let store=PlanLibrary(api:Service(),file:file,tripReviewer:{ _,material in
            received=try XCTUnwrap(material["nights"] as? [[String:Any]])
            let days=try XCTUnwrap(material["days"] as? [[String:Any]])
            return try days.enumerated().map { i,row in
                let plan=try XCTUnwrap(row["plan"] as? [String:Any])
                var answer=self.suggestion(35+i*5)
                answer.departure=try XCTUnwrap(plan["start"] as? Int)
                if i<received.count {
                    let hotel=try XCTUnwrap(received[i]["lodging"] as? String)
                    answer.overnight="住在"+hotel
                }
                return answer
            }
        },makeScene:scene)
        let origin=scene(twoRoutes())
        var selection=try XCTUnwrap(store.selection(for:origin,source:"three/1/0"))
        selection.toggle(selection.options[2])
        selection.title="三天两晚"
        XCTAssertTrue(store.combine(selection))
        let ids=selection.chosen
        XCTAssertEqual(ids.count,3)
        store.setNight(after:ids[0],name:"老城区")
        store.setNight(after:ids[1],name:"港口酒店")
        store.setNight(after:ids[2],name:"末日无住宿")
        store.switchDay(ids[1])
        XCTAssertEqual(store.dayIndex,1)
        let baseline=try Data(contentsOf:file)
        store.review()
        try await settle { !store.reviewing }
        XCTAssertNil(store.failure)
        XCTAssertEqual(store.reviewPages.count,3)
        XCTAssertEqual(store.proposal?.visits.first?.stay,40)
        XCTAssertEqual(received.compactMap { $0["lodging"] as? String },["老城区","港口酒店"])
        XCTAssertEqual(received.compactMap { $0["sameStop"] as? Bool },[true,false])
        XCTAssertTrue(received.allSatisfy { $0["interval"] is Int })
        XCTAssertEqual(try Data(contentsOf:file),baseline)
        store.apply()
        XCTAssertEqual(store.days.map { $0.applied?.overnight },["住在老城区","住在港口酒店",nil])
        XCTAssertEqual(store.days.map { $0.duration(0) },[35,40,45])
        let reopened=PlanLibrary(api:Service(),file:file,makeScene:scene)
        reopened.openRow(ids[0])
        XCTAssertEqual(reopened.dayIndex,1)
        XCTAssertEqual(reopened.night(after:1)?.stay,"港口酒店")
        XCTAssertNil(reopened.night(after:2))
        let existing=try XCTUnwrap(reopened.selection(for:origin,source:"three/1/0"))
        XCTAssertEqual(existing.chosen,ids)
        XCTAssertEqual(existing.title,"三天两晚")
        var order=reopened.selection(existing:ids[1])
        order.move(0,1)
        XCTAssertTrue(reopened.combine(order))
        XCTAssertEqual(reopened.days.map(\.id),[ids[1],ids[0],ids[2]])
        XCTAssertEqual(reopened.night(after:0)?.stay,"老城区")
        XCTAssertEqual(reopened.night(after:1)?.stay,"港口酒店")
        XCTAssertEqual(reopened.days.map { $0.duration(0) },[40,35,45])
        XCTAssertTrue(reopened.days.allSatisfy { $0.applied?.overnight==nil })
    }
}
