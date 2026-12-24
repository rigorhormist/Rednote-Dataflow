import Foundation
import MapKit

/// Times in the itinerary are minutes after local midnight. A date is retained
/// separately so the user can move a trip without changing its wall clock.
struct ScheduleSettings:Codable,Equatable {
    var day=Date()
    var start:Int?
    var finish:Int?
    var ignoreFinish=false
    var stays:[Int:Int]=[:]
    var locks=Set<Int>()
    var anchors:[Int:Int]=[:]
    var mealBreaks=true
    var mode:String?
}

enum TripClock {
    struct Daylight {
        let sunrise:Int?
        let sunset:Int?
        let noon:Double
        let base:Double
        let span:Double
        let day:Date
        let location:CLLocationCoordinate2D
        let zone:TimeZone

        /// Geometric altitude of the sun in degrees at a local wall time.
        func elevation(minute:Int)->Double {
            let angle=(Double(minute)-noon) * .pi / 720
            return asin(min(1,max(-1,base+span*cos(angle)))) * 180 / .pi
        }
        func offset(_ days:Int)->Self {
            guard days != 0,let next=Calendar(identifier:.gregorian).date(byAdding:.day,value:days,to:day) else { return self }
            return TripClock.daylight(day:next,location:location,zone:zone) ?? self
        }
    }
    static func minutes(_ text:String?) -> Int? {
        guard let text else { return nil }
        let parts=text.split(separator:":")
        guard parts.count==2,let h=Int(parts[0]),let m=Int(parts[1]),(0..<24).contains(h),(0..<60).contains(m) else { return nil }
        return h*60+m
    }
    static func label(_ minutes:Int?) -> String {
        guard let minutes,minutes>=0 else { return "待定" }
        let day=minutes/1440
        let prefix=day==0 ? "" : day==1 ? "次日 " : "第\(day+1)天 "
        return prefix+String(format:"%02d:%02d",(minutes/60)%24,minutes%60)
    }
    static func isoDate(_ date:Date) -> String {
        let parts=Calendar(identifier:.gregorian).dateComponents([.year,.month,.day],from:date)
        return String(format:"%04d-%02d-%02d",parts.year ?? 0,parts.month ?? 0,parts.day ?? 0)
    }
    static func sunset(day:Date,location:CLLocationCoordinate2D,zone:TimeZone) -> Int? {
        daylight(day:day,location:location,zone:zone)?.sunset
    }
    /// NOAA General Solar Position Calculations, zenith 90.833°. Use the
    /// destination's civil time, including the offset at each event.
    static func daylight(day:Date,location:CLLocationCoordinate2D,zone:TimeZone) -> Daylight? {
        guard CLLocationCoordinate2DIsValid(location) else { return nil }
        let base=Calendar(identifier:.gregorian)
        var calendar=base
        calendar.timeZone=zone
        var date=base.dateComponents([.year,.month,.day],from:day)
        date.hour=12
        guard let noon=calendar.date(from:date),
              let ordinal=calendar.ordinality(of:.day,in:.year,for:noon),
              let days=calendar.range(of:.day,in:.year,for:noon)?.count else { return nil }
        let year=2*Double.pi/Double(days)*(Double(ordinal-1)+0.25)
        let eq=229.18*(0.000075+0.001868*cos(year)-0.032077*sin(year)-0.014615*cos(2*year)-0.040849*sin(2*year))
        let dec=0.006918-0.399912*cos(year)+0.070257*sin(year)-0.006758*cos(2*year)+0.000907*sin(2*year)
            - 0.002697*cos(3*year)+0.00148*sin(3*year)
        let rad=Double.pi/180
        let lat=location.latitude*rad
        let baseHeight=sin(lat)*sin(dec),range=cos(lat)*cos(dec)
        let cosine=(cos(90.833*rad)-baseHeight)/range
        let solarNoon=720-4*location.longitude-eq
        func local(_ utcMinutes:Double)->Int? {
            let instant=noon.addingTimeInterval((utcMinutes-720)*60+Double(zone.secondsFromGMT(for:noon)))
            let minutes=Int((utcMinutes+Double(zone.secondsFromGMT(for:instant))/60).rounded())
            return (0..<1440).contains(minutes) ? minutes : nil
        }
        // The sun can stay above or below the horizon all day at high latitude.
        // Its height still varies, but there is no crossing to mark on the rail.
        let halfDay=abs(cosine)<=1 ? 4*acos(cosine)/rad : nil
        return Daylight(sunrise:halfDay.flatMap { local(solarNoon-$0) },
                        sunset:halfDay.flatMap { local(solarNoon+$0) },
                        noon:solarNoon+Double(zone.secondsFromGMT(for:noon))/60,
                        base:baseHeight,span:range,day:day,location:location,zone:zone)
    }
}

