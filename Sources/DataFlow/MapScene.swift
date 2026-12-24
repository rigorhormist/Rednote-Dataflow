import MapKit
import SwiftUI

struct MapLeg:Hashable {
    let from:Int
    let to:Int
    let mode:String
    var boardingMinutes:Int { mode=="drive" ? 5 : 0 }
}

enum MapLayer:Hashable {
    case all, route(Int), area(Int)
}

struct MapDrawing {
    struct Path:Identifiable {
        let id:Int
        let route:Int
        let line:MKPolyline
    }
    struct Zone:Identifiable {
        let id:Int
        var circle:MKCircle?
        var polygon:MKPolygon?
    }
    let points:[Int]
    var paths:[Path]=[]
    var zones:[Zone]=[]

    static func contains(_ point:MKMapPoint,in polygon:MKPolygon) -> Bool {
        let path=polygon.points()
        var inside=false
        for i in 0..<polygon.pointCount {
            let a=path[i],b=path[(i+1)%polygon.pointCount]
            if (a.y>point.y) != (b.y>point.y),
               point.x < a.x+(point.y-a.y)*(b.x-a.x)/(b.y-a.y) { inside.toggle() }
        }
        return inside
    }

    /// Reject missing vertices, self-intersection and degenerate coverage.
    static func polygon(_ coordinates:[CLLocationCoordinate2D]) -> MKPolygon? {
        guard coordinates.count>=3,coordinates.allSatisfy(CLLocationCoordinate2DIsValid) else { return nil }
        let p=coordinates.map { MKMapPoint($0) }
        func cross(_ a:MKMapPoint,_ b:MKMapPoint,_ c:MKMapPoint) -> Double {
            (b.x-a.x)*(c.y-a.y)-(b.y-a.y)*(c.x-a.x)
        }
        var area=0.0
        for i in p.indices {
            let a=p[i],b=p[(i+1)%p.count]
            area+=cross(p[0],a,b)
            for j in p.indices where j>i {
                if p[j].distance(to:a)<1 { return nil }
                if j==i+1 || (i==0 && j==p.count-1) { continue }
                let c=p[j],d=p[(j+1)%p.count]
                if max(a.x,b.x)<min(c.x,d.x) || max(c.x,d.x)<min(a.x,b.x) ||
                    max(a.y,b.y)<min(c.y,d.y) || max(c.y,d.y)<min(a.y,b.y) { continue }
                if cross(a,b,c)*cross(a,b,d)<=0 && cross(c,d,a)*cross(c,d,b)<=0 { return nil }
            }
        }
        guard abs(area)>1 else { return nil }
        return MKPolygon(coordinates:coordinates,count:coordinates.count)
    }
}

/// Owned by one result, shared by the preview and the expanded view.
/// Geometry, live directions and time estimates are held only in memory.
@MainActor
final class MapScene:ObservableObject,Identifiable {
    typealias Routing = @MainActor (MapLeg,MKMapItem,MKMapItem) async throws -> RoadSection?
    typealias Lookup = @MainActor (Int) async throws -> [MKMapItem]
    let id=UUID()
    let info:Insight
    @Published private(set) var routes:[Insight.Route]
    let areas:[Insight.Area]
    @Published private(set) var places:[Int:MKMapItem]=[:]
    @Published private(set) var failed=Set<Int>()
    @Published private(set) var resolving=false
    @Published private(set) var lookupStatus="正在查找地点"
    private(set) var verified=Set<Int>()
    private var issues=[Int:String]()
    func locationStatus(_ n:Int)->String {
        if !failed.contains(n) && resolving { return lookupStatus }
        return issues[n] ?? "暂未定位"
    }
    @Published private(set) var routing=false
    @Published private(set) var layer:MapLayer
    @Published private(set) var travel:String?
    @Published private(set) var selected:Int?
    @Published private(set) var radius:Int?
    @Published private(set) var cameraRevision=0
    @Published private(set) var segments:[MapLeg:RoadSection]=[:]
    @Published private(set) var unavailable=Set<MapLeg>()
    @Published var departure:Int?
    @Published var day=Date()
    private var pools=[Int:[PlaceMatching.Candidate]]()
    private var loadTask:Task<Void,Never>?
    private var directionsTask:Task<Void,Never>?
    private var refreshApproaches=Set<MapLeg>()
    private var search:MKLocalSearch?
    private var generation=0
    private let lookup:Lookup?
    private let selector:PlaceSelector?
    private let keywordSearch:PlaceSearch?
    private let world:WorldLookup?
    private let internationalRoads:Routing
    @Published private(set) var cities=[String:WorldCity]()
    private(set) var international=Set<Int>()
    var worldCenter:WorldCity? {
        for n in displayed {
            if let locality=info.rows[n-1].locality,let city=cities[locality] { return city }
        }
        return nil
    }
    private let directions:Routing
    private var hasLoaded=false
    #if DEBUG
    var renderedFrame:[Bool:Int]=[:]
    var reviewPopover:String?
    #endif

