import MapKit
import XCTest
@testable import DataFlow

final class MapTests:XCTestCase {
    private func item(_ name:String, _ lat:Double=31.203, _ lon:Double=121.457,
                      address:String="中国上海市徐汇区") -> MKMapItem {
        let place=MKMapItem(location:CLLocation(latitude:lat,longitude:lon),
                            address:MKAddress(fullAddress:address,shortAddress:nil))
        place.name=name
        return place
    }
    private func map() throws -> Insight {
        let json=#"""
        {"kind":"map","title":"附近三站","summary":"","followups":[],
         "rows":[{"label":"甲公园","locality":"上海","sources":["a"]},
                 {"label":"乙路口","locality":"上海市","sources":["a","b"]},
                 {"label":"丙展馆","locality":"上海","sources":["c"]}],
         "routes":[{"label":"路线","mode":"sequence","stops":[1,2,3]}],
         "areas":[{"label":"半径","stops":[1],"radius":500},{"label":"片区","stops":[1,2,3]}]}
        """#
        return try JSONDecoder().decode(Insight.self,from:Data(json.utf8))
    }
    private func offlineRoad(_ key:MapLeg,_ a:MKMapItem,_ b:MKMapItem) async throws -> RoadSection? {
        let points=[a.location.coordinate,CLLocationCoordinate2D(latitude:31.205,longitude:121.466),b.location.coordinate]
        return RoadSection(name:"测试道路",line:MKPolyline(coordinates:points,count:points.count),
                           distance:800,seconds:key.mode=="walk" ? 660 : 180)
    }
    @MainActor private func wait(_ scene:MapScene) async throws {
        let deadline=ContinuousClock.now.advanced(by:.seconds(3))
        while scene.resolving || scene.routing {
            if ContinuousClock.now>deadline { throw FlowError("未按期完成离线定位") }
            try await Task.sleep(for:.milliseconds(10))
        }
    }

    func testRejectsDifferentRegionsAndRanksAmbiguousDuplicates() {
        let wrong=item("甲公园",address:"北京市东城区")
        let a=item("甲公园"),b=item("甲公园",31.22)
        let options=PlaceMatching.candidates([wrong,a,b],locality:"上海徐汇")
        XCTAssertEqual(options.count,2)
        XCTAssertTrue(PlaceMatching.best(options,name:"甲公园")===a)
        XCTAssertTrue(PlaceMatching.best([a,item("甲公园",31.20301)],name:"甲公园")===a)
        XCTAssertNil(PlaceMatching.best([item("甲公园停车场")],name:"甲公园"))
        let station=item("常熟路")
        XCTAssertNil(PlaceMatching.best([station],name:"常熟路站"))
        station.pointOfInterestCategory = .publicTransport
        XCTAssertNotNil(PlaceMatching.best([station],name:"常熟路站"))
        let landmark=item("某公寓旧址")
        XCTAssertNil(PlaceMatching.best([landmark],name:"某公寓"))
        landmark.pointOfInterestCategory = .landmark
        XCTAssertNotNil(PlaceMatching.best([landmark],name:"某公寓"))
        XCTAssertNotNil(PlaceMatching.best([item("某公园TestPark")],name:"某公园"))
        XCTAssertNil(PlaceMatching.best([item("甲公园(东门)")],name:"甲公园"))
        XCTAssertNotNil(PlaceMatching.best([item("水晶城-淘晶广场")],name:"淘晶广场"))
        XCTAssertNotNil(PlaceMatching.best([item("梧桐大道",address:"江苏东海西双湖南大堤")],name:"西双湖梧桐大道"))
        XCTAssertNil(PlaceMatching.best([item("梧桐大道",address:"江苏东海其他公园")],name:"西双湖梧桐大道"))
    }

    func testLocalityExitAndNeighbourEvidenceDoNotPickAFranchise() throws {
        let exit=item("会议中心(C口)"),wrong=item("会议中心站(A口)")
        let found=PlaceMatching.matches([wrong,item("会议中心站"),exit],name:"会议中心站",exit:"C")
        XCTAssertTrue(found.first?.item === exit)
        XCTAssertFalse(found.contains { $0.item===wrong })
        let venue=item("东港音乐喷泉广场")
        XCTAssertTrue(PlaceMatching.matches([venue],name:"东港").isEmpty)
        XCTAssertTrue(PlaceMatching.matches([venue],name:"东港",context:"海边音乐喷泉广场").first?.item===venue)
        XCTAssertTrue(PlaceMatching.matches([item("威尼斯水城店")],name:"威尼斯水城").isEmpty)

        let near=item("乙路口",31.205)
        let options=[1:PlaceMatching.matches([item("甲公园")],name:"甲公园"),
                     2:PlaceMatching.matches([item("乙路口",31.38),near],name:"乙路口"),
                     3:PlaceMatching.matches([item("丙展馆",31.207)],name:"丙展馆")]
        let result=PlaceMatching.resolve(options,routes:try XCTUnwrap(map().routes))
        XCTAssertTrue(result[2]===near)
    }

    func testRouteOrderRetainsEndpointsAndConstrainedVisits() {
        let pins=[1:item("甲",31.20),2:item("乙",31.26),3:item("丙",31.22),4:item("丁",31.29)]
        var option=Insight.Route(label:"路线",stops:[1,2,3,4],mode:"auto",
          visits:[10,20,30,40].map { .init(stay:$0) },flexible:true)
        let sorted=VisitOrder.improve(option,places:pins)
        XCTAssertEqual(sorted.stops,[1,3,2,4])
        XCTAssertEqual(sorted.visits?.map(\.stay),[10,30,20,40])
        option.visits?[1].at="14:30"
        XCTAssertEqual(VisitOrder.improve(option,places:pins).stops,option.stops)
        option.visits?[1].at=nil
        option.visits?[2].beforeSunset=30
        XCTAssertEqual(VisitOrder.improve(option,places:pins).stops,option.stops)
    }

    @MainActor func testTransferOnlySubwayExitIsAnAlternativeNotADrivingStop() async throws {
        let labels=["中山广场","会议中心站","东港","威尼斯水城"]
        var rows=labels.map { Insight.Row(label:$0,text:nil,date:nil,value:nil,locality:"大连",sources:["a"],cells:nil) }
        rows[1].exit="C"
        rows[1].details=[.init(label:"C出口",minutes:5,sources:["a"])]
        let choice=Insight.Row(label:"沿海",text:nil,date:nil,value:nil,locality:nil,sources:["a"],
                               cells:["中山广场坐地铁到会议中心站，沿东港走到威尼斯水城"])
        var route=Insight.Route(label:"沿海",stops:[1,2,3,4],mode:"sequence",option:choice)
        let guide=Insight(routes:[.init(label:"另一条",stops:[4,1],mode:"walk"),route],
                          areas:[],kind:"map",title:"大连",summary:"",rows:rows,columns:nil,followups:[])
        let pins=labels.enumerated().map { item($1,38.91,121.6+Double($0)*0.025,address:"大连") }
        let scene=MapScene(guide,directions:offlineRoad,lookup:{ [pins[$0-1]] })
        scene.start()
        try await wait(scene)
        scene.show(.route(1))
        try await wait(scene)
        XCTAssertEqual(scene.displayed,[1,3,4])
        XCTAssertEqual(scene.currentLegs.map(\.mode),["drive","walk"])
        XCTAssertEqual(scene.itinerary?.transit?.first?.station,"会议中心站 C 口")
        XCTAssertEqual(scene.drawing.paths.count,2)
        XCTAssertEqual(TripSchedule(scene:scene).visits.map(\.name),["中山广场","东港","威尼斯水城"])
        scene.setTravel("drive")
        try await wait(scene)
        let times=TripSchedule(scene:scene)
        XCTAssertEqual(times.visits.compactMap(\.travelMinutes),[8,8])
        XCTAssertTrue(scene.summary.contains("16 分钟，含上下车 10 分钟"))
        XCTAssertTrue(scene.currentLegs.allSatisfy { $0.mode=="drive" })
        scene.show(.all)
        XCTAssertEqual(scene.displayed,[1,2,3,4])
        route.visits=[.init(stay:30),.init(stay:5,at:"13:00"),.init(stay:35),.init(stay:40)]
        XCTAssertEqual(route.roadItinerary(rows:rows).stops,[1,2,3,4])
        route.visits=nil
        rows[1].details=[.init(label:"站内展馆",minutes:25)]
        XCTAssertEqual(route.roadItinerary(rows:rows).stops,[1,2,3,4])
    }

    func testRoadAlternativesRequirePlausibleEndsAndRealDurations() async throws {
        let a=item("公园"),b=item("美术馆",31.212)
        let built=try await offlineRoad(.init(from:1,to:2,mode:"walk"),a,b)
        let path=try XCTUnwrap(built).line
        func section(_ id:String,_ seconds:Double,_ metres:Double)->RoadSection {
            RoadSection(name:id,line:path,distance:metres,seconds:seconds)
        }
        let fastest=section("最快",600,1200)
        XCTAssertTrue(fastest.connects(a,b,driving:false))
        XCTAssertFalse(fastest.connects(a,item("错误入口",31.222),driving:true))
        XCTAssertFalse(fastest.connects(b,a,driving:true))
        let chosen=RoadSection.preferred([fastest,section("稍近",618,985),section("太慢",800,720),section("无效",.nan,0)])
        XCTAssertEqual(chosen?.name,"稍近")
        XCTAssertNil(RoadSection.preferred([section("无效",0,600)]))
    }

    @MainActor func testNoSyntheticRouteForUnavailableLegsAndExplicitModeDoesNotFallBack() async throws {
        let items=[item("甲公园"),item("乙路口",31.204),item("丙展馆",31.206)]
        var requests=[MapLeg]()
        let scene=MapScene(try map(),directions:{ key,a,b in
            requests.append(key)
            guard key.mode=="drive" && key.from==1 else { return nil }
            return try await self.offlineRoad(key,a,b)
        },lookup:{ [items[$0-1]] })
        scene.start()
        try await wait(scene)
        XCTAssertEqual(requests.map(\.mode),["walk","drive","walk","drive"])
        XCTAssertEqual(scene.currentLegs.first?.mode,"drive")
        XCTAssertEqual(scene.drawing.paths.count,1)
        let schedule=TripSchedule(scene:scene)
        XCTAssertEqual(schedule.visits.last?.start,schedule.visits[1].travelEnd)
        XCTAssertEqual(schedule.visits[1].reserve?.reason,.route)
        XCTAssertEqual(schedule.visits.map(\.estimatedArrival),[false,false,true])
        XCTAssertTrue(schedule.range.contains("≈"))
        scene.setTravel("walk")
        try await wait(scene)
        XCTAssertTrue(scene.drawing.paths.isEmpty)
        XCTAssertTrue(scene.hasFailures)
        XCTAssertEqual(requests.count,4)
        scene.retry()
        try await wait(scene)
        XCTAssertEqual(requests.suffix(2).map(\.mode),["walk","walk"])
    }

    @MainActor func testMapTextFollowsSelectedLayerAndRestoresOverview() async throws {
        let items=[item("甲公园"),item("乙路口",31.204),item("丙展馆",31.212,121.47)]
        let scene=MapScene(try map(),directions:offlineRoad,lookup:{ [items[$0-1]] })
        scene.start()
        try await wait(scene)
        XCTAssertEqual(scene.activeRoute,0)
        XCTAssertTrue(scene.caption.contains("甲公园到丙展馆"))
        XCTAssertFalse(scene.caption.contains("半径"))
        scene.show(.area(0))
        XCTAssertTrue(scene.caption.contains("半径500 米"))
        scene.focus(2)
        scene.setRadius(1000)
        XCTAssertTrue(scene.caption.contains("乙路口"))
        XCTAssertTrue(scene.caption.contains("1.0 公里"))
        scene.fit()
        XCTAssertTrue(scene.caption.contains("甲公园"))
        scene.show(.area(1))
        XCTAssertTrue(scene.caption.contains("围合"))
        scene.show(.all)
        XCTAssertEqual(scene.caption,scene.info.summary)
    }

    func testRejectsSelfCrossingOrIncompleteAreas() {
        let a=CLLocationCoordinate2D(latitude:31.2,longitude:121.5)
        let b=CLLocationCoordinate2D(latitude:31.2,longitude:121.6)
        let c=CLLocationCoordinate2D(latitude:31.3,longitude:121.6)
        let d=CLLocationCoordinate2D(latitude:31.3,longitude:121.5)
        XCTAssertNotNil(MapDrawing.polygon([a,b,c,d]))
        XCTAssertNil(MapDrawing.polygon([a,c,b,d]))
        XCTAssertNil(MapDrawing.polygon([a,b,a,c]))
        XCTAssertNil(MapDrawing.polygon([a,b]))
        XCTAssertNil(MapDrawing.polygon([a,b,.init(latitude:31.2,longitude:121.55)]))
    }

    @MainActor func testPolygonIncludesInteriorButNotOtherPointsInItsBoundingBox() async throws {
        // Both test POIs are inside the bounding rectangle. Only one is in the triangle.
        let items=[item("甲公园",31.20,121.45),item("乙路口",31.20,121.47),
                   item("丙展馆",31.22,121.45),item("丁餐馆",31.205,121.455),
                   item("戊书店",31.215,121.465)]
        let rows=items.enumerated().map { index,item in
            Insight.Row(label:item.name ?? "",text:nil,date:nil,value:nil,locality:"上海",
                        sources:["source-\(index)"],cells:nil)
        }
        let info=Insight(routes:nil,areas:[.init(label:"参考范围",stops:[1,2,3],radius:nil)],
                         kind:"map",title:"附近地点",summary:"",rows:rows,columns:nil,followups:[])
        let scene=MapScene(info,lookup:{ [items[$0-1]] })
        scene.start()
        try await wait(scene)
        scene.show(.area(0))
        XCTAssertEqual(scene.displayed,[1,2,3,4])
        XCTAssertEqual(scene.drawing.points,scene.displayed)
        XCTAssertEqual(scene.summary,"参考范围，包含 4 个已定位地点")
        let polygon=try XCTUnwrap(scene.drawing.zones.first?.polygon)
        let excluded=MKMapPoint(items[4].location.coordinate)
        XCTAssertTrue(polygon.boundingMapRect.contains(excluded))
        XCTAssertFalse(MapDrawing.contains(excluded,in:polygon))
        scene.show(.all)
        XCTAssertEqual(scene.drawing.points,[1,2,3,4,5])
    }

    @MainActor func testLayersUseRealGeographyAndNoBackgroundRefresh() async throws {
        let items=[item("甲公园"),item("乙路口",31.204),item("丙展馆",31.212,121.47)]
        var calls=0
        let scene=MapScene(try map(),directions:offlineRoad,lookup:{ n in calls+=1; return [items[n-1]] })
        XCTAssertTrue(scene.places.isEmpty)
        scene.start()
        scene.start()
        try await wait(scene)
        XCTAssertEqual(calls,3)
        XCTAssertEqual(scene.drawing.paths.count,2)
        XCTAssertTrue(scene.drawing.paths.allSatisfy { $0.line.pointCount==3 })
        XCTAssertEqual(scene.drawing.zones.count,0)
        scene.show(.all)
        XCTAssertTrue(scene.drawing.paths.isEmpty)
        XCTAssertEqual(scene.drawing.zones.count,2)
        XCTAssertEqual(scene.drawing.zones[0].circle?.radius,500)
        XCTAssertNotNil(scene.drawing.zones[1].polygon)
        scene.show(.area(0))
        XCTAssertEqual(scene.displayed,[1,2])
        XCTAssertEqual(scene.drawing.paths.count,0)
        XCTAssertEqual(scene.drawing.zones.count,1)
        scene.show(.route(0))
        XCTAssertEqual(scene.drawing.zones.count,0)
        XCTAssertEqual(scene.drawing.paths.count,2)
        scene.focus(1)
        scene.setRadius(500)
        XCTAssertEqual(scene.nearby,[2])
        scene.setRadius(5000)
        XCTAssertEqual(scene.nearby,[2,3])
        scene.fit()
        XCTAssertNil(scene.selected)
        XCTAssertNil(scene.radius)
        scene.show(.route(3))
        XCTAssertEqual(scene.layer,.route(0))
        scene.focus(0)
        XCTAssertNil(scene.selected)
    }

    @MainActor func testUnverifiedStopBreaksBothSegmentsAndDoesNotCreateAnArea() async throws {
        let choices=[[item("甲公园")],[item("乙路口",address:"北京")],[item("丙展馆",31.212,121.47)]]
        let scene=MapScene(try map(),directions:offlineRoad,lookup:{ choices[$0-1] })
        scene.start()
        try await wait(scene)
        XCTAssertEqual(scene.places.count,2)
        XCTAssertEqual(scene.drawing.zones.count,0)
        XCTAssertTrue(scene.drawing.paths.isEmpty)
        XCTAssertTrue(scene.summary.contains("2/3"))
        let draft=TripSchedule(scene:scene)
        XCTAssertTrue(draft.visits.allSatisfy { $0.start != nil })
        XCTAssertEqual(draft.visits.compactMap { $0.reserve?.reason },[.place,.place])
        XCTAssertEqual(draft.reservedMinutes,40)
        scene.show(.all)
        XCTAssertEqual(scene.drawing.zones.count,1)
    }

    @MainActor func testOnlyFailedLookupsAreRetried() async throws {
        let items=[item("甲公园"),item("乙路口",31.204),item("丙展馆",31.212,121.47)]
        var calls=[Int]()
        let scene=MapScene(try map(),directions:offlineRoad,lookup:{ n in
            calls.append(n)
            if calls.count<4 && n==3 { throw URLError(.notConnectedToInternet) }
            return [items[n-1]]
        })
        scene.start()
        try await wait(scene)
        XCTAssertEqual(scene.failed,[3])
        XCTAssertEqual(scene.drawing.paths.count,1)
        scene.retry()
        try await wait(scene)
        XCTAssertEqual(calls,[1,2,3,3])
        XCTAssertEqual(scene.drawing.paths.count,2)
        XCTAssertTrue(scene.failed.isEmpty)
    }
}