/// A scheduling allowance, never a road or an instruction to cross the gap.
/// A later successful lookup replaces it automatically.
struct TravelReserve:Equatable {
    enum Reason:String { case access, route, place }
    let reason:Reason
    let minutes:Int
    let gap:Double?

    init?(leg:MapLeg,road:RoadSection?,from:CLLocation?,to:CLLocation?) {
        // Small, conservative blocks make an uncertain end distinguishable
        // from the map's ETA. Include the boarding margin only once.
        func block(_ duration:Double)->Int {
            min(1440,max(5,Int(ceil(duration/5))*5))
        }
        if let road {
            guard let end=road.terminalGap else { return nil }
            reason = .access
            gap=end
            minutes=block(end/50+3)
        } else if let from,let to {
            reason = .route
            let direct=from.distance(from:to)
            gap=direct
            minutes=block(leg.mode=="drive" ? direct/280+5 : direct/50)
        } else {
            reason = .place
            gap=nil
            minutes=leg.mode=="drive" ? 30 : 20
        }
    }
    var title:String { (reason == .access ? "末段预留 " : "路上预留 ")+MapScene.duration(minutes) }
    var explanation:String {
        switch reason {
        case .access:
            return "导航终点距目的地直线约 "+MapScene.distance(((gap ?? 0)/10).rounded()*10)
        case .route: return "地图未返回完整路线，按两地直线距离预留时间"
        case .place: return "地点尚未定位，先为这段路留出时间"
        }
    }
}

struct TripSchedule {
    struct Interval:Identifiable {
        let title:String
        let start:Int
        let minutes:Int
        var end:Int { start+minutes }
        var id:Int { start }
        var range:String { TripClock.label(start)+" – "+TripClock.label(end) }
    }
    struct Visit:Identifiable {
        let id:Int  // A visit, unlike a pin, may recur in a loop.
        let number:Int
        let name:String
        var start:Int?
        var stay:Int
        var target:Int?
        var sunset:Int?
        var meal=false
        var daylight:TripClock.Daylight?
        func solarEvent(_ event:KeyPath<TripClock.Daylight,Int?>)->Int? {
            guard let start,let end,let daylight else { return nil }
            for day in (start/1440)...(end/1440) {
                if let time=daylight.offset(day)[keyPath:event] {
                    let value=time+1440*day
                    if (start...end).contains(value) { return value }
                }
            }
            return nil
        }
        var sunrise:Int? { solarEvent(\.sunrise) }
        var visibleSunset:Int? { sunset ?? solarEvent(\.sunset) }
        var end:Int? { start.map { $0+stay } }
        var breaks:[Interval]=[]
        var afterTravel:[Interval]=[]
        var leg:MapLeg?
        var road:RoadSection?
        var reserve:TravelReserve?
        var estimatedArrival=false
        var arrivalLabel:String { (estimatedArrival ? "≈" : "")+TripClock.label(start) }
        var timeRange:String { arrivalLabel+(stay==0 ? "" : " – "+TripClock.label(end)) }
        var travelStart:Int? { breaks.last?.end ?? end }
        var buffer:Int { road != nil ? leg?.boardingMinutes ?? 0 : 0 }
        var travelMinutes:Int? {
            if let road { return road.minutes+buffer+(reserve?.minutes ?? 0) }
            return reserve?.minutes
        }
        var travelEnd:Int? {
            guard let t=travelStart,let length=travelMinutes else { return nil }
            return t+length
        }
        var reserveInterval:Interval? {
            guard let reserve,let travelEnd else { return nil }
            return .init(title:reserve.title,start:travelEnd-reserve.minutes,minutes:reserve.minutes)
        }
    }
    let visits:[Visit]
    let warnings:[String]
    let suggestedDeparture:Int?
    let requestedFinish:Int?
    var start:Int? { visits.first?.start }
    var end:Int? { visits.last?.end }
    var reservedMinutes:Int { visits.reduce(0){ $0+($1.reserve?.minutes ?? 0) } }
    var total:Int? {
        guard let start,let end else { return nil }
        return end-start
    }
    var range:String {
        guard let start else { return "" }
        if let end { return TripClock.label(start)+" – "+(reservedMinutes>0 ? "≈" : "")+TripClock.label(end) }
        return TripClock.label(start)+" 出发"
    }