    init(_ info:Insight,directions:Routing?=nil,selector:PlaceSelector?=nil,world:WorldLookup?=nil,
         keywordSearch:PlaceSearch?=nil,lookup:Lookup?=nil) {
        self.selector=selector
        self.world=world
        self.internationalRoads=directions ?? { leg,from,to in
            if let road=try? await OverseasRoads.shared.load(leg,from,to) { return road }
            try Task.checkCancellation()
            return try await RoadSection.load(leg,from,to)
        }
        self.keywordSearch=keywordSearch
        self.info=info
        self.lookup=lookup
        self.directions=directions ?? RoadSection.load
        let options=(info.routes ?? []).filter { route in
            route.stops.count>=2 && route.stops.allSatisfy { info.rows.indices.contains($0-1) }
        }
        routes=options.map { $0.roadItinerary(rows:info.rows) }
        areas=info.areas ?? []
        layer=options.isEmpty ? .all : .route(0)
    }

    var activeRoute:Int? {
        if case .route(let i)=layer { return i }
        return nil
    }
    var itinerary:Insight.Route? { activeRoute.map { routes[$0] } }
    var shownRoutes:[Int] { activeRoute.map { [$0] } ?? [] }
    var title:String {
        switch layer {
        case .route(let i): routes[i].label
        case .area(let i): areas[i].label
        case .all: "全部地点"
        }
    }
    var orderedPlaces:[Int] {
        if activeRoute != nil { return displayed }
        return displayed.sorted {
            let left=info.rows[$0-1],right=info.rows[$1-1]
            return (left.mentions ?? left.sources).count > (right.mentions ?? right.sources).count
        }
    }
    func ordinal(_ number:Int) -> Int {
        if let i=itinerary?.stops.firstIndex(of:number) { return i+1 }
        return number
    }
    var all:[Int] { info.rows.indices.map { $0+1 } }
    var displayed:[Int] {
        let indices:[Int]
        switch layer {
        case .all: return all
        case .route(let i): indices=routes[i].stops
        case .area(let i):
            let area=areas[i]
            let coords=area.stops.compactMap { places[$0]?.location.coordinate }
            let inside:[Int]
            if let radius=area.radius,let n=area.stops.first,let center=places[n]?.location {
                inside=all.filter { index in
                    guard let item=places[index] else { return false }
                    return center.distance(from:item.location)<=Double(radius)
                }
            } else if coords.count==area.stops.count,let polygon=MapDrawing.polygon(coords) {
                inside=all.filter { index in
                    guard let item=places[index] else { return false }
                    return MapDrawing.contains(MKMapPoint(item.location.coordinate),in:polygon)
                }
            } else { inside=[] }
            indices=area.stops+inside
        }
        var used=Set<Int>()
        return indices.filter { all.contains($0) && used.insert($0).inserted }
    }
    var shownAreas:[Int] {
        switch layer {
        case .all: Array(areas.indices)
        case .route: []
        case .area(let i): [i]
        }
    }

