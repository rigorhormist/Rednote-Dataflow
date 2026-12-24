import Foundation

/// A trip owns the ordered identities of its days. Day snapshots stay in the
/// original archive, so existing edits and links from a search keep working.
struct PlanTrip:Codable,Identifiable {
    var id=UUID()
    var title:String
    var days:[UUID]
    var nights:[String:String]=[:]
    var lastOpened:UUID?
}

struct DayLabel {
    let ordinal:Int?
    let family:String
    let name:String

    init(_ value:String) {
        let text=value.trimmingCharacters(in:.whitespacesAndNewlines)
        let pattern=#"(?i)(?:第\s*([0-9一二三四五六七八九十两]+)\s*[天日]|(?<![a-z])(?:day|d)\s*([0-9]{1,2})(?![0-9]))"#
        guard let match=text.range(of:pattern,options:.regularExpression) else {
            ordinal=nil;family="";name=text;return
        }
        let ordinalText=text[match].filter { $0.isNumber || "一二三四五六七八九十两".contains($0) }
        let numeral=String(ordinalText)
        let chinese=["一":1,"二":2,"两":2,"三":3,"四":4,"五":5,"六":6,"七":7,"八":8,"九":9,"十":10]
        ordinal=Int(numeral) ?? chinese[numeral]
        let trim=CharacterSet.whitespacesAndNewlines.union(.init(charactersIn:"-–—:：、/|，,·()（）"))
        family=String(text[..<match.lowerBound]).trimmingCharacters(in:trim)
        let rest=String(text[match.upperBound...]).trimmingCharacters(in:trim)
        name=rest.isEmpty ? family : rest
    }

    static func companions(_ labels:[String],selected:Int)->[Int] {
        guard labels.indices.contains(selected) else { return [] }
        let parsed=labels.map(DayLabel.init)
        let item=parsed[selected]
        guard item.ordinal != nil else { return [selected] }
        let others=parsed.indices.filter { parsed[$0].ordinal != nil && parsed[$0].family==item.family }
        let ordered=others.sorted { (parsed[$0].ordinal ?? 0)<(parsed[$1].ordinal ?? 0) }
        guard ordered.compactMap({ parsed[$0].ordinal })==Array(1...ordered.count) else { return [selected] }
        return ordered
    }
}

extension SavedPlan {
    /// A source title can contain a day number from before a manual reorder.
    /// Preserve the searchable source but label the reviewed day in trip order.
    func titleForDay(_ index:Int)->String {
        let parsed=DayLabel(title)
        guard let ordinal=parsed.ordinal,ordinal != index+1 else { return title }
        let subject=parsed.name.isEmpty ? parsed.family : parsed.name
        return "第 \(index+1) 天"+(subject.isEmpty ? "" : "  "+subject)
    }
}

struct TripSelection:Identifiable {
    let id=UUID()
    var options:[SavedPlan]
    var chosen:[UUID]
    var title:String
    var first:Date
    var reuse:MapScene?
    var pickedDate=false

    var days:[SavedPlan] {
        let all=Dictionary(options.map { ($0.id,$0) },uniquingKeysWith:{ left,_ in left })
        return chosen.compactMap { all[$0] }
    }
    static func automaticTitle(_ days:[SavedPlan])->String {
        let families=Set(days.map { DayLabel($0.route.label).family })
        if families.count==1,let family=families.first,!family.isEmpty { return family }
        var towns=[String]()
        for day in days {
            for n in day.active {
                if let name=day.stops[n].locality,!towns.contains(name) { towns.append(name) }
            }
        }
        let whereTo=towns.prefix(2).joined(separator:"、")
        return days.isEmpty ? "" : (whereTo.isEmpty ? "" : whereTo+" ")+String(days.count)+" 日行程"
    }
    mutating func toggle(_ day:SavedPlan) {
        let old=Self.automaticTitle(days)
        if let i=chosen.firstIndex(of:day.id) { chosen.remove(at:i) }
        else {
            if chosen.isEmpty && !pickedDate { first=day.settings.day }
            chosen.append(day.id)
        }
        if title==old || title.isEmpty { title=Self.automaticTitle(days) }
    }
    mutating func move(_ i:Int,_ step:Int) {
        guard chosen.indices.contains(i),chosen.indices.contains(i+step) else { return }
        let old=Self.automaticTitle(days)
        chosen.swapAt(i,i+step)
        if title==old { title=Self.automaticTitle(days) }
    }
}

