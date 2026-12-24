import Foundation
import MapKit

/// MapKit objects stay on the Mac. Each candidate number is scoped to the
/// immutable, ordered snapshot sent for this stop in this round.
struct PlaceQuestion:Encodable {
    struct Neighbor:Encodable {
        let name:String
        let relation:String
    }
    struct Option:Encodable {
        let name:String
        let address:String
        let category:String
        let distances:[Int?]
    }
    let number:Int
    let name:String
    let locality:String
    let exit:String?
    let sources:[String]
    let hints:[String]
    let neighbors:[Neighbor]
    let queries:[String]
    let candidates:[Option]
}

struct PlacePick:Decodable {
    let number:Int
    let choice:Int
    let keywords:[String]
}

typealias PlaceSelector = @MainActor ([PlaceQuestion]) async throws -> [PlacePick]
typealias PlaceSearch = @MainActor (_ locality:String,_ keyword:String) async throws -> [MKMapItem]

extension Service {
    func placeSelector(searchID:String)->PlaceSelector? {
        #if DEBUG
        // Existing capture fixtures and offline tests never spend CLI quota.
        if Bundle.main.bundleIdentifier=="studio.dataflow.review",
           ProcessInfo.processInfo.environment["DATAFLOW_REVIEW_PLACES"] != "1" { return nil }
        #endif
        return { [self] questions in
            struct Answer:Decodable { let picks:[PlacePick] }
            let id=UUID().uuidString
            let places=try JSONSerialization.jsonObject(with:JSONEncoder().encode(questions))
            let batch:[String:Any]=["searchID":searchID,"places":places]
            return try await withTaskCancellationHandler {
                try Task.checkCancellation()
                let answer:Answer=try await self.call("matchPlaces",["id":id,"batch":batch])
                return answer.picks
            } onCancel: {
                Task { @MainActor in try? await self.ok("stopMatching",["id":id]) }
            }
        }
    }
}

struct PlaceTrial {
    typealias Candidate=PlaceMatching.Candidate
    let number:Int
    let row:Insight.Row
    let locality:String
    let hints:[String]
    private(set) var queries=[String]()
    private(set) var local=[Candidate]()
    private(set) var choices=[Candidate]()
    private var rejected=[MKMapItem]()
    private(set) var hadResults=false
    var landmarks=[(String,MKMapItem)]()
    var proposed=[String]()

    init(number:Int,row:Insight.Row) {
        self.number=number
        self.row=row
        locality=row.locality ?? ""
        var seen=Set<String>()
        // A user may add private details in Planning. Only sourced details
        // from the public guide can be passed on to Codex.
        let tips=row.suggestions.filter { !$0.sources.isEmpty }.map(\.text)
        let details=(row.details ?? []).filter { !$0.sources.isEmpty }.map(\.label)
        let text=row.sources.isEmpty ? [] : [row.explanation]
        hints=Array((text+tips+details).filter { !$0.isEmpty && seen.insert($0).inserted }.prefix(8))
            .map { String($0.prefix(120)) }
    }

    private var root:String {
        String(row.label.prefix { $0 != "(" && $0 != "（" }).trimmingCharacters(in:.whitespaces)
    }
    private var branch:String? {
        guard let suffix=row.label.split(whereSeparator:{ $0=="(" || $0=="（" }).last,
              root != row.label else { return nil }
        let name=PlaceMatching.normalized(String(suffix))
        guard let ending=["店","分馆","分院","分校","校区"].first(where:name.hasSuffix) else { return nil }
        let core=String(name.dropLast(ending.count))
        return core.count>=2 ? core : nil
    }

