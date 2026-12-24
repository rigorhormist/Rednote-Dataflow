import MapKit
import XCTest
@testable import DataFlow

final class TripScheduleTests:XCTestCase {
    private func road(minutes:Int=15)->RoadSection {
        let locations=[CLLocationCoordinate2D(latitude:38.92,longitude:121.64),
                       CLLocationCoordinate2D(latitude:38.92,longitude:121.65)]
        return RoadSection(name:"示例",line:MKPolyline(coordinates:locations,count:locations.count),
                           distance:1240,seconds:Double(minutes*60))
    }
    private func visits()->[TripSchedule.Visit] {
        var seed=[TripSchedule.Visit(id:0,number:1,name:"老街",stay:80),
                  TripSchedule.Visit(id:1,number:2,name:"美术馆",stay:60),
                  TripSchedule.Visit(id:2,number:3,name:"公园",stay:75,target:940,sunset:1000)]
        seed[0].leg=MapLeg(from:1,to:2,mode:"walk")
        seed[0].road=road()
        seed[1].leg=MapLeg(from:2,to:3,mode:"drive")
        seed[1].road=road(minutes:20)
        return seed
    }
    func testAutomaticStartFitsSunsetMealAndRoadsExactly() {
        let day=TripSchedule(seed:visits(),preferred:520,anchors:[2:940],settings:ScheduleSettings(),finish:990)
        XCTAssertEqual(day.visits.last?.start,940)
        XCTAssertEqual(day.visits.reduce(0){ $0+$1.afterTravel.count },0)
        XCTAssertEqual(day.visits.flatMap(\.breaks).map(\.title),["午餐"])
        XCTAssertEqual(day.start,715)
        XCTAssertEqual(day.end,1015)
        XCTAssertEqual(day.visits[1].buffer,5)
        XCTAssertEqual(day.total,300)
        XCTAssertEqual(day.visits.map(\.stay),[80,60,75])
        XCTAssertTrue(day.warnings.last?.contains("晚 25 分钟")==true)
        for (a,b) in zip(day.visits,day.visits.dropFirst()) { XCTAssertEqual(a.travelEnd,b.start) }
    }
    func testConflictsStayVisibleAndUnresolvedTransferUsesAnExplicitAllowance() {
        var settings=ScheduleSettings(start:480)
        var seed=visits()
        let early=TripSchedule(seed:seed,preferred:550,anchors:[2:940],settings:settings,finish:nil)
        XCTAssertEqual(early.start,480)
        XCTAssertFalse(early.warnings.isEmpty)
        XCTAssertEqual(early.suggestedDeparture,715)
        XCTAssertEqual(early.visits[1].afterTravel.last?.end,early.visits[2].start)
        settings.start=990
        let late=TripSchedule(seed:seed,preferred:550,anchors:[2:940],settings:settings,finish:1200)
        XCTAssertTrue(late.warnings.contains { $0.contains("错过日落") })
        XCTAssertTrue(late.warnings.contains { $0.contains("预计晚到") })
        seed[0].road=nil
        let missing=TripSchedule(seed:seed,preferred:550,anchors:[2:940],settings:settings,finish:1200)
        XCTAssertNotNil(missing.end)
        XCTAssertEqual(missing.visits[0].breaks.map(\.title),["晚餐"])
        XCTAssertEqual(missing.visits[1].start,990+80+45+20)
        XCTAssertEqual(missing.visits[2].start,missing.visits[1].travelEnd)
        XCTAssertEqual(missing.visits[0].travelMinutes,20)
        XCTAssertEqual(missing.visits[0].reserve?.reason,.place)
        XCTAssertNil(missing.visits[0].road)
        XCTAssertEqual(missing.visits.map(\.estimatedArrival),[false,true,true])
        XCTAssertTrue(missing.warnings.contains { $0.contains("错过日落") })
    }
    func testKnownMealsAreNotDuplicated() {
        var seed=visits()
        seed[2].sunset=nil;seed[2].target=nil
        let day=TripSchedule(seed:seed,preferred:670,anchors:[:],settings:ScheduleSettings(start:660),
                             finish:nil,meals:[1])
        XCTAssertTrue(day.visits.flatMap(\.breaks).isEmpty)
        XCTAssertTrue(day.warnings.isEmpty)
    }
    func testSunsetAndCivilTime() throws {
        let cal=Calendar(identifier:.gregorian)
        let zone=try XCTUnwrap(TimeZone(identifier:"Asia/Shanghai"))
        let date=try XCTUnwrap(cal.date(from:DateComponents(year:2026,month:12,day:21,hour:12)))
        let sunset=try XCTUnwrap(TripClock.sunset(day:date,location:.init(latitude:38.87,longitude:121.61),zone:zone))
        XCTAssertTrue((990...1000).contains(sunset))
        XCTAssertNil(TripClock.sunset(day:date,location:.init(latitude:88,longitude:10),zone:zone))
        XCTAssertNil(TripClock.minutes("24:00"))
        XCTAssertNil(TripClock.minutes("18:60"))
        XCTAssertEqual(TripClock.label(1451),"次日 00:11")
        XCTAssertEqual(TripClock.isoDate(date),"2026-12-21")
    }
    func testActualSkyFollowsSeasonLocalTimeAndSolarElevation() throws {
        let cal=Calendar(identifier:.gregorian)
        let zone=try XCTUnwrap(TimeZone(identifier:"Asia/Shanghai"))
        let day=try XCTUnwrap(cal.date(from:DateComponents(year:2026,month:12,day:21,hour:12)))
        let point=CLLocationCoordinate2D(latitude:38.87,longitude:121.61)
        let winter=try XCTUnwrap(TripClock.daylight(day:day,location:point,zone:zone))
        let summer=winter.offset(-183)
        let rise=try XCTUnwrap(winter.sunrise),set=try XCTUnwrap(winter.sunset)
        XCTAssertTrue((424...432).contains(rise))
        XCTAssertTrue((990...1000).contains(set))
        XCTAssertEqual(winter.elevation(minute:rise),-0.833,accuracy:0.15)
        XCTAssertEqual(winter.elevation(minute:set),-0.833,accuracy:0.15)
        XCTAssertEqual(winter.elevation(minute:720),27.7,accuracy:0.35)
        XCTAssertLessThan(winter.elevation(minute:1020),-4)
        XCTAssertGreaterThan(try XCTUnwrap(summer.sunset),set+100)
        XCTAssertLessThan(try XCTUnwrap(summer.sunrise),rise-80)
        XCTAssertGreaterThan(summer.elevation(minute:720),70)
        let polar=try XCTUnwrap(TripClock.daylight(day:day,location:.init(latitude:88,longitude:120),zone:zone))
        XCTAssertNil(polar.sunset)
        XCTAssertNil(polar.sunrise)
        XCTAssertLessThan(polar.elevation(minute:720),0)
        XCTAssertGreaterThan(polar.offset(-183).elevation(minute:0),0)
        XCTAssertNil(TripClock.daylight(day:day,location:.init(latitude:110,longitude:100),zone:zone))
    }