/// Overnight details are a property of a pair of days. Never infer a booking
/// from a shared railway station, or count a whole night as time on the road.
struct Overnight {
    let after:UUID
    let from,to:String
    let inferred:String
    let supplied:String?
    var stay:String { supplied ?? inferred }
    var isUserSet:Bool { supplied != nil }
    var sameStop:Bool

    init(_ day:SavedPlan,_ next:SavedPlan,overrides:[String:String]) {
        after=day.id
        supplied=overrides[day.id.uuidString]
        let last=day.active.last.map { day.stops[$0] }
        let first=next.active.first.map { next.stops[$0] }
        from=last?.label ?? ""
        to=first?.label ?? ""
        sameStop=last?.locality==first?.locality && PlaceMatching.normalized(from)==PlaceMatching.normalized(to)
        let likely=[last,first].compactMap { $0 }.filter(Self.isHotel)
        if let hotel=likely.first,Set(likely.map { PlaceMatching.normalized($0.label) }).count==1 {
            inferred=hotel.label
        } else { inferred="" }
    }
    private static func isHotel(_ stop:Insight.Row)->Bool {
        let label=stop.label.lowercased()
        if ["酒店","旅馆","宾馆","民宿","青旅","客栈","旅舍","度假村","hotel","hostel","resort","lodge"].contains(where:label.contains) {
            return true
        }
        let context=[stop.explanation]+stop.suggestions.map(\.text)
        return context.contains(where:{ s in ["入住","退房","寄存行李","行李寄存","放行李","住宿","回酒店"].contains(where:s.contains) })
            && !["站","机场","码头","中心"].contains(where:label.hasSuffix)
    }
    func material(end:Int?,nextStart:Int?,uncertain:Bool)->[String:Any] {
        var value:[String:Any]=["from":from,"to":to,"sameStop":sameStop,"lodging":stay,
                                "specified":isUserSet,"estimated":uncertain]
        if let end,let nextStart { value["interval"]=1440+nextStart-end }
        return value
    }
}

extension PlanLibrary.Archive {
    func trip(_ id:UUID)->PlanTrip? { trips?.first { $0.days.contains(id) } }
    func members(_ id:UUID)->[SavedPlan] {
        let indexes=trip(id)?.days ?? [id]
        return indexes.compactMap { key in plans.first { $0.id==key } }
    }
    var valid:Bool {
        guard plans.allSatisfy(\.isValid),Set(plans.map(\.id)).count==plans.count else { return false }
        let available=Set(plans.map(\.id))
        var used=Set<UUID>()
        let groups=trips ?? []
        guard Set(groups.map(\.id)).count==groups.count else { return false }
        for group in groups {
            let ids=Set(group.days)
            guard group.days.count>=2,ids.count==group.days.count,ids.isSubset(of:available),
                  ids.isDisjoint(with:used),!group.title.isEmpty,
                  group.lastOpened.map(ids.contains) ?? true,
                  group.nights.allSatisfy({ entry in
                      entry.value.count<=60 && group.days.dropLast().contains { $0.uuidString==entry.key }
                  }) else { return false }
            used.formUnion(ids)
        }
        return true
    }
    mutating func date(_ ids:[UUID],starting day:Date,offset:Int=0) {
        for (position,id) in ids.enumerated() {
            guard let index=plans.firstIndex(where:{ $0.id==id }),
                  let value=TripMonth.calendar.date(byAdding:.day,value:position-offset,to:day) else { continue }
            plans[index].settings.day=value
        }
    }
}


struct TripReviewPage:Identifiable {
    let plan:SavedPlan
    let scene:MapScene
    let advice:PlanSuggestion
    var id:UUID { plan.id }
}

/// Make the evening window a real elapsed interval, including DST or a time
/// zone crossing. Preserve the selected calendar day in the destination zone.
extension Overnight {
    static func interval(day:Date,end:Int,zone:TimeZone?,nextDay:Date,start:Int,nextZone:TimeZone?)->Int {
        func instant(_ day:Date,_ minute:Int,_ zone:TimeZone?) -> Date? {
            var cal=TripMonth.calendar
            var parts=cal.dateComponents([.year,.month,.day],from:day)
            cal.timeZone=zone ?? .current
            parts.hour=minute/60
            parts.minute=minute%60
            return cal.date(from:parts)
        }
        guard let left=instant(day,end,zone),let right=instant(nextDay,start,nextZone) else {
            return 1440+start-end
        }
        return Int((right.timeIntervalSince(left)/60).rounded())
    }
}
