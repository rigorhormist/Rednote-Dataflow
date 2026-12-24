import MapKit
import XCTest
@testable import DataFlow

final class PlaceSelectionTests:XCTestCase {
    private func point(_ name:String,_ north:Double=0,city:String="连云港市连云区")->MKMapItem {
        let result=MKMapItem(location:CLLocation(latitude:34.75+north/111_000,longitude:119.37),
                             address:MKAddress(fullAddress:city,shortAddress:nil))
        result.name=name
        return result
    }
    private func row(_ name:String,_ hint:String="")->Insight.Row {
        .init(label:name,text:hint,date:nil,value:nil,locality:"连云港",sources:["source"],cells:nil)
    }
    private func guide(_ rows:[Insight.Row])->Insight {
        let routes:[Insight.Route]=rows.count>1 ? [.init(label:"行程",stops:Array(1...rows.count),mode:"walk")] : []
        return Insight(routes:routes,areas:[],kind:"map",title:"路线",summary:"",rows:rows,columns:nil,followups:[])
    }
    @MainActor private func settle(_ scene:MapScene) async throws {
        let end=ContinuousClock.now.advanced(by:.seconds(3))
        while scene.resolving || scene.routing {
            guard ContinuousClock.now<end else { throw FlowError("未能完成定位") }
            try await Task.sleep(for:.milliseconds(5))
        }
    }

    @MainActor func testHotelChoiceUsesPublicEvidenceAndBothNeighborsThenRebuildsRoads() async throws {
        var hotel=row("VOCO","紧邻在海一方公园，先寄存行李。")
        hotel.details=[.init(label:"花园",minutes:5,sources:["public"]),.init(label:"私人约会",minutes:10)]
        let guide=guide([row("连云港东站"),hotel,row("连岛"),row("陈家海鲜（在海一方店）")])
        let a=point("连云港东站",2500),b=point("连岛",4800),park=point("在海一方公园",50)
        let lobby=point("连云港海州湾VOCO酒店-大堂"),other=point("海州湾之星voco酒店",1200)
        let right=point("连云港海州湾VOCO酒店",750),food=point("陈家海鲜酒楼(在海一方店)",2100)
        let hits=["连云港东站":[a],"连岛":[b],"在海一方公园":[park],
                  "VOCO":[lobby,other,right,point("VOCO酒店",city:"上海")],
                  "陈家海鲜（在海一方店）":[point("陈家海鲜酒楼(水晶城店)"),food]]
        var asked=0,roads=[MapLeg]()
        let routing:MapScene.Routing = { leg,from,to in
            roads.append(leg)
            if leg.to==2 { XCTAssertTrue(to===right) }
            if leg.from==2 { XCTAssertTrue(from===right) }
            let coords=[from.location.coordinate,to.location.coordinate]
            return RoadSection(name:"路",line:MKPolyline(coordinates:coords,count:2),distance:500,seconds:300)
        }
        let selector:PlaceSelector = { requests in
            asked+=1
            XCTAssertEqual(requests.map(\.number),[2,4])
            let pick=try XCTUnwrap(requests.first)
            XCTAssertEqual(pick.neighbors.map(\.relation),["landmark","before","after"])
            XCTAssertEqual(pick.neighbors.map(\.name),["在海一方公园","连云港东站","连岛"])
            XCTAssertEqual(pick.candidates.map(\.name),[other.name!,right.name!])
            XCTAssertEqual(pick.candidates.last?.distances.count,3)
            let distance=try XCTUnwrap(pick.candidates.last?.distances[0])
            XCTAssertEqual(distance,700,accuracy:5)
            XCTAssertTrue(pick.hints.contains("花园"))
            XCTAssertFalse(pick.hints.contains("私人约会"))
            XCTAssertEqual(requests.last?.candidates.map(\.name),[food.name!])
            return [.init(number:4,choice:1,keywords:[]),.init(number:2,choice:2,keywords:[])]
        }
        let scene=MapScene(guide,directions:routing,selector:selector,keywordSearch:{ city,word in
            XCTAssertEqual(city,"连云港")
            return try XCTUnwrap(hits[word])
        })
        scene.start()
        try await settle(scene)
        XCTAssertTrue(scene.places[2]===right)
        XCTAssertTrue(scene.places[4]===food)
        XCTAssertEqual(scene.verified,[2,4])
        XCTAssertEqual(scene.drawing.paths.count,3)
        XCTAssertEqual(roads.count,3)
        XCTAssertEqual(asked,1)
        XCTAssertTrue(scene.ready)
        let copy=MapScene(guide,selector:{ _ in XCTFail("复用不应再核对");return [] },
                          keywordSearch:{ _,_ in XCTFail("复用不应再搜索");return [] })
        copy.reuse(scene,originals:[1:1,2:2,3:3,4:4])
        copy.start()
        try await settle(copy)
        XCTAssertTrue(copy.places[2]===right)
        XCTAssertEqual(copy.verified,scene.verified)
        XCTAssertEqual(copy.drawing.paths.count,3)
    }

