import MapKit
import Foundation

extension Insight.Route {
    /// Some older route choices represented the subway exit as a visit. Keep
    /// its sources and name for transit, but request roads between venues.
    /// Never bypass endpoints, appointments or stops with things to do.
    func roadItinerary(rows:[Insight.Row]) -> Self {
        guard stops.count>2,let cells=option?.cells,
              stops.allSatisfy({ rows.indices.contains($0-1) }),
              visits==nil || visits?.count==stops.count else { return self }
        var result=self
        var kept=[0]
        var alternatives=transit ?? []
        for i in 1..<(stops.count-1) {
            let row=rows[stops[i]-1]
            let earlier=rows[stops[kept.last ?? 0]-1].label
            let later=rows[stops[i+1]-1].label
            let visit=visits?[i]
            let transferOnly = row.label.hasSuffix("站") && earlier != later &&
                (visit?.stay ?? 0)<=10 && visit?.at==nil && visit?.beforeSunset==nil &&
                visit?.meal != true && row.sunset != true &&
                (row.details ?? []).allSatisfy { $0.label.hasSuffix("口") } &&
                cells.contains { text in
                    guard let a=text.range(of:earlier),
                          let b=text.range(of:row.label,range:a.upperBound..<text.endIndex),
                          text.range(of:later,range:b.upperBound..<text.endIndex) != nil else { return false }
                    let clause=text[a.upperBound..<b.lowerBound]
                    return clause.contains("地铁") && !["集合","参观","游览","打卡","取票"].contains(where:text.contains)
                }
            guard transferOnly else { kept.append(i);continue }
            let station=row.label+(row.exit.map { " "+$0+" 口" } ?? "")
            alternatives.append(.init(from:earlier,to:later,station:station,sources:row.references))
        }
        kept.append(stops.count-1)
        guard kept.count<stops.count else { return self }
        result.stops=kept.map { stops[$0] }
        if let visits {
            result.visits=kept.enumerated().map { n,index in
                var visit=visits[index]
                if n+1<kept.count && kept[n+1] != index+1 { visit.via="auto" }
                return visit
            }
        }
        result.transit=alternatives
        result.flexible=false
        return result
    }
}

/// Only same-locality, name-compatible public candidates can compete. Resolve every
/// shared stop once, using both neighbours so switching itineraries never moves it.
enum PlaceMatching {
    static func normalized(_ raw:String) -> String {
        raw.folding(options:[.caseInsensitive,.diacriticInsensitive,.widthInsensitive],locale:Locale(identifier:"zh_CN"))
            .filter { $0.isLetter || $0.isNumber }
    }
    static func region(_ raw:String) -> String {
        normalized(raw).filter { !"省市区县".contains($0) }
    }
    static func candidates(_ items:[MKMapItem],locality:String) -> [MKMapItem] {
        let target=region(locality)
        guard target.count>=2 else { return [] }
        return items.filter { item in
            let c=item.location.coordinate
            guard CLLocationCoordinate2DIsValid(c),abs(c.latitude)<85,!item.isCurrentLocation else { return false }
            let full=normalized(item.address?.fullAddress ?? "")
            let address=region(full)
            let city=region(item.addressRepresentations?.cityName ?? "")
            if city==target { return true }
            // A road named after another city is not locality evidence.
            guard address.contains(target) else { return false }
            if let range=full.range(of:target) {
                let rest=full[range.upperBound...]
                if ["路","街","大道","大街","东路","西路","南路","北路","中路"].contains(where:rest.hasPrefix) { return false }
            }
            return true
        }
    }

    struct Candidate {
        let item:MKMapItem
        let cost:Double
        var nearbySite:String?
    }

