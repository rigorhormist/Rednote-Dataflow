import MapKit
import Foundation

struct WorldCity:Decodable {
    let name,region,zone:String
    let lat,lon:Double
    var coordinate:CLLocationCoordinate2D { .init(latitude:lat,longitude:lon) }
    var valid:Bool {
        region.count==2 && region != "CN" && !name.isEmpty && abs(lat)<85 && CLLocationCoordinate2DIsValid(coordinate)
            && TimeZone(identifier:zone) != nil
    }
}

struct WorldResult:Decodable {
    struct Place:Decodable {
        let number:Int
        let name,address,zone,origin:String
        let lat,lon:Double
        func item(in city:WorldCity)->MKMapItem? {
            let coordinate=CLLocationCoordinate2D(latitude:lat,longitude:lon)
            guard city.valid,zone==city.zone,["wiki","osm"].contains(origin),!name.isEmpty,
                  CLLocationCoordinate2DIsValid(coordinate),abs(lat)<85 else { return nil }
            let pos=CLLocation(latitude:lat,longitude:lon)
            guard pos.distance(from:CLLocation(latitude:city.lat,longitude:city.lon))<=45_200 else { return nil }
            let pin=MKMapItem(location:pos,address:MKAddress(fullAddress:address,shortAddress:city.name))
            pin.name=name
            pin.timeZone=TimeZone(identifier:zone)
            return pin
        }
    }
    let pins:[Place]
    let offline:Bool
}

struct WorldLookup {
    var areas:@MainActor ([String]) async throws -> [String:WorldCity]
    var places:@MainActor ([PlaceQuestion],Bool) async throws -> WorldResult
}

extension Service {
    func worldLookup(searchID:String)->WorldLookup {
        WorldLookup(areas:{ [self] names in
            struct Answer:Decodable { let cities:[String:WorldCity] }
            let answer:Answer=try await self.call("worldAreas",["searchID":searchID,"localities":names])
            return answer.cities.filter { names.contains($0.key) && $0.value.valid }
        },places:{ [self] questions,initial in
            let id=UUID().uuidString
            let places=try JSONSerialization.jsonObject(with:JSONEncoder().encode(questions))
            let batch:[String:Any]=["searchID":searchID,"places":places,"stage":initial ? "initial" : "complete"]
            return try await withTaskCancellationHandler {
                try Task.checkCancellation()
                return try await self.call("worldPlaces",["id":id,"batch":batch])
            } onCancel:{
                Task { @MainActor in try? await self.ok("stopWorld",["id":id]) }
            }
        })
    }
}

/// OSRM roads are fetched only for visible international legs. Public POIs only.
/// All scenes share a one-request-per-second gate and a bounded in-memory cache.
@MainActor
final class OverseasRoads {
    static let shared=OverseasRoads()
    private var next=ContinuousClock.now
    private let client:URLSession
    private var cache=[String:RoadSection]()
    init() {
        let config=URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest=10
        config.timeoutIntervalForResource=15
        config.httpShouldSetCookies=false
        config.urlCache=nil
        client=URLSession(configuration:config)
    }
    struct Response:Decodable {
        struct Route:Decodable {
            struct Geometry:Decodable { let coordinates:[[Double]] }
            struct Leg:Decodable {
                struct Step:Decodable {
                    struct Maneuver:Decodable { let type:String; let modifier:String? }
                    let name:String
                    let distance:Double
                    let maneuver:Maneuver
                }
                let summary:String
                let steps:[Step]
            }
            let distance:Double
            let duration:Double
            let geometry:Geometry
            let legs:[Leg]
        }
        let code:String
        let routes:[Route]
    }

    static func decode(_ data:Data,leg:MapLeg,from a:MKMapItem,to b:MKMapItem)throws -> RoadSection? {
        let response=try JSONDecoder().decode(Response.self,from:data)
        guard response.code=="Ok",let route=response.routes.first,route.legs.count==1,
              (2...100_000).contains(route.geometry.coordinates.count),
              route.duration>0,route.duration<7*86400,route.distance>0,route.distance<5_000_000 else { return nil }
        let coords=route.geometry.coordinates.compactMap { point -> CLLocationCoordinate2D? in
            guard point.count==2 else { return nil }
            let c=CLLocationCoordinate2D(latitude:point[1],longitude:point[0])
            return CLLocationCoordinate2DIsValid(c) && abs(c.latitude)<85 ? c : nil
        }
        guard coords.count==route.geometry.coordinates.count else { return nil }
        let stepNames=["left":"左转","right":"右转","straight":"直行","slight left":"向左前方",
                       "slight right":"向右前方","sharp right":"向右后方","sharp left":"向左后方","uturn":"掉头"]
        let steps=route.legs[0].steps.compactMap { step -> RoadSection.Step? in
            guard step.distance>0,step.distance<5_000_000,step.maneuver.type != "arrive" else { return nil }
            let action=step.maneuver.type=="depart" ? "出发" : stepNames[step.maneuver.modifier ?? ""] ?? "继续"
            let street=step.name.isEmpty ? "" : "，沿"+String(step.name.prefix(64))+"前行"
            return RoadSection.Step(instruction:action+street,metres:step.distance)
        }
        let line=MKPolyline(coordinates:coords,count:coords.count)
        return RoadSection(name:String(route.legs[0].summary.prefix(90)),line:line,distance:route.distance,
                           seconds:route.duration,steps:steps).checked(from:a,to:b,driving:leg.mode=="drive")
    }

    func load(_ leg:MapLeg,_ from:MKMapItem,_ to:MKMapItem) async throws -> RoadSection? {
        func point(_ item:MKMapItem)->String {
            let c=item.location.coordinate
            return String(format:"%.6f,%.6f",locale:Locale(identifier:"en_US_POSIX"),c.longitude,c.latitude)
        }
        let mode=leg.mode=="walk" ? "foot" : "car"
        let pair=point(from)+";"+point(to)
        let key=mode+pair
        if let section=cache[key] { return section }
        let path="https://routing.openstreetmap.de/routed-"+mode+"/route/v1/driving/"+pair
        guard let url=URL(string:path+"?steps=true&overview=full&geometries=geojson") else { return nil }
        while next>ContinuousClock.now { try await Task.sleep(until:next,clock:.continuous) }
        try Task.checkCancellation()
        if let section=cache[key] { return section }
        next=ContinuousClock.now.advanced(by:.milliseconds(1100))
        var request=URLRequest(url:url)
        request.setValue("DataFlow-macOS/1.6 (studio.dataflow.desktop; travel directions)",forHTTPHeaderField:"User-Agent")
        let (data,response)=try await client.data(for:request)
        try Task.checkCancellation()
        guard (response as? HTTPURLResponse)?.statusCode==200,data.count<6_000_000 else { return nil }
        if let section=try Self.decode(data,leg:leg,from:from,to:to) {
            if cache.count>=192 { cache.removeAll(keepingCapacity:true) }
            cache[key]=section
            return section
        }
        return nil
    }
}