    @MainActor func testEmptyThenAlternateNameIsCheckedAgainstOriginalAndRealBranch() async throws {
        let label="陈家海鲜（在海一方店）"
        let food=point("陈家海鲜酒楼(在海一方店)")
        var searches=[String](),rounds=0
        let scene=MapScene(guide([row(label)]),selector:{ batch in
            rounds+=1
            let q=try XCTUnwrap(batch.first)
            XCTAssertEqual(q.name,label)
            XCTAssertEqual(q.queries,searches)
            if rounds==1 {
                XCTAssertTrue(q.candidates.isEmpty)
                return [.init(number:1,choice:0,keywords:["陈家海鲜酒楼","陈家海鲜"])]
            }
            XCTAssertEqual(q.candidates.map(\.name),[food.name!])
            return [.init(number:1,choice:1,keywords:[])]
        },keywordSearch:{ _,word in
            searches.append(word)
            if word==label { return [] }
            return [self.point("陈家海鲜酒楼(港口店)"),self.point("陈家海鲜酒楼(在海一方店)",city:"大连市"),food]
        })
        scene.start()
        try await settle(scene)
        XCTAssertEqual(searches,[label,"陈家海鲜酒楼"])
        XCTAssertEqual(rounds,2)
        XCTAssertTrue(scene.places[1]===food)
        XCTAssertTrue(scene.failed.isEmpty)
    }

    @MainActor func testNoRetryLoopOrUntrustedKeywordAndNoInventedPin() async throws {
        var queries=[String]()
        let scene=MapScene(guide([row("VOCO","入住酒店")]),selector:{ batch in
            XCTAssertEqual(batch.first?.candidates.count,0)
            return [.init(number:1,choice:0,keywords:["voco","VOCO 123456789","陌生地点","VOCO酒店","VOCO 宾馆"])]
        },keywordSearch:{ _,word in
            queries.append(word)
            return []
        })
        scene.start()
        try await settle(scene)
        XCTAssertEqual(queries,["VOCO","VOCO酒店","VOCO 宾馆"])
        XCTAssertEqual(scene.failed,[1])
        XCTAssertEqual(scene.locationStatus(1),"地图暂无结果")
        XCTAssertTrue(scene.drawing.points.isEmpty)
    }

    @MainActor func testSuggestedFacilityNeedsIndependentAnchorAndOnePass() async throws {
        let label="东连岛游客中心"
        let centre=point("连岛景区游客中心"),beach=point("连岛景区大沙湾",900)
        let bus=point("连岛景区游客中心",100)
        bus.pointOfInterestCategory = .publicTransport
        let guide=guide([row(label),row("大沙湾")])
        var calls=0,queries=[String]()
        let scene=MapScene(guide,directions:{ _,_,_ in nil },selector:{ _ in
            calls+=1
            return [.init(number:1,choice:0,keywords:["东连岛游客服务中心","连岛景区游客中心"])]
        },keywordSearch:{ _,word in
            queries.append(word)
            if word=="大沙湾" { return [beach] }
            if word=="连岛景区游客中心" { return [centre] }
            return [bus]
        })
        scene.start()
        try await settle(scene)
        XCTAssertEqual(queries,[label,"大沙湾","东连岛游客服务中心","连岛景区游客中心"])
        XCTAssertEqual(calls,1)
        XCTAssertTrue(scene.places[1]===centre)
        let alone=MapScene(self.guide([row(label)]),selector:{ _ in
            [.init(number:1,choice:1,keywords:[])]
        },keywordSearch:{ _,_ in [centre] })
        alone.start()
        try await settle(alone)
        XCTAssertTrue(alone.places.isEmpty)
        XCTAssertEqual(alone.failed,[1])
    }