    static func baseline(_ row:Insight.Row,at index:Int,route:Insight.Route)->Int {
        if let visits=route.visits,visits.indices.contains(index) { return visits[index].stay }
        let title=row.label
        let context=route.option?.explanation ?? ""
        if index>0 && route.stops[index]==route.stops.first { return 0 }
        if title.hasSuffix("站") || title.hasSuffix("出口") { return 5 }
        if title.hasSuffix("入口") || title.hasSuffix("路口") { return 10 }
        if row.sunset==true { return 85 }
        if title.contains("博物馆") || title.contains("海洋馆") { return 90 }
        if title.contains("美术馆") || title.contains("艺术馆") { return 40 }
        if title.hasSuffix("桥") || title.hasSuffix("岭") { return 15 }
        if context.contains("徒步") { return 20 }
        if title.hasSuffix("广场") { return 40 }
        if title.hasSuffix("水城") || title.hasSuffix("沙滩") || title.hasSuffix("公园") { return 75 }
        if title.hasSuffix("街") || title.hasSuffix("路") {
            return context.contains("一天") ? (index==0 ? 85 : 45) : 25
        }
        return 40
    }

    @MainActor init(scene:MapScene,settings:ScheduleSettings?=nil) {
        let settings=settings ?? ScheduleSettings(day:scene.day,start:scene.departure)
        let route=scene.itinerary
        var targets=[Int:Int]()
        let legs=scene.currentLegs
        let seed:[Visit]=(route?.stops ?? []).enumerated().compactMap { i,n in
            guard let route,scene.all.contains(n) else { return nil }
            let row=scene.info.rows[n-1]
            let spec=route.visits.flatMap { $0.indices.contains(i) ? $0[i] : nil }
            let baseline=Self.baseline(row,at:i,route:route)
            let stay=settings.stays[i] ?? baseline
            let daylight=scene.places[n].flatMap {
                TripClock.daylight(day:settings.day,location:$0.location.coordinate,zone:$0.timeZone ?? .current)
            }
            var sun:Int?
            var anchor=settings.anchors[i] ?? TripClock.minutes(spec?.at)
            if let before=spec?.beforeSunset ?? (row.sunset==true ? 60 : nil) {
                sun=daylight?.sunset
                // Give extra time to the daylight part of the visit. Otherwise
                // extending a sunset stop simply pushes the whole trip later.
                let lead=min(stay,max(0,before+stay-baseline))
                if anchor==nil { anchor=sun.map { max(0,$0-lead) } }
            }
            targets[i]=anchor
            var visit=Visit(id:i,number:n,name:row.label,stay:stay,target:anchor,sunset:sun,meal:spec?.meal ?? false,daylight:daylight)
            if legs.indices.contains(i) {
                let leg=legs[i]
                visit.leg=leg
                visit.road=scene.segments[leg]
                visit.reserve=scene.reserve(for:leg)
            }
            return visit
        }
        let context=route?.option?.explanation ?? ""
        let preferred=TripClock.minutes(route?.start) ?? ((context.contains("午后") || context.contains("下午才")) ? 14*60 : 9*60+30)
        let finish=settings.ignoreFinish ? nil : settings.finish ?? TripClock.minutes(route?.finish)
        let meals=Set((route?.visits ?? []).enumerated().compactMap { $1.meal ? $0 : nil })
        self.init(seed:seed,preferred:preferred,anchors:targets,settings:settings,finish:finish,meals:meals)
    }

