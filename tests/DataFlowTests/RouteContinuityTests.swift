import MapKit
import XCTest
@testable import DataFlow

final class RouteContinuityTests:XCTestCase {
    private func point(_ name:String,_ north:Double,_ region:String="江苏省连云港市连云区")->MKMapItem {
        let pin=MKMapItem(location:CLLocation(latitude:34.7+north/111_000,longitude:119.45),
                          address:MKAddress(fullAddress:region,shortAddress:nil))
        pin.name=name
        pin.timeZone=TimeZone(identifier:"Asia/Shanghai")
        return pin
    }

    private func path(_ a:MKMapItem,_ b:MKMapItem,_ minutes:Int) -> RoadSection {
        let coords=[a.location.coordinate,b.location.coordinate]
        return RoadSection(name:"示例路",line:MKPolyline(coordinates:coords,count:2),
                           distance:a.location.distance(from:b.location),seconds:Double(minutes*60),
                           steps:[.init(instruction:"到达目的地",metres:0)])
    }

    private var info:Insight {
        let rows=["东连岛游客中心","大沙湾","苏马湾","西连岛海鲜市集","堤头灯塔"].map {
            Insight.Row(label:$0,text:nil,date:nil,value:nil,locality:"连云港",sources:["note"],cells:nil)
        }
        let visits:[Insight.Visit]=[.init(stay:20),.init(stay:125),.init(stay:85),
                                   .init(stay:120,meal:true),.init(stay:90,beforeSunset:75)]
        let route=Insight.Route(label:"双湾与灯塔",stops:[1,2,3,4,5],mode:"drive",start:"09:30",visits:visits)
        return Insight(routes:[route],areas:[],kind:"map",title:"连岛",summary:"",rows:rows,columns:nil,followups:[])
    }
    private var pins:[MKMapItem] {
        [point("连岛景区游客中心",0),point("连岛景区大沙湾",2100),point("连岛景区苏马湾",5000),
         point("连岛海鲜大集",9000),point("堤头灯塔",10300)]
    }
    @MainActor private func settled(_ scene:MapScene) async throws {
        let deadline=ContinuousClock.now.advanced(by:.seconds(3))
        while scene.routing || scene.resolving {
            guard ContinuousClock.now<deadline else { throw FlowError("查询超时") }
            try await Task.sleep(for:.milliseconds(5))
        }
    }

    func testFacilityNamesNeedIndependentLocalEvidence() throws {
        let sites=pins
        let stop=point("连岛景区游客中心",250)
        stop.pointOfInterestCategory = .publicTransport
        let invalid=[stop,point("连岛景区游客中心停车场",1),point("连岛景区游客中心(东门)",2),
                     point("西连岛景区游客中心",9),point("东连岛游客中心",12,"安徽省合肥市")]
        let valid=PlaceMatching.candidates(invalid+[sites[0]],locality:"连云港")
        let centre=PlaceMatching.matches(valid,name:"东连岛游客中心")
        XCTAssertEqual(centre.count,1)
        XCTAssertNil(PlaceMatching.best(valid,name:"东连岛游客中心"))
        XCTAssertEqual(PlaceMatching.alternativeQuery("东连岛游客中心"),"连岛游客中心")
        XCTAssertNil(PlaceMatching.alternativeQuery("东连岛站"))
        let choices=PlaceMatching.matches([point("连岛海鲜大集一号店",0),sites[3]],name:"西连岛海鲜市集")
        XCTAssertEqual(choices.count,1)
        let route=try XCTUnwrap(info.routes)
        let related=PlaceMatching.matches([sites[1]],name:"大沙湾")
        let far=PlaceMatching.matches([point("连岛景区大沙湾",50_000)],name:"大沙湾")
        let other=PlaceMatching.matches([point("大沙湾",100)],name:"大沙湾")
        for neighbor in [far,other,choices] {
            XCTAssertNil(PlaceMatching.resolve([1:centre,2:neighbor],routes:route)[1])
        }
        XCTAssertTrue(PlaceMatching.resolve([1:centre,2:related],routes:route)[1]===sites[0])
        let exact=point("东连岛游客中心",1000)
        XCTAssertTrue(PlaceMatching.best(valid+[exact],name:"东连岛游客中心")===exact)
    }