    /// Guide writers often add a direction to a scenic area and abbreviate the
    /// type of facility. Never apply this rule to streets, gates or stations.
    private struct Facility {
        let site:String
        let kind:String
        init?(_ title:String) {
            let kinds=[("游客中心",["游客服务中心","游客中心"]),
                       ("海鲜市场",["海鲜市集","海鲜市场","海鲜集市","海鲜大集"])]
            for (name,endings) in kinds {
                guard let ending=endings.first(where:title.hasSuffix) else { continue }
                var stem=String(title.dropLast(ending.count))
                if let area=["风景名胜区","旅游景区","风景区","景区"].first(where:stem.hasSuffix) {
                    stem.removeLast(area.count)
                }
                guard stem.count>=2 else { return nil }
                site=stem
                kind=name
                return
            }
            return nil
        }
        var withoutDirection:String? {
            guard site.count>=3,let first=site.first,"东西南北".contains(first) else { return nil }
            return String(site.dropFirst())
        }
    }

    static func isFacility(_ raw:String)->Bool {
        Facility(normalized(raw)) != nil
    }
    static func gateAlias(_ raw:String)->String? {
        let text=normalized(raw)
        for suffix in ["大门","入口","门"] where text.hasSuffix(suffix) {
            let site=text.dropLast(suffix.count)
            guard site.count>=3,let direction=site.last,"东西南北".contains(direction) else { return nil }
            return String(site)+(suffix=="门" ? "入口" : "门")
        }
        return nil
    }
    static func alternativeQuery(_ raw:String)->String? {
        if let gate=gateAlias(raw) { return gate }
        let title=normalized(raw)
        guard let place=Facility(title) else { return nil }
        let short=(place.withoutDirection ?? place.site)+place.kind
        return short==title ? nil : short
    }

    static func matches(_ items:[MKMapItem],name:String,exit:String?=nil,context:String="") -> [Candidate] {
        let query=normalized(name)
        guard query.count>=2 else { return [] }
        let station=query.hasSuffix("站")
        let facility=Facility(query)
        func cost(_ item:MKMapItem) -> Double? {
            let title=normalized(item.name ?? "")
            guard title.count>=2 else { return nil }
            let publicTransit=item.pointOfInterestCategory == .publicTransport
            // Some entrances are returned without a POI category. Require the
            // exact station stem and the specific exit cited in the note.
            if station,let exit {
                let root=String(query.dropLast(query.hasSuffix("地铁站") ? 3 : 1))
                if [root,query].contains(where:{ title==$0+normalized(exit)+"口" || title==$0+normalized(exit)+"出口" }) {
                    return -3
                }
            }
            if title==query { return publicTransit && !station ? 2.5 : 0 }
            if let alias=gateAlias(query),title==alias,!publicTransit { return 0.15 }
            if publicTransit && (query==title+"站" || query==title+"地铁站") { return 0.2 }
            if title==query+"旧址",item.pointOfInterestCategory == .landmark { return 0.4 }
            if query.count>=3,title.hasPrefix(query),query.contains(where:{ !$0.isASCII }),
               title.dropFirst(query.count).allSatisfy({ $0.isLetter && $0.isASCII }) { return 0.6 }
            if query.count>=3,title.hasSuffix(query),!publicTransit { return 0.8 }
            if title.hasPrefix(query) {
                let suffix=String(title.dropFirst(query.count))
                // Exclude car parks, stops and unrelated shops next to the requested destination.
                let venues=["公园","景区","景点","步行街","风景区","历史文化街区","历史街区",
                            "旅游度假区","风景名胜区","风情街","海滨公园","海水浴场","广场","景观区"]
                if venues.contains(suffix) { return 0.9 }
                if ["音乐喷泉广场","音乐喷泉","海滨广场","观景台","文化广场","展览馆"].contains(suffix),
                   normalized(context).contains(suffix) { return 0.35 }
            }
            if title.count>=3,query.hasSuffix(title),query.count-title.count>=2,
               normalized(item.address?.fullAddress ?? "").contains(String(query.dropLast(title.count))) { return 1 }
            return nil
        }
        let matches:[Candidate]=items.enumerated().compactMap { index,item in
            if let facility {
                guard item.pointOfInterestCategory != .publicTransport,
                      item.pointOfInterestCategory != .parking,
                      item.pointOfInterestCategory != .restaurant,
                      let other=Facility(normalized(item.name ?? "")),other.kind==facility.kind else { return nil }
                if facility.site==other.site {
                    let exact=normalized(item.name ?? "")==query
                    return Candidate(item:item,cost:(exact ? 0 : 0.6)+Double(index)*0.06)
                }
                if facility.withoutDirection==other.site {
                    return Candidate(item:item,cost:1.25+Double(index)*0.06,nearbySite:other.site)
                }
            }
            guard let score=cost(item) else { return nil }
            return Candidate(item:item,cost:score+Double(index)*0.06)
        }
        let direct=matches.filter { $0.nearbySite==nil }
        return (direct.isEmpty ? matches : direct).sorted { $0.cost<$1.cost }
    }
    static func best(_ items:[MKMapItem],name:String) -> MKMapItem? {
        matches(items,name:name).first { $0.nearbySite==nil }?.item
    }
    static func resolve(_ pools:[Int:[Candidate]],routes:[Insight.Route]) -> [Int:MKMapItem] {
        var neighbours=[Int:Set<Int>]()
        for route in routes {
            for (a,b) in zip(route.stops,route.stops.dropFirst()) {
                neighbours[a,default:[]].insert(b)
                neighbours[b,default:[]].insert(a)
            }
        }
        // An omitted direction needs independent evidence. A second loose
        // candidate cannot corroborate the first, even if both share a name.
        let definite=pools.compactMapValues { $0.first(where:{ $0.nearbySite==nil })?.item }
        var best=definite
        for (n,candidates) in pools where best[n]==nil {
            let anchors=(neighbours[n] ?? []).compactMap { definite[$0] }
            best[n]=candidates.first { candidate in
                guard let site=candidate.nearbySite else { return false }
                return anchors.contains { anchor in
                    let text=(anchor.name ?? "")+" "+(anchor.address?.fullAddress ?? "")
                    return normalized(text).contains(site) && anchor.location.distance(from:candidate.item.location)<12_000
                }
            }?.item
        }
        // Alternate forward and backward to resolve chains of same-name streets.
        let keys=pools.keys.sorted()
        for pass in 0..<4 {
            let ordered=pass.isMultiple(of:2) ? keys : keys.reversed()
            for number in ordered {
                guard definite[number] != nil,let choices=pools[number],choices.count>1 else { continue }
                let anchors=(neighbours[number] ?? []).sorted().compactMap { best[$0]?.location }
                func penalty(_ candidate:Candidate)->Double {
                    let distances=anchors.map { log(1+candidate.item.location.distance(from:$0)/650) }
                    return candidate.cost+distances.reduce(0,+)/Double(max(1,distances.count))
                }
                best[number]=choices.min { penalty($0)<penalty($1) }?.item
            }
        }
        return best
    }
}