    func mode(_ index:Int) -> String {
        if index==activeRoute,let travel { return travel }
        let via=Set((routes[index].visits ?? []).dropLast().compactMap(\.via))
        return via.count>1 ? "auto" : via.first ?? routes[index].suggestedMode
    }
    /// Older results sometimes describe a leg only in the route option. Read
    /// the clause bounded by those two names, never another itinerary's text.
    func instruction(_ leg:MapLeg)->String {
        guard let cells=itinerary?.option?.cells,all.contains(leg.from),all.contains(leg.to) else { return "" }
        let start=info.rows[leg.from-1].label,end=info.rows[leg.to-1].label
        for text in cells {
            guard let a=text.range(of:start),let b=text.range(of:end,range:a.upperBound..<text.endIndex) else { continue }
            return String(text[a.upperBound..<b.lowerBound])
        }
        return ""
    }
    private func preferredMode(_ i:Int,_ position:Int)->String {
        let route=routes[i]
        if i==activeRoute,let travel { return travel }
        if i==activeRoute,route.visits==nil,route.mode=="sequence" {
            let clause=instruction(.init(from:route.stops[position],to:route.stops[position+1],mode:"auto"))
            if ["走到","步行","徒步","散步至"].contains(where:clause.contains) { return "walk" }
            if ["打车","驾车"].contains(where:clause.contains) { return "drive" }
        }
        if let visits=route.visits,visits.indices.contains(position),let via=visits[position].via {
            if via != "auto" { return via }
        } else if travel==nil { return route.suggestedMode }
        return "auto"
    }
    private func options(_ i:Int,_ position:Int) -> [MapLeg] {
        let route=routes[i]
        let from=route.stops[position],to=route.stops[position+1]
        let requested=preferredMode(i,position)
        let walking=MapLeg(from:from,to:to,mode:"walk"),driving=MapLeg(from:from,to:to,mode:"drive")
        if requested != "auto" { return [requested=="walk" ? walking : driving] }
        guard let a=places[from],let b=places[to] else { return [walking] }
        // The direct distance chooses which service to try first, never a drawn
        // segment or duration. Compare both modes on the middle range.
        let metres=a.location.distance(from:b.location)
        if metres<950 { return [walking] }
        if metres>2300 { return [driving] }
        return [walking,driving]
    }
    func legs(_ index:Int) -> [MapLeg] {
        (0..<(routes[index].stops.count-1)).map { offset in
            let choices=options(index,offset)
            let first=choices[0]
            let other=MapLeg(from:first.from,to:first.to,mode:first.mode=="walk" ? "drive" : "walk")
            if choices.count==2,let walk=segments[first],let car=segments[other] {
                if (walk.terminalGap==nil) != (car.terminalGap==nil) {
                    return walk.terminalGap==nil ? first : other
                }
                return walk.seconds <= car.seconds+12*60 ? first : other
            }
            if preferredMode(index,offset)=="auto",let alternate=segments[other],
               unavailable.contains(first) || (segments[first]?.terminalGap != nil && alternate.terminalGap==nil) {
                return other
            }
            return first
        }
    }
    var currentLegs:[MapLeg] { activeRoute.map(legs) ?? [] }
    func reserve(for leg:MapLeg)->TravelReserve? {
        TravelReserve(leg:leg,road:segments[leg],from:places[leg.from]?.location,to:places[leg.to]?.location)
    }
    var incomplete:Bool { displayed.contains { places[$0]==nil } || currentLegs.contains { segments[$0]==nil || segments[$0]?.terminalGap != nil } }
    var ready:Bool { !resolving && !routing && !incomplete }
    var hasFailures:Bool {
        displayed.contains { failed.contains($0) } || currentLegs.contains { unavailable.contains($0) || segments[$0]?.terminalGap != nil }
    }
    /// Share only known places and verified sections of the same trip in this
    /// session. Re-numbering visits must not redirect a section to a new stop.
    func reuse(_ source:MapScene,originals:[Int:Int]) {
        guard !hasLoaded else { return }
        cities=source.cities
        for (n,old) in originals where all.contains(n) && source.all.contains(old) {
            let row=info.rows[n-1],prior=source.info.rows[old-1]
            guard row.label==prior.label && row.locality==prior.locality && row.exit==prior.exit else { continue }
            pools[n]=source.pools[old]
            places[n]=source.places[old]
            if source.verified.contains(old) { verified.insert(n) }
            if source.international.contains(old) { international.insert(n) }
        }
        for (from,i) in originals where places[from] != nil {
            for (to,j) in originals where places[to] != nil && i != j {
                for mode in ["walk","drive"] {
                    segments[MapLeg(from:from,to:to,mode:mode)]=source.segments[MapLeg(from:i,to:j,mode:mode)]
                }
            }
        }
    }
    func start() {
        guard !hasLoaded else { return }
        hasLoaded=true
        let pending=all.filter { places[$0]==nil }
        if pending.isEmpty { calculate() } else { load(pending) }
    }
    func retry() {
        guard !resolving && !routing else { return }
        unavailable=[]
        // Keep the last verified piece visible through a network retry.
        refreshApproaches=Set(segments.compactMap { $0.value.terminalGap==nil ? nil : $0.key })
        let pending=all.filter { places[$0]==nil }
        if pending.isEmpty { calculate() } else { load(pending) }
    }
    func cancel() {
        loadTask?.cancel()
        search?.cancel()
        resolving=false
        search=nil
        stopDirections()
        hasLoaded=false
    }
    private func searchFor(_ city:String,_ name:String) async throws -> [MKMapItem] {
        try Task.checkCancellation()
        guard PlaceTrial.safe(city),PlaceTrial.safe(name) else { return [] }
        if let keywordSearch { return try await keywordSearch(city,name) }
        let request=MKLocalSearch.Request()
        request.naturalLanguageQuery=city+" "+name
        let operation=MKLocalSearch(request:request)
        search=operation
        do { return try await operation.start().mapItems }
        catch let error as MKError where error.code == .placemarkNotFound { return [] }
    }