    func testBoundedApproachCannotPassAsACompleteRoute() throws {
        let a=point("起点",0),b=point("终点",1500)
        let part=try XCTUnwrap(path(a,point("路尽头",1060),4).checked(from:a,to:b,driving:true))
        XCTAssertFalse(part.connects(a,b,driving:true))
        XCTAssertEqual(try XCTUnwrap(part.terminalGap),440,accuracy:5)
        XCTAssertTrue(part.steps.isEmpty)
        XCTAssertNil(path(a,point("不相关",650),5).checked(from:a,to:b,driving:true))
        XCTAssertNil(path(point("偏离",300),b,4).checked(from:a,to:b,driving:true))
        XCTAssertNil(path(a,point("只走一小段",180),5).checked(from:a,to:point("较近",500),driving:true))
        XCTAssertNil(RoadSection.preferred([part,path(a,b,15)])?.terminalGap)
        XCTAssertEqual(RoadSection.preferred([part,path(a,b,15)])?.minutes,15)
    }

    @MainActor func testSavedSunsetPlanHasNoHolesAndKeepsTheVerifiedPathOnRetry() async throws {
        let stops=pins
        var attempts=0
        let scene=MapScene(info,directions:{ leg,a,b in
            if leg.from==4 {
                attempts+=1
                if attempts==1 {
                    return self.path(a,self.point("渔港路",9860),4).checked(from:a,to:b,driving:true)
                }
                if attempts==2 { throw URLError(.notConnectedToInternet) }
                return self.path(a,b,7)
            }
            return self.path(a,b,[7,15,15][leg.from-1])
        },lookup:{ [stops[$0-1]] })
        let zone=try XCTUnwrap(TimeZone(identifier:"Asia/Shanghai"))
        let day=try XCTUnwrap(Calendar(identifier:.gregorian).date(from:DateComponents(year:2026,month:12,day:23,hour:12)))
        let sunset=try XCTUnwrap(TripClock.sunset(day:day,location:stops[4].location.coordinate,zone:zone))
        let saved=SavedPlan(source:"source",route:try XCTUnwrap(info.routes?.first),map:info,settings:.init(day:day))
        scene.start()
        try await settled(scene)
        XCTAssertEqual(scene.places.count,5)
        XCTAssertEqual(scene.drawing.paths.count,4)
        let times=TripSchedule(scene:scene,settings:saved.adjusted())
        XCTAssertEqual(times.visits.map(\.stay),[20,125,85,120,90])
        XCTAssertEqual(times.visits.compactMap(\.travelMinutes),[12,20,20,24])
        XCTAssertTrue(times.visits.flatMap(\.breaks).isEmpty)
        XCTAssertTrue(times.visits.flatMap(\.afterTravel).isEmpty)
        XCTAssertEqual(times.reservedMinutes,15)
        XCTAssertEqual(times.visits.last?.start,sunset-75)
        XCTAssertEqual(times.end,sunset+15)
        XCTAssertEqual(times.total,516)
        XCTAssertEqual(times.visits[3].reserveInterval?.start,sunset-90)
        XCTAssertEqual(times.visits[3].reserveInterval?.end,times.visits[4].start)
        XCTAssertEqual(times.visits.map(\.estimatedArrival),[false,false,false,false,true])
        for (a,b) in zip(times.visits,times.visits.dropFirst()) { XCTAssertEqual(a.travelEnd,b.start) }
        let data=try XCTUnwrap(saved.material(times)["visits"] as? [[String:Any]])
        XCTAssertEqual(data[3]["travel"] as? Int,24)
        XCTAssertEqual(data[3]["reserveMinutes"] as? Int,15)
        XCTAssertEqual(data[3]["reserveReason"] as? String,"access")
        XCTAssertEqual(data[4]["estimatedArrival"] as? Bool,true)
        XCTAssertTrue(scene.hasFailures)
        let line=try XCTUnwrap(scene.drawing.paths.last?.line)
        XCTAssertGreaterThan(line.points()[1].distance(to:MKMapPoint(stops[4].location.coordinate)),400)
        scene.retry()
        try await settled(scene)
        XCTAssertTrue(scene.drawing.paths.last?.line===line)
        XCTAssertEqual(TripSchedule(scene:scene,settings:saved.adjusted()).range,times.range)
        scene.retry()
        try await settled(scene)
        let complete=TripSchedule(scene:scene,settings:saved.adjusted())
        XCTAssertEqual(attempts,3)
        XCTAssertTrue(scene.ready)
        XCTAssertFalse(scene.hasFailures)
        XCTAssertEqual(complete.reservedMinutes,0)
        XCTAssertEqual(complete.start,(times.start ?? 0)+12)
        XCTAssertEqual(complete.end,times.end)
        XCTAssertFalse(complete.range.contains("≈"))
        XCTAssertEqual(complete.visits.last?.estimatedArrival,false)
    }
}