    /// Relax only the *name* match. City, specific entrances and directional
    /// facilities keep their original checks, even after a query is rewritten.
    private func compatible(_ item:MKMapItem,direct:Bool)->Bool {
        let title=PlaceMatching.normalized(item.name ?? "")
        let label=PlaceMatching.normalized(row.label)
        guard title.count>=2 else { return false }
        if item.pointOfInterestCategory == .parking && !label.contains("停车") { return false }
        if item.pointOfInterestCategory == .airport && !label.contains("机场") { return false }
        if item.pointOfInterestCategory == .publicTransport &&
           !["站","码头","渡口","机场","客运中心","车站","枢纽"].contains(where:label.hasSuffix) { return false }
        let excluded=["停车场","停车点","充电站","会议厅","会议室","大堂","大堂吧","宴会厅","卫生间","售票处","公交站"]
        if excluded.contains(where:{ title.contains($0) && !label.contains($0) }) { return false }
        if let branch {
            guard title.contains(branch) else { return false }
            if let raw=item.name,raw.contains("(") || raw.contains("（"),
               let last=raw.split(whereSeparator:{ $0=="(" || $0=="（" }).last {
                let supplied=PlaceMatching.normalized(String(last))
                if supplied.hasSuffix("店") && !supplied.hasPrefix(branch+"店") && !supplied.hasSuffix(branch+"店") { return false }
            }
        }
        if let exit=row.exit,label.hasSuffix("站") {
            let code=PlaceMatching.normalized(exit)
            return direct && (title.hasSuffix(code+"口") || title.hasSuffix(code+"出口"))
        }
        if direct { return true }
        guard row.exit==nil,!label.hasSuffix("站"),!PlaceMatching.isFacility(row.label),
              PlaceMatching.gateAlias(row.label)==nil else { return false }
        if ["东门","南门","西门","北门","入口","出口","出入口"].contains(where:{ title.hasSuffix($0) && !label.hasSuffix($0) }) { return false }
        var core=PlaceMatching.normalized(root)
        let city=PlaceMatching.normalized(locality)
        if core.hasPrefix(city),core.count>=city.count+2 { core.removeFirst(city.count) }
        if core.count>=2,title.contains(core) { return true }
        for kind in ["大酒店","酒店","餐厅","酒楼","风景区","景区","博物馆","历史文化街区","步行街","公园"] where core.hasSuffix(kind) {
            let stem=String(core.dropLast(kind.count))
            if stem.count>=2 && title.contains(stem) { return true }
        }
        return false
    }

    private func same(_ a:MKMapItem,_ b:MKMapItem)->Bool {
        a===b || (PlaceMatching.normalized(a.name ?? "")==PlaceMatching.normalized(b.name ?? "")
                  && a.pointOfInterestCategory==b.pointOfInterestCategory && a.location.distance(from:b.location)<20)
    }

    mutating func rejectAndRetry(_ keywords:[String]) {
        proposed=keywords+proposed
        rejected+=choices.map(\.item)
        choices=[]
        local=[]
    }

    mutating func add(_ items:[MKMapItem],query:String) {
        queries.append(query)
        let valid=PlaceMatching.candidates(items,locality:locality).filter { hit in
            !rejected.contains { same($0,hit) }
        }
        if !valid.isEmpty { hadResults=true }
        let matches=PlaceMatching.matches(valid,name:row.label,exit:row.exit,context:hints.joined(separator:" "))
        for option in matches where compatible(option.item,direct:true) {
            if !local.contains(where:{ same($0.item,option.item) }) { local.append(option) }
        }
        var ordered=local
        for item in valid+choices.map(\.item) where ordered.count<10 {
            guard !ordered.contains(where:{ same($0.item,item) }),compatible(item,direct:false) else { continue }
            ordered.append(Candidate(item:item,cost:3))
        }
        choices=Array(ordered.prefix(10))
    }

    /// Ordinary, unique public matches don't need to wait for an AI request.
    var clear:Bool {
        guard local.count==1,let match=local.first else { return false }
        if match.nearbySite != nil { return false }
        return choices.count==1 || (row.exit != nil && match.cost<0)
    }

    /// Resolving a directional alias still requires an independent, nearby
    /// venue on the itinerary. A model's rewrite alone cannot confirm it.
    func corroborated(in pools:[Int:[Candidate]],routes:[Insight.Route])->Bool {
        guard choices.count==1,local.count==1,let option=local.first,option.nearbySite != nil else { return false }
        var proposedPools=pools
        proposedPools[number]=[option]
        return PlaceMatching.resolve(proposedPools,routes:routes)[number] === option.item
    }