    private func load(_ indices:[Int]) {
        resolving=true
        lookupStatus="正在查找地点"
        failed.subtract(indices)
        for n in indices { pools[n]=nil; issues[n]=nil; verified.remove(n) }
        loadTask=Task { [weak self] in
            guard let self else { return }
            defer { if !Task.isCancelled { resolving=false; search=nil } }
            var pending=indices
            if let world {
                let names=Set(indices.compactMap { self.info.rows[$0-1].locality }).sorted()
                if !names.isEmpty,let regions=try? await world.areas(names) {
                    guard !Task.isCancelled else { return }
                    if !regions.isEmpty {
                        cities.merge(regions) { _,new in new }
                        cameraRevision+=1
                    }
                }
                guard !Task.isCancelled else { return }
                let overseas=indices.filter { self.cities[self.info.rows[$0-1].locality ?? ""] != nil }
                if !overseas.isEmpty {
                    await resolveWorld(overseas,with:world)
                    guard !Task.isCancelled else { return }
                    pending.removeAll(where:overseas.contains)
                    lookupStatus="正在查找地点"
                }
            }
            var uncertain=[PlaceTrial]()
            while !pending.isEmpty {
                guard !Task.isCancelled else { return }
                // A newly selected itinerary goes to the front of the queue.
                let order=displayed
                let n=pending.remove(at:pending.firstIndex(where:order.contains) ?? 0)
                let row=info.rows[n-1]
                var trial=PlaceTrial(number:n,row:row)
                do {
                    let items:[MKMapItem]
                    if let lookup { items=try await lookup(n) }
                    else { items=try await searchFor(trial.locality,row.label) }
                    try Task.checkCancellation()
                    trial.add(items,query:row.label)
                    if selector != nil && !trial.clear {
                        // Do not show speculative pins or route to them while the
                        // name and the branch still need to be disambiguated.
                        uncertain.append(trial)
                    } else {
                        if selector==nil,lookup==nil,trial.local.isEmpty,
                           let word=PlaceMatching.alternativeQuery(row.label) {
                            let more=try await searchFor(trial.locality,word)
                            try Task.checkCancellation()
                            trial.add(more,query:word)
                        }
                        pools[n]=trial.local
                    }
                } catch {
                    guard !Task.isCancelled else { return }
                    pools[n]=[]
                    issues[n]="地图暂不可用"
                }
                if pending.isEmpty || (order.contains(n) && !pending.contains(where:order.contains)) {
                    resolvePlaces()
                }
            }
            if let selector,!uncertain.isEmpty {
                await checkPlaces(uncertain,using:selector)
            }
            if !routing && incomplete && !Task.isCancelled { calculate() }
        }
    }

    /// Render the verified city first, then exact matches, then translated
    /// names. A city centre is never inserted into a route as a missing stop.
    private func resolveWorld(_ indices:[Int],with world:WorldLookup) async {
        var unavailable=false
        for initial in [true,false] {
            let pending=indices.filter { places[$0]==nil }
            guard !pending.isEmpty,!Task.isCancelled else { return }
            lookupStatus=initial ? "正在查找地点" : "正在核对当地名称"
            let questions=pending.map { n -> PlaceQuestion in
                var trial=PlaceTrial(number:n,row:info.rows[n-1])
                trial.add([],query:trial.row.label)
                return trial.question(info:info,routes:routes,placed:places)
            }
            do {
                let result=try await world.places(questions,initial)
                guard !Task.isCancelled else { return }
                unavailable = unavailable || result.offline
                for pin in result.pins {
                    let n=pin.number
                    guard pending.contains(n),pools[n]==nil,
                          let city=cities[info.rows[n-1].locality ?? ""],let item=pin.item(in:city) else { continue }
                    pools[n]=[.init(item:item,cost:0)]
                    verified.insert(n)
                    international.insert(n)
                }
            } catch {
                guard !Task.isCancelled else { return }
                unavailable=true
            }
            if !initial {
                for n in pending where pools[n]==nil {
                    pools[n]=[]
                    issues[n]=unavailable ? "海外地点服务暂不可用" : "未能确认当地名称"
                }
            }
            resolvePlaces()
        }
    }