/// Preserve the first and last stop. Reorder the interior only if the author
/// marked it interchangeable and no visit has a time or transport constraint.
enum VisitOrder {
    static func improve(_ route:Insight.Route,places:[Int:MKMapItem]) -> Insight.Route {
        guard route.flexible==true,route.stops.count>3,route.stops.allSatisfy({places[$0] != nil}),
              (route.visits ?? []).allSatisfy({ $0.at==nil && $0.beforeSunset==nil && $0.via==nil && !$0.meal }) else { return route }
        var offsets=Array(route.stops.indices)
        func d(_ a:Int,_ b:Int)->Double {
            let x=places[route.stops[offsets[a]]]!.location
            return x.distance(from:places[route.stops[offsets[b]]]!.location)
        }
        // A strict improvement is required. Tiny differences must not reshuffle a route.
        for _ in 0..<offsets.count {
            var saving=50.0
            var pick:ClosedRange<Int>?
            for a in 1..<(offsets.count-2) {
                for b in (a+1)..<(offsets.count-1) {
                    let reduction=d(a-1,a)+d(b,b+1)-d(a-1,b)-d(a,b+1)
                    if reduction>saving { saving=reduction; pick=a...b }
                }
            }
            guard let pick else { break }
            offsets[pick].reverse()
        }
        var result=route
        result.stops=offsets.map { route.stops[$0] }
        if let visits=route.visits,visits.count==offsets.count { result.visits=offsets.map { visits[$0] } }
        return result
    }
}