    func testSkyRibbonSpansLastStayAndPositionsEventsOnBothAxes() throws {
        let day=try XCTUnwrap(TripMonth.calendar.date(from:DateComponents(year:2026,month:12,day:21,hour:12)))
        let zone=try XCTUnwrap(TimeZone(identifier:"Asia/Shanghai"))
        let sky=try XCTUnwrap(TripClock.daylight(day:day,location:.init(latitude:38.87,longitude:121.61),zone:zone))
        let rise=try XCTUnwrap(sky.sunrise),set=try XCTUnwrap(sky.sunset)
        let visits=[
            TripSchedule.Visit(id:0,number:1,name:"港口",start:rise-30,stay:60,daylight:sky),
            TripSchedule.Visit(id:1,number:2,name:"老街",start:rise+90,stay:120,daylight:sky),
            TripSchedule.Visit(id:2,number:3,name:"海滩",start:set-60,stay:90,daylight:sky)
        ]
        XCTAssertEqual(visits.first?.sunrise,rise)
        XCTAssertEqual(visits.last?.visibleSunset,set)
        for offsets:[CGFloat] in [[0,200,400,600],[0,145,275,401]] {
            let ribbon=SkyRibbon(visits:visits,offsets:offsets)
            XCTAssertEqual(ribbon.samples.first?.offset,0)
            XCTAssertEqual(ribbon.samples.last?.offset,offsets.last)
            XCTAssertEqual(ribbon.samples.map(\.offset),ribbon.samples.map(\.offset).sorted())
            XCTAssertEqual(ribbon.events.map(\.rising),[true,false])
            XCTAssertEqual(ribbon.events[0].offset,offsets[1]/4,accuracy:0.1)
            XCTAssertEqual(ribbon.events[1].offset,offsets[2]+(offsets[3]-offsets[2])*2/3,accuracy:0.1)
        }
        let short=SkyRibbon(visits:visits,offsets:[0,145,275,326])
        let dusk=try XCTUnwrap(short.events.last)
        XCTAssertFalse(dusk.rising)
        XCTAssertLessThan(dusk.offset+dusk.radius,322)
        XCTAssertGreaterThan(dusk.radius,5)
        let morning=TripSchedule.Visit(id:0,number:1,name:"海滩",start:1425,stay:500,daylight:sky)
        XCTAssertEqual(morning.sunrise,1440+(sky.offset(1).sunrise ?? -1))
        let unknown=TripSchedule.Visit(id:0,number:1,name:"未知",start:rise-30,stay:60)
        XCTAssertTrue(SkyRibbon(visits:[unknown],offsets:[0,200]).events.isEmpty)
        XCTAssertTrue(SkyRibbon(visits:visits,offsets:[0,1]).samples.isEmpty)
    }