    /// A lookup is relative to this result only. Context distances are
    /// calculated from confirmed anchors, never the user's location.
    private func checkPlaces(_ trials:[PlaceTrial],using selector:PlaceSelector) async {
        var pending=trials
        var landmarks=[String:MKMapItem]()
        var requested=Set<String>()
        var available=true
        while !pending.isEmpty {
            guard !Task.isCancelled else { return }
            let visible=Set(displayed)
            pending.sort { visible.contains($0.number) && !visible.contains($1.number) }
            var batch=Array(pending.prefix(8))
            pending.removeFirst(batch.count)
            for i in batch.indices where batch[i].queries.count==1 {
                let city=batch[i].locality
                for name in batch[i].landmarkNames {
                    let key=city+"/"+name
                    if requested.insert(key).inserted {
                        let known=places.values.first {
                            $0.name==name && !PlaceMatching.candidates([$0],locality:city).isEmpty
                        }
                        if let known { landmarks[key]=known }
                        else {
                            let hits=(try? await searchFor(city,name)) ?? []
                            guard !Task.isCancelled else { return }
                            let local=PlaceMatching.candidates(hits,locality:city)
                            let exact=local.filter { PlaceMatching.normalized($0.name ?? "")==PlaceMatching.normalized(name) }
                            if exact.count==1 { landmarks[key]=exact.first }
                        }
                    }
                    if let pin=landmarks[key] { batch[i].landmarks.append((name,pin)) }
                }
            }
            var picks=[Int:PlacePick]()
            if available {
                lookupStatus="Codex 正在核对地点"
                let questions=batch.map { $0.question(info:info,routes:routes,placed:places) }
                do {
                    let answer=try await selector(questions)
                    guard !Task.isCancelled else { return }
                    for pick in answer where picks[pick.number]==nil { picks[pick.number]=pick }
                    if picks.count != answer.count || Set(picks.keys) != Set(batch.map(\.number)) {
                        picks=[:]
                        available=false
                    }
                } catch {
                    guard !Task.isCancelled else { return }
                    // If the CLI is unavailable, skip it for the rest of this
                    // pass. Strict local checks and bounded aliases still work.
                    available=false
                }
            }
            var retry=[PlaceTrial]()
            for var trial in batch {
                let n=trial.number
                if let pick=picks[n],(1...10).contains(pick.choice),pick.choice<=trial.choices.count {
                    pools[n]=[trial.choices[pick.choice-1]]
                    verified.insert(n)
                    continue
                }
                if let pick=picks[n],pick.choice==0 { trial.rejectAndRetry(pick.keywords) }
                if !available && !trial.local.isEmpty {
                    pools[n]=trial.local
                } else if trial.nextQuery != nil {
                    retry.append(trial)
                } else {
                    pools[n]=[]
                    issues[n]=trial.hadResults ? "未能确认地点" : "地图暂无结果"
                }
            }
            resolvePlaces()
            if !retry.isEmpty { lookupStatus="正在换词查找" }
            for var trial in retry {
                let n=trial.number
                // Never re-submit an unchanged set of rejected candidates.
                while let word=trial.nextQuery {
                    do {
                        let hits=try await searchFor(trial.locality,word)
                        try Task.checkCancellation()
                        trial.add(hits,query:word)
                        #if DEBUG
                        if Bundle.main.bundleIdentifier=="studio.dataflow.review" {
                            print("Lookup retry",trial.row.label,word,"candidates",trial.choices.count)
                        }
                        #endif
                    } catch {
                        guard !Task.isCancelled else { return }
                        pools[n]=[]
                        issues[n]="地图暂不可用"
                        break
                    }
                    if trial.clear || trial.corroborated(in:pools,routes:routes) {
                        pools[n]=trial.local
                        verified.insert(n)
                        break
                    }
                    if available && (!trial.choices.isEmpty || (trial.nextQuery==nil && trial.queries.count<3)) {
                        pending.append(trial)
                        break
                    }
                    if trial.nextQuery==nil {
                        pools[n]=available ? [] : trial.local
                        issues[n]=trial.hadResults ? "未能确认地点" : "地图暂无结果"
                    }
                }
            }
            if !retry.isEmpty { resolvePlaces() }
        }
    }

