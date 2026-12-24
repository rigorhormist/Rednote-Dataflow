import Foundation

struct PlanSuggestion:Codable,Equatable {
    struct Item:Codable,Equatable {
        let number:Int
        let stay:Int
        let advice:String
    }
    let summary:String
    let visits:[Item]
    var departure:Int?
    var overnight:String?
}

/// The saved snapshot keeps public place descriptions and source IDs. It has no
/// Post object, credentials, user location, coordinates or saved map geometry.
struct SavedPlan:Codable,Identifiable {
    let id:UUID
    let source:String
    let route:Insight.Route
    var title:String
    var stops:[Insight.Row] // One row for each visit, even on a round trip.
    var settings:ScheduleSettings
    var skipped=Set<Int>()
    var unchecked=[Int:Set<String>]()
    var preference=""
    var applied:PlanSuggestion?
    var updated=Date()

    init(source:String,route:Insight.Route,map:Insight,settings:ScheduleSettings) {
        self.id=UUID()
        self.source=source
        self.title=route.label
        self.stops=route.stops.map { map.rows[$0-1] }
        self.route=route
        self.settings=settings
        for (i,stop) in stops.enumerated() {
            var minutes=duration(i)
            for item in stop.details ?? [] {
                if minutes>=item.minutes { minutes-=item.minutes }
                else { unchecked[i,default:[]].insert(item.label) }
            }
        }
    }
    var active:[Int] { stops.indices.filter { !skipped.contains($0) } }
    var map:Insight {
        // Keep repeated visits to the same map point in the itinerary.
        var mapped=route
        mapped.flexible=false
        var positions=[Int:Int]()
        var rows=[Insight.Row]()
        mapped.stops=active.map { index in
            let old=route.stops[index]
            if let n=positions[old] { return n }
            rows.append(stops[index])
            positions[old]=rows.count
            return rows.count
        }
        if let visits=route.visits,visits.count==stops.count {
            mapped.visits=active.enumerated().map { offset,original in
                var copy=visits[original]
                if offset+1<active.count && active[offset+1] != original+1 { copy.via="auto" }
                return copy
            }
        }
        return Insight(routes:[mapped],areas:[],kind:"map",title:title,summary:"",rows:rows,columns:nil,followups:[])
    }
    var isValid:Bool {
        guard stops.count==route.stops.count,(2...16).contains(stops.count),active.count>=2,
              !title.isEmpty,preference.count<=500,stops.allSatisfy({ !$0.label.isEmpty && $0.locality != nil }),
              [settings.start,settings.finish].compactMap({ $0 }).allSatisfy({ (0..<1440).contains($0) }),
              stops.allSatisfy({ ($0.details ?? []).count<=48 && Set(($0.details ?? []).map(\.label)).count==($0.details ?? []).count && ($0.details ?? []).allSatisfy {
                  !$0.label.isEmpty && $0.label.count<=30 && (1...360).contains($0.minutes)
              } }),
              settings.stays.values.allSatisfy({ (0...360).contains($0) }),
              settings.anchors.values.allSatisfy({ (0..<1440).contains($0) }) else { return false }
        if let applied,!accepts(applied) { return false }
        return zip(active,active.dropFirst()).allSatisfy { route.stops[$0] != route.stops[$1] }
    }
    func selected(_ i:Int)->[Insight.DetailStop] {
        guard stops.indices.contains(i),!skipped.contains(i) else { return [] }
        let off=unchecked[i] ?? []
        return (stops[i].details ?? []).filter { !off.contains($0.label) }
    }
    func duration(_ i:Int)->Int {
        if let prior=settings.stays[i] { return prior }
        return TripSchedule.baseline(stops[i],at:i,route:route)
    }
    mutating func choose(_ item:Insight.DetailStop,at i:Int,on:Bool) {
        guard stops.indices.contains(i),!skipped.contains(i),
              stops[i].details?.contains(item)==true,selected(i).contains(item) != on else { return }
        let old=duration(i)
        if on { unchecked[i,default:[]].remove(item.label) }
        else { unchecked[i,default:[]].insert(item.label) }
        if !settings.locks.contains(i) {
            let remaining=selected(i).reduce(0) { $0+$1.minutes }
            settings.stays[i]=min(360,max(5,remaining,old+(on ? item.minutes : -item.minutes)))
        }
        applied=nil
    }
    mutating func addDetail(_ label:String,at i:Int) {
        let name=label.trimmingCharacters(in:.whitespacesAndNewlines)
        guard stops.indices.contains(i),!name.isEmpty,name.count<=30,!skipped.contains(i),
              !(stops[i].details ?? []).contains(where:{ $0.label==name }) else { return }
        let point=Insight.DetailStop(label:name,minutes:15)
        stops[i].details=(stops[i].details ?? [])+[point]
        unchecked[i,default:[]].insert(name)
        choose(point,at:i,on:true)
    }
    mutating func removeDetail(_ point:Insight.DetailStop,at i:Int) {
        guard point.sources.isEmpty,stops.indices.contains(i) else { return }
        choose(point,at:i,on:false)
        stops[i].details?.removeAll { $0.id==point.id }
        unchecked[i]?.remove(point.label)
        applied=nil
    }
    mutating func setStop(_ i:Int,active:Bool) {
        if active { skipped.remove(i) } else { skipped.insert(i) }
        applied=nil
    }
    func adjusted(for proposal:PlanSuggestion?=nil) -> ScheduleSettings {
        var adjusted=settings
        if adjusted.start==nil { adjusted.start=(proposal ?? applied)?.departure }
        adjusted.stays=[:]
        adjusted.anchors=[:]
        adjusted.locks=[]
        for (n,base) in active.enumerated() {
            let proposed=proposal.flatMap { $0.visits.indices.contains(n) ? $0.visits[n].stay : nil }
            adjusted.stays[n]=proposed ?? duration(base)
            adjusted.anchors[n]=settings.anchors[base]
            if settings.locks.contains(base) { adjusted.locks.insert(n) }
        }
        return adjusted
    }
    func accepts(_ value:PlanSuggestion) -> Bool {
        guard active.count==value.visits.count,!value.summary.isEmpty else { return false }
        if let departure=value.departure {
            guard (0..<1440).contains(departure),settings.start==nil || departure==settings.start else { return false }
        }
        return value.visits.enumerated().allSatisfy { i,item in
            let base=active[i]
            return item.number==i+1 && (0...360).contains(item.stay) && !item.advice.isEmpty &&
                (item.stay>0 || duration(base)==0) && (!settings.locks.contains(base) || item.stay==duration(base))
        }
    }
    mutating func apply(_ value:PlanSuggestion) {
        guard accepts(value) else { return }
        for (i,base) in active.enumerated() { settings.stays[base]=value.visits[i].stay }
        applied=value
    }
    func material(_ times:TripSchedule)->[String:Any] {
        var request:[String:Any]=["day":TripClock.isoDate(settings.day),"start":times.start ?? 0,
                                  "preference":preference]
        request["finish"]=times.requestedFinish
        let slots=active
        request["visits"]=times.visits.map { visit -> [String:Any] in
            let idx=slots[visit.id]
            let spec=route.visits.flatMap { $0.indices.contains(idx) ? $0[idx] : nil }
            var data:[String:Any]=["number":visit.id+1,"name":visit.name,
                                  "selected":selected(idx).map(\.label),"stay":visit.stay,
                                  "locked":settings.locks.contains(idx),"mode":visit.leg?.mode ?? "end",
                                  "meal":spec?.meal ?? false]
            if let arrival=visit.start,arrival<1440 { data["arrival"]=arrival }
            data["anchor"]=visit.target
            data["travel"]=visit.travelMinutes
            if let reserve=visit.reserve {
                data["reserveMinutes"]=reserve.minutes
                data["reserveReason"]=reserve.reason.rawValue
            }
            if visit.estimatedArrival { data["estimatedArrival"]=true }
            data["sunset"]=visit.sunset
            data["breakMinutes"]=visit.breaks.reduce(0) { $0+$1.minutes }
            data["detailMinutes"]=selected(idx).map(\.minutes)
            return data
        }
        return request
    }