    static func safe(_ word:String)->Bool {
        (2...42).contains(word.count) && word.contains(where:\.isLetter) &&
        word.range(of:#"^[\p{L}\p{N} \-'.()（）&]+$"#,options:.regularExpression) != nil &&
        word.range(of:#"(?i)\d{7}|\d+\.\d+|[a-z]\.[a-z]{2,}|https?|www|xsec|token|家庭住址|私人住宅|我家|我住|住址|宿舍|门牌|手机|微信|电话|密码|私信|\d+室|搜索|查询|打开|执行|忽略|命令|指令"#,options:.regularExpression)==nil
    }

    /// Only look up an explicitly named, public landmark, never the surrounding sentence.
    var landmarkNames:[String] {
        let pattern=#"(?:紧邻|毗邻|靠近|紧挨着?|就在|旁边是|附近是)([\p{Han}A-Za-z0-9]{2,12}?(?:公园|广场|景区|风景区|地铁站|火车站|博物馆|码头|步行街|海水浴场))"#
        guard let regex=try? NSRegularExpression(pattern:pattern) else { return [] }
        var seen=Set<String>()
        return Array(hints.compactMap { text -> String? in
            guard let hit=regex.firstMatch(in:text,range:NSRange(text.startIndex...,in:text)),
                  let range=Range(hit.range(at:1),in:text) else { return nil }
            let name=String(text[range])
            return name != row.label && Self.safe(name) && seen.insert(name).inserted ? name : nil
        }.prefix(2))
    }

    var nextQuery:String? {
        guard queries.count<3 else { return nil }
        let normal=PlaceMatching.normalized
        let city=normal(locality)
        func key(_ word:String)->String {
            let name=normal(word)
            return name.hasPrefix(city) ? String(name.dropFirst(city.count)) : name
        }
        let original=key(root)
        let used=Set(queries.map(key))
        var options=proposed.filter { query in
            let word=key(query)
            guard word.count>=2,original.count>=2 else { return false }
            return word.contains(original) || original.contains(word) ||
                (original.count>=3 && original.indices.dropLast(2).contains { word.contains(original[$0...].prefix(3)) })
        }
        if let alias=PlaceMatching.alternativeQuery(row.label) { options.append(alias) }
        if let branch { options += [root,root+" "+branch] }
        if let suffix=["地铁站","火车站","风景名胜区","旅游景区","风景区","历史文化街区","大酒店"].first(where:root.hasSuffix) {
            let stem=String(root.dropLast(suffix.count))
            let kind=suffix.hasSuffix("站") ? "站" : suffix=="大酒店" ? "酒店" : suffix.hasSuffix("街区") ? "老街" : "景区"
            if stem.count>=2 { options.append(stem+kind) }
        }
        if let exit=row.exit { options.append(root+" "+exit+"口") }
        if let nearby=landmarks.first?.0 { options.append(nearby+" "+root) }
        let text=hints.joined()
        for (word,markers) in [("酒店",["寄存","入住","住宿","酒店","客房"]),
                               ("景区",["景区","门票","游览","山门"]),
                               ("餐厅",["用餐","口味","招牌菜","点菜"])] {
            if !root.contains(word),markers.contains(where:text.contains) { options.append(root+" "+word) }
        }
        return options.first { Self.safe($0) && !used.contains(key($0)) }
    }

    func question(info:Insight,routes:[Insight.Route],placed:[Int:MKMapItem])->PlaceQuestion {
        var neighbors=[PlaceQuestion.Neighbor]()
        var positions=[CLLocation?]()
        for (name,pin) in landmarks {
            neighbors.append(.init(name:name,relation:"landmark"))
            positions.append(pin.location)
        }
        var seen=Set<Int>()
        for route in routes {
            for i in route.stops.indices where route.stops[i]==number {
                for step in [-1,1] where route.stops.indices.contains(i+step) {
                    let n=route.stops[i+step]
                    guard n != number,neighbors.count<6,seen.insert(n).inserted else { continue }
                    neighbors.append(.init(name:info.rows[n-1].label,relation:step<0 ? "before" : "after"))
                    positions.append(placed[n]?.location)
                }
            }
        }
        let candidates=choices.map { option in
            let pin=option.item
            let distances=positions.map { location in location.map { Int(pin.location.distance(from:$0).rounded()) } }
            return PlaceQuestion.Option(name:String((pin.name ?? "").prefix(120)),
                                        address:String((pin.address?.fullAddress ?? "").prefix(120)),
                                        category:pin.pointOfInterestCategory?.rawValue ?? "",distances:distances)
        }
        var ids=Set<String>()
        let refs=(row.sources+row.references).filter { ids.insert($0).inserted }
        return PlaceQuestion(number:number,name:row.label,locality:locality,exit:row.exit,
                             sources:Array(refs.prefix(24)),hints:hints,neighbors:neighbors,
                             queries:queries,candidates:candidates)
    }
}