    private func resolvePlaces() {
        let next=PlaceMatching.resolve(pools,routes:routes)
        failed=Set(pools.keys.filter { next[$0]==nil })
        let changed=Set(all.filter { next[$0] !== places[$0] })
        if !changed.isEmpty {
            segments=segments.filter { !changed.contains($0.key.from) && !changed.contains($0.key.to) }
            unavailable=unavailable.filter { !changed.contains($0.from) && !changed.contains($0.to) }
            places=next
        }
        let refresh=changed.contains(where:displayed.contains)
        if refresh || (activeRoute==nil && !changed.isEmpty) {
            routes=routes.map { VisitOrder.improve($0,places:places) }
            cameraRevision+=1
            calculate()
        }
    }
    func show(_ layer:MapLayer) {
        switch layer {
        case .route(let i) where !routes.indices.contains(i): return
        case .area(let i) where !areas.indices.contains(i): return
        default:break
        }
        if self.layer != layer {
            travel=nil
            departure=nil
        }
        self.layer=layer
        fit()
        calculate()
    }
    func setTravel(_ mode:String) {
        guard activeRoute != nil,["auto","walk","drive"].contains(mode) else { return }
        travel=mode
        fit()
        calculate()
    }
    func fit() {
        selected=nil
        radius=nil
        cameraRevision+=1
    }
    func focus(_ number:Int) {
        guard all.contains(number) else { return }
        if !displayed.contains(number) { show(.all) }
        selected=number
        radius=nil
        cameraRevision+=1
    }
    func setRadius(_ metres:Int?) {
        guard let selected, places[selected] != nil else { return }
        if let metres, !(50...100000).contains(metres) { return }
        radius=metres
        cameraRevision+=1
    }
    var nearby:[Int] {
        guard let selected,let center=places[selected]?.location,let radius else { return [] }
        return all.filter { n in
            guard let item=places[n],n != selected else { return false }
            return item.location.distance(from:center)<=Double(radius)
        }
    }
    private func stopDirections() {
        generation+=1
        directionsTask?.cancel()
        routing=false
    }
    private func calculate() {
        stopDirections()
        guard let index=activeRoute else { return }
        let token=generation
        let choices=(0..<(routes[index].stops.count-1)).map { (options(index,$0),preferredMode(index,$0)) }
        let pairs=choices.filter { (keys,_) in
            guard let key=keys.first else { return false }
            return places[key.from] != nil && places[key.to] != nil
        }
        guard !pairs.isEmpty else { return }
        routing=true
        directionsTask=Task { [weak self] in
            guard let self else { return }
            defer {
                if generation==token {
                    routing=false
                    if selected==nil { cameraRevision+=1 }
                }
            }
            for (keys,mode) in pairs {
                var todo=keys
                while !todo.isEmpty {
                    let key=todo.removeFirst()
                    guard !Task.isCancelled,token==generation else { return }
                    guard let a=places[key.from],let b=places[key.to] else { continue }
                    if (segments[key]==nil || refreshApproaches.contains(key)) && !unavailable.contains(key) {
                        let overseas=international.contains(key.from) && international.contains(key.to)
                        let query=overseas ? internationalRoads : directions
                        let result=try? await query(key,a,b)
                        guard !Task.isCancelled,token==generation else { return }
                        refreshApproaches.remove(key)
                        if let result,result.line.pointCount>1 {
                            let replaced=segments[key] != nil
                            segments[key]=result
                            if replaced && selected != nil { cameraRevision+=1 }
                        } else if segments[key]==nil { unavailable.insert(key) }
                    }
                    if mode=="auto",keys.count==1,key==keys[0],
                       unavailable.contains(key) || segments[key]?.terminalGap != nil {
                        todo.append(MapLeg(from:key.from,to:key.to,mode:key.mode=="walk" ? "drive" : "walk"))
                    }
                }
            }
        }
    }