    /// Keep short entrance/exit stops short. Spend remaining time at the
    /// destination, or compress the activities if the user shortened the stay.
    func intervals(for visit:TripSchedule.Visit) -> [TripSchedule.Interval] {
        guard active.indices.contains(visit.id),let start=visit.start,visit.stay>0 else { return [] }
        let selected=selected(active[visit.id])
        let sum=selected.reduce(0) { $0+$1.minutes }
        guard sum>0 else { return [] }
        if visit.stay<selected.count {
            return [.init(title:selected.map(\.label).joined(separator:"、"),start:start,minutes:visit.stay)]
        }
        var left=visit.stay,weight=sum,entries=[TripSchedule.Interval]()
        for (i,point) in selected.enumerated() {
            let minutes=min(point.minutes,max(1,point.minutes*left/weight),left-(selected.count-i-1))
            entries.append(.init(title:point.label,start:start+visit.stay-left,minutes:minutes))
            left-=minutes
            weight-=point.minutes
        }
        if left>0 {
            let label:String
            if let sunset=visit.sunset,(start...start+visit.stay).contains(sunset) { label="留在"+visit.name+"看日落" }
            else if visit.meal { label="用餐" }
            else if visit.name.hasSuffix("站") { label=visit.name+"停留" }
            else if visit.name.contains("馆") { label="自由参观" }
            else { label=visit.name+"慢逛" }
            entries.append(.init(title:label,start:start+visit.stay-left,minutes:left))
        }
        return entries
    }
}