    init(seed input:[Visit],preferred:Int,anchors:[Int:Int],settings:ScheduleSettings,finish:Int?,meals:Set<Int>=[]) {
        requestedFinish=finish
        // A draft built before location lookups start has neither coordinates
        // nor a road. It still participates in the same scheduling pass.
        let seed=input.map { source in
            var visit=source
            if let leg=visit.leg,visit.reserve==nil,visit.road==nil || visit.road?.terminalGap != nil {
                visit.reserve=TravelReserve(leg:leg,road:visit.road,from:nil,to:nil)
            }
            return visit
        }
        // Always count the known road, any explicit allowance, breaks and
        // experiences separately. Do not silently shorten a locked visit.
        func layout(_ departure:Int,waitForAnchors:Bool) -> ([Visit],[String]) {
            var clock:Int?=departure
            var result=[Visit](),issues=[String]()
            var lunch=departure>=13*60,dinner=departure>=19*60
            var walking=0,estimated=false
            for (i,var visit) in seed.enumerated() {
                if let target=anchors[i],let current=clock,waitForAnchors {
                    if target>current && i>0 {
                        let gap=target-current
                        result[i-1].afterTravel.append(.init(title:visit.sunset==nil ? "提前抵达，等候入场" : "抵达后休息",
                                                           start:current,minutes:gap))
                        if gap>30 { issues.append("到\(visit.name)会早 \(MapScene.duration(gap))，可延后出发。") }
                        clock=target
                    } else if current>target+5 {
                        issues.append("\(visit.name)预计晚到 \(MapScene.duration(current-target))，目标为 \(TripClock.label(target))。")
                    }
                }
                visit.start=clock
                visit.estimatedArrival=estimated
                if let end=visit.end {
                    if let sunset=visit.sunset,let arrival=clock,arrival>sunset || end<sunset {
                        issues.append("\(visit.name)预计 \(TripClock.label(sunset)) 日落，当前停留时段会错过日落。")
                    }
                    let knownMeal=meals.contains(i)
                    if knownMeal {
                        if end>=11*60 && end<=15*60 { lunch=true }
                        if end>=17*60 && end<=21*60 { dinner=true }
                        walking=0
                    }
                    if visit.leg != nil,let travel=visit.travelMinutes {
                        let until=end+travel
                        let meal:String?
                        if !lunch && end>=11*60+30 && end<=14*60 && (until>=12*60 || end>=11*60+45) {
                            lunch=true;meal="午餐"
                        } else if !dinner && end>=17*60+30 && end<=20*60 && (until>=18*60 || end>=17*60+45) {
                            dinner=true;meal="晚餐"
                        } else { meal=nil }
                        if let meal,settings.mealBreaks,!meals.contains(i+1) {
                            visit.breaks.append(.init(title:meal,start:end,minutes:45))
                            walking=0
                        } else if walking>=80 && visit.stay<=25 {
                            visit.breaks.append(.init(title:"途中休息",start:end,minutes:10))
                            walking=0
                        }
                        walking=visit.leg?.mode=="walk" && visit.road != nil ? walking+travel : 0
                    }
                }
                clock=visit.travelEnd
                estimated = estimated || visit.reserve != nil
                result.append(visit)
            }
            return (result,issues)
        }
        // Fit the first appointment by working back through road time, meals
        // and stays. Re-evaluate meal boundaries instead of filling idle hours.
        var proposed=preferred
        if let first=anchors.keys.sorted().first,let target=anchors[first],seed.indices.contains(first) {
            var best:(Int,Int)?
            for departure in stride(from:max(0,target-14*60),through:target,by:5) {
                guard let at=layout(departure,waitForAnchors:false).0[first].start else { break }
                let cost=abs(at-target)+(at>target ? 5 : 0)
                if best==nil || cost<best!.1 { best=(departure,cost) }
            }
            proposed=best?.0 ?? preferred
            // Fit any residual minutes without generating a needless 1–4 min
            // pause. Recheck, since even a small shift can cross a meal boundary.
            if let at=layout(proposed,waitForAnchors:false).0[first].start {
                let exact=proposed+(target-at)
                if exact>=0,exact<=target,layout(exact,waitForAnchors:false).0[first].start==target {
                    proposed=exact
                }
            }
        }
        let start=settings.start ?? proposed
        let (entries,signals)=layout(start,waitForAnchors:true)
        var issues=signals
        if let finish,let end=entries.last?.end,end>finish {
            issues.append("保留所选体验，预计比 \(TripClock.label(finish)) 晚 \(MapScene.duration(end-finish)) 结束。")
        }
        if let end=entries.last?.end,end>=1440 { issues.append("预计跨日，请核对返程安排。") }
        self.visits=entries
        self.warnings=issues
        self.suggestedDeparture=anchors.isEmpty || abs(proposed-start)<=5 ? nil : proposed
    }
}