    var drawing:MapDrawing {
        let shown=radius==nil ? displayed : all
        var d=MapDrawing(points:shown.filter { places[$0] != nil })
        for index in shownRoutes {
            for key in legs(index) {
                // No synthetic line, even during loading, a lookup failure or a mode change.
                guard let segment=segments[key] else { continue }
                d.paths.append(.init(id:d.paths.count,route:index,line:segment.line))
            }
        }
        for index in shownAreas {
            let area=areas[index]
            let coords=area.stops.compactMap { places[$0]?.location.coordinate }
            guard coords.count==area.stops.count,let first=coords.first else { continue }
            if let r=area.radius,coords.count==1,(50...100000).contains(r) {
                d.zones.append(.init(id:index,circle:MKCircle(center:first,radius:Double(r))))
            } else if area.radius==nil,let polygon=MapDrawing.polygon(coords) {
                d.zones.append(.init(id:index,polygon:polygon))
            }
        }
        if let selected,let item=places[selected],let radius {
            d.zones.append(.init(id:-1,circle:MKCircle(center:item.location.coordinate,radius:Double(radius))))
        }
        return d
    }

    var caption:String {
        if let radius,let n=selected {
            return "以"+info.rows[n-1].label+"为中心，显示直线距离在"+Self.distance(Double(radius))+"内的地点。"
        }
        switch layer {
        case .all:return routes.isEmpty ? info.summary : ""
        case .route(let i):
            let stops=routes[i].stops
            guard let start=stops.first,let end=stops.last else { return "" }
            let first=info.rows[start-1].label
            return start==end ? "从"+first+"出发，最后回到原点。" : "从"+first+"到"+info.rows[end-1].label+"。"
        case .area(let i):
            let area=areas[i]
            if let metres=area.radius,let n=area.stops.first,all.contains(n) {
                return "以"+info.rows[n-1].label+"为中心，半径"+Self.distance(Double(metres))+"。沿路距离可能更长。"
            }
            return "按所选地点依次围合，仅供对照位置。"
        }
    }
    var summary:String {
        if let radius { return "半径 \(Self.distance(Double(radius))) 内另有 \(nearby.count) 处" }
        if resolving && displayed.contains(where:{ places[$0]==nil }) { return lookupStatus }
        if routing { return "正在规划路线" }
        let found=displayed.filter { places[$0] != nil }.count
        if activeRoute != nil {
            let legs=currentLegs
            let parts=legs.compactMap { segments[$0] }
            let reserves=legs.compactMap { reserve(for:$0) }
            if !reserves.isEmpty {
                let allowance=reserves.reduce(0) { $0+$1.minutes }
                let mapped=legs.reduce(0) { total,leg in
                    total+(segments[leg].map { $0.minutes+leg.boardingMinutes } ?? 0)
                }
                let total=mapped==0 ? "" : "路上约 "+Self.duration(mapped+allowance)+"，含"
                let whereFound=found<displayed.count ? "已定位 \(found)/\(displayed.count) 处，" : ""
                return whereFound+total+"预留 "+Self.duration(allowance)
            }
            guard !parts.isEmpty else { return caption }
            let metres=parts.reduce(0) { $0+$1.distance }
            let buffer=legs.reduce(0) { $0+$1.boardingMinutes }
            let minutes=parts.reduce(buffer) { $0+$1.minutes }
            let title=Set(legs.map(\.mode)).count==1 ? legs[0].title : "路上"
            return title+" "+Self.distance(metres)+"，约 "+Self.duration(minutes)
                + (buffer>0 ? "，含上下车 \(buffer) 分钟" : "")
        }
        if found<displayed.count { return "已定位 \(found)/\(displayed.count) 处" }
        if drawing.zones.count<shownAreas.count { return "部分范围无法围合，已保留地点" }
        if case .area(let i)=layer {
            let count="包含 \(found) 个已定位地点"
            if let r=areas[i].radius { return "半径 \(Self.distance(Double(r)))，"+count }
            return "参考范围，"+count
        }
        return "已定位 \(found) 处"
    }
    nonisolated static func duration(_ minutes:Int)->String {
        if minutes<60 { return "\(minutes) 分钟" }
        return "\(minutes/60) 小时"+(minutes%60==0 ? "" : " \(minutes%60) 分钟")
    }
    nonisolated static func distance(_ metres:Double) -> String {
        if metres<1000 { return "\(Int(metres.rounded())) 米" }
        return String(format:"%.1f 公里",metres/1000)
    }
}