    func testMonthGridIncludesLeapDayMondayFirstAndYearChanges() throws {
        let calendar=TripMonth.calendar
        let date=try XCTUnwrap(calendar.date(from:DateComponents(year:2024,month:2,day:29,hour:12)))
        let grid=TripMonth(containing:date)
        XCTAssertEqual(grid.title,"2024年2月")
        XCTAssertEqual(grid.days.filter(grid.includes).count,29)
        XCTAssertEqual(grid.days.count%7,0)
        XCTAssertEqual(calendar.component(.weekday,from:try XCTUnwrap(grid.days.first)),2)
        XCTAssertEqual(calendar.component(.weekday,from:try XCTUnwrap(grid.days.last)),1)
        XCTAssertTrue(grid.days.contains(date))
        XCTAssertEqual(TripMonth(containing:grid.change(-2)).title,"2023年12月")
        XCTAssertEqual(TripMonth(containing:grid.change(11)).title,"2025年1月")
    }

    func testScrollHintHasAQuietIntervalAndNoJumpAtRepeat() {
        let start=ScrollCuePhase(elapsed:0)
        let middle=ScrollCuePhase(elapsed:1.65)
        let pause=ScrollCuePhase(elapsed:3.25)
        let next=ScrollCuePhase(elapsed:3.7)
        XCTAssertLessThan(start.sweep,0)
        XCTAssertGreaterThan(pause.sweep,1)
        XCTAssertGreaterThan(middle.drop,0.9)
        XCTAssertEqual(start.drop,0)
        XCTAssertEqual(pause.drop,0,accuracy:0.0001)
        XCTAssertEqual(start.sweep,next.sweep)
    }
    func testWholeAreaFoldsAndSingleGestureDoesNotFlipTwice() {
        var state=PlanPresentation()
        XCTAssertTrue(state.showingStops && !state.vertical)
        var wheel=PlanScrollGesture()
        func handle(_ y:CGFloat,_ offset:Double,_ top:Bool=true,momentum:Bool=false,x:CGFloat=0)->PlanScrollGesture.Action {
            wheel.handle(y:y,x:x,time:offset,precise:true,began:false,inertia:momentum,vertical:state.vertical,atTop:top)
        }
        XCTAssertEqual(handle(-1,1,x:45),.pass)
        XCTAssertEqual(handle(-8,1.1),.absorb)
        XCTAssertEqual(handle(-23,1.2),.showMap)
        state.orient(true)
        XCTAssertTrue(state.vertical && !state.showingStops)
        XCTAssertEqual(handle(60,1.38,momentum:true),.absorb)
        XCTAssertEqual(handle(-40,1.95),.pass)
        XCTAssertEqual(handle(45,2.1,false),.pass)
        XCTAssertEqual(handle(32,2.54),.showTimeline)
        state.orient(false)
        XCTAssertTrue(state.showingStops && !state.vertical)
    }
}