    @MainActor func testExplicitRejectionStaysRejectedAcrossRepeatsAndOfflineFallback() async throws {
        var calls=0
        let label="花果山"
        let scene=MapScene(guide([row(label)]),selector:{ batch in
            calls+=1
            if calls==1 {
                return [.init(number:1,choice:0,keywords:["花果山景区","花果山景点"])]
            }
            XCTAssertTrue(batch[0].candidates.isEmpty)
            throw URLError(.notConnectedToInternet)
        },keywordSearch:{ _,_ in
            [self.point(label),self.point("花果山风景区")]
        })
        scene.start()
        try await settle(scene)
        XCTAssertEqual(calls,1)
        XCTAssertEqual(scene.failed,[1])
        XCTAssertTrue(scene.places.isEmpty)
        XCTAssertEqual(scene.locationStatus(1),"未能确认地点")
    }

    @MainActor func testCliUnavailableUsesLocalRulesAndSkipsRepeatedCalls() async throws {
        let label="陈家海鲜（在海一方店）",restaurant=point("陈家海鲜（在海一方店）")
        var calls=0
        let scene=MapScene(guide([row(label)]),selector:{ _ in
            calls+=1
            throw URLError(.timedOut)
        },keywordSearch:{ _,word in word=="陈家海鲜" ? [restaurant] : [] })
        scene.start()
        try await settle(scene)
        XCTAssertEqual(calls,1)
        XCTAssertTrue(scene.places[1]===restaurant)
    }

    @MainActor func testNetworkErrorIsNotMisreportedAsNoResults() async throws {
        var lookups=0
        let scene=MapScene(guide([row("东门口")]),selector:{ _ in
            XCTFail("网络故障没有地点候选");return []
        },keywordSearch:{ _,word in
            lookups+=1
            if lookups==1 { throw URLError(.timedOut) }
            return [self.point(word)]
        })
        scene.start()
        try await settle(scene)
        XCTAssertEqual(scene.locationStatus(1),"地图暂不可用")
        scene.retry()
        try await settle(scene)
        XCTAssertTrue(scene.failed.isEmpty)
        XCTAssertEqual(scene.places.count,1)
        XCTAssertEqual(lookups,2)
    }

    @MainActor func testCancelledSelectionCannotChangeAReopenedMap() async throws {
        let first=point("VOCO大酒店"),second=point("VOCO海湾酒店")
        var waiting:CheckedContinuation<Void,Never>?
        var rounds=0
        let scene=MapScene(guide([row("VOCO")]),selector:{ _ in
            rounds+=1
            if rounds==1 {
                await withCheckedContinuation { waiting=$0 }
                return [.init(number:1,choice:1,keywords:[])]
            }
            return [.init(number:1,choice:2,keywords:[])]
        },keywordSearch:{ _,_ in [first,second] })
        scene.start()
        for _ in 0..<100 where waiting==nil { try await Task.sleep(for:.milliseconds(5)) }
        let pending=try XCTUnwrap(waiting)
        XCTAssertTrue(scene.places.isEmpty)
        XCTAssertTrue(scene.failed.isEmpty)
        XCTAssertEqual(scene.summary,"Codex 正在核对地点")
        scene.cancel()
        scene.start()
        try await settle(scene)
        pending.resume()
        try await Task.sleep(for:.milliseconds(20))
        XCTAssertEqual(rounds,2)
        XCTAssertTrue(scene.places[1]===second)
        XCTAssertFalse(scene.resolving)
    }

    func testGatesStationsBranchesAndStreetNamesAreNotInterchangeable() {
        let street=point("古城",city:"江苏省南京市连云港路")
        XCTAssertTrue(PlaceMatching.candidates([street],locality:"连云港").isEmpty)
        let east=point("东关街东门"),north=point("东关街（北门）")
        var gate=PlaceTrial(number:1,row:row("东关街北入口"))
        gate.add([east,point("东关街"),north],query:gate.row.label)
        XCTAssertEqual(gate.choices.count,1)
        XCTAssertTrue(gate.local.first?.item===north)
        XCTAssertTrue(gate.clear)
        XCTAssertEqual(PlaceMatching.alternativeQuery(gate.row.label),"东关街北门")
        var station=row("会议中心站")
        station.exit="C"
        var stop=PlaceTrial(number:2,row:station)
        let correct=point("会议中心(C口)")
        stop.add([point("会议中心站"),point("会议中心站(A口)"),correct],query:station.label)
        XCTAssertEqual(stop.choices.count,1)
        XCTAssertTrue(stop.choices.first?.item===correct)
        var branch=PlaceTrial(number:3,row:row("陈家海鲜（在海一方店）"))
        branch.add([point("陈家海鲜（在海一方东店）"),point("陈家海鲜（海州店）")],query:branch.row.label)
        XCTAssertTrue(branch.choices.isEmpty)
    }
}
