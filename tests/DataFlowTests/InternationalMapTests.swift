import MapKit
import XCTest
@testable import DataFlow

final class InternationalMapTests:XCTestCase {
    private let city=WorldCity(name:"Manchester",region:"GB",zone:"Europe/London",lat:53.48,lon:-2.24)

    private func pin(_ number:Int,zone:String="Europe/London",lat:Double=53.48,origin:String="wiki")->WorldResult.Place {
        .init(number:number,name:number==1 ? "Manchester Art Gallery" : "Manchester Central Library",
              address:"Manchester, United Kingdom",zone:zone,origin:origin,lat:lat,lon:number==1 ? -2.24 : -2.245)
    }
    private func info(_ locality:String="曼彻斯特")->Insight {
        let rows=["曼彻斯特美术馆","Central Library"].map { label in
            Insight.Row(label:label,text:"",date:nil,value:nil,locality:locality,sources:[],cells:nil)
        }
        return Insight(routes:[.init(label:"老城",stops:[1,2],mode:"walk")],areas:[],kind:"map",
                       title:"路线",summary:"",rows:rows,columns:nil,followups:[])
    }

    @MainActor private func settle(_ map:MapScene) async throws {
        let begin=ContinuousClock.now
        while map.resolving || map.routing {
            if begin.duration(to:.now) > .seconds(2) { throw FlowError("查询未结束") }
            try await Task.sleep(for:.milliseconds(5))
        }
    }
    @MainActor private func road(_ leg:MapLeg,_ a:MKMapItem,_ b:MKMapItem) async throws -> RoadSection? {
        let points=[a.location.coordinate,b.location.coordinate]
        return .init(name:"测试路段",line:MKPolyline(coordinates:points,count:2),distance:380,seconds:325)
    }

    func testRejectWrongCityTimeZoneAndUnverifiedPin() throws {
        XCTAssertTrue(city.valid)
        XCTAssertFalse(WorldCity(name:"上海",region:"CN",zone:"Asia/Shanghai",lat:31,lon:121).valid)
        XCTAssertFalse(WorldCity(name:"Somewhere",region:"",zone:"UTC",lat:30,lon:120).valid)
        XCTAssertEqual(pin(1).item(in:city)?.timeZone?.identifier,"Europe/London")
        XCTAssertNil(pin(1,zone:"Asia/Shanghai").item(in:city))
        XCTAssertNil(pin(1,lat:39.8).item(in:city))
        XCTAssertNil(pin(1,lat:.nan).item(in:city))
        XCTAssertNil(pin(1,origin:"model").item(in:city))
        XCTAssertNotNil(pin(1,origin:"osm").item(in:city))
    }

    @MainActor func testFirstPassPublishesCityAndExactPinsBeforeTranslatedNames() async throws {
        var phases=[[Int]]()
        var firstVisible=false
        var map:MapScene!
        let lookup=WorldLookup(areas:{ names in
            XCTAssertEqual(names,["曼彻斯特"])
            return ["曼彻斯特":self.city]
        },places:{ questions,first in
            phases.append(questions.map(\.number).sorted())
            XCTAssertEqual(map.worldCenter?.name,"Manchester")
            XCTAssertTrue(questions.allSatisfy { $0.queries==[$0.name] && $0.candidates.isEmpty })
            if first {
                return .init(pins:[self.pin(2),self.pin(7),self.pin(1,lat:31.23)],offline:false)
            }
            firstVisible=map.places.count==1 && map.places[2] != nil && map.places[1]==nil
            return .init(pins:[self.pin(1)],offline:false)
        })
        map=MapScene(info(),directions:road,world:lookup,lookup:{ _ in
            XCTFail("国际地点不应回到未限制区域的搜索")
            return []
        })
        map.start()
        try await settle(map)
        XCTAssertEqual(phases,[[1,2],[1]])
        XCTAssertTrue(firstVisible)
        XCTAssertEqual(map.international,[1,2])
        XCTAssertEqual(map.drawing.paths.count,1)
        XCTAssertEqual(map.places[1]?.name,"Manchester Art Gallery")
        XCTAssertTrue(map.ready)
        let other=MapScene(info(),directions:road,world:lookup)
        other.reuse(map,originals:[1:1,2:2])
        other.start()
        try await settle(other)
        XCTAssertEqual(other.international,[1,2])
        XCTAssertEqual(other.worldCenter?.zone,"Europe/London")
        XCTAssertEqual(other.currentLegs.count,1)
        XCTAssertEqual(phases.count,2)
        map.cancel()
        map=nil
    }

    @MainActor func testCityStillDisplaysWhenPinsFailAndRetryUsesRealPlacesOnly() async throws {
        var online=false
        let lookup=WorldLookup(areas:{ _ in ["曼彻斯特":self.city] },places:{ _,_ in
            if !online { throw FlowError("断网") }
            return .init(pins:[self.pin(1),self.pin(2)],offline:false)
        })
        let map=MapScene(info(),directions:road,world:lookup)
        map.start()
        try await settle(map)
        XCTAssertEqual(map.worldCenter?.region,"GB")
        XCTAssertTrue(map.places.isEmpty)
        XCTAssertEqual(map.failed,[1,2])
        XCTAssertTrue(map.drawing.paths.isEmpty)
        online=true
        map.retry()
        try await settle(map)
        XCTAssertEqual(map.places.count,2)
        XCTAssertEqual(map.drawing.paths.count,1)
        XCTAssertTrue(map.failed.isEmpty)
    }

    @MainActor func testDomesticQueriesStayOnLocalMapKitFlow() async throws {
        var asked=[Int]()
        let lookup=WorldLookup(areas:{ _ in [:] },places:{ _,_ in
            XCTFail("不应向海外服务查询境内地点")
            return .init(pins:[],offline:true)
        })
        let map=MapScene(info("连云港"),directions:road,world:lookup,lookup:{ n in asked.append(n);return [] })
        map.start()
        try await settle(map)
        XCTAssertEqual(Set(asked),[1,2])
        XCTAssertNil(map.worldCenter)
        XCTAssertTrue(map.international.isEmpty)
    }

    @MainActor func testDecodeRoadGeometryAndRejectOutOfAreaMissingOrReversedLine() throws {
        let first=try XCTUnwrap(pin(1).item(in:city))
        let second=try XCTUnwrap(pin(2).item(in:city))
        func decode(_ points:[[Double]])throws -> RoadSection? {
            let step:[String:Any]=["name":"Library Walk","distance":382.0,
                                   "maneuver":["type":"depart","modifier":"straight"]]
            let raw:[String:Any]=["code":"Ok","routes":[["distance":382.0,"duration":300.0,
                "geometry":["coordinates":points],"legs":[["summary":"Library Walk","steps":[step]]]]]]
            return try OverseasRoads.decode(JSONSerialization.data(withJSONObject:raw),
                       leg:MapLeg(from:1,to:2,mode:"walk"),from:first,to:second)
        }
        let start=[-2.24,53.48], middle=[-2.242,53.481], finish=[-2.245,53.48]
        let okay=try XCTUnwrap(decode([start,middle,finish]))
        XCTAssertEqual(okay.line.pointCount,3)
        XCTAssertEqual(okay.minutes,5)
        XCTAssertEqual(okay.steps.first?.instruction,"出发，沿Library Walk前行")
        XCTAssertNil(try decode([finish,middle,start]))
        XCTAssertNil(try decode([start,[120.2,32.0]]))
        XCTAssertNil(try decode([start,[-2.5,300],finish]))
        XCTAssertNil(try decode([start]))
    }
}
