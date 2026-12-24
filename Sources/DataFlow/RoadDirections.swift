import MapKit

struct RoadSection {
    struct Step {
        let instruction:String
        let metres:Double
    }
    let name:String
    let line:MKPolyline
    let distance:Double
    let seconds:Double
    var steps:[Step]=[]
    /// An actual directions result may stop at road access to a pier or park.
    /// The remainder has no geometry and must never be drawn or navigated.
    private(set) var terminalGap:Double?
    var minutes:Int { max(1,Int(ceil(seconds/60))) }
    func connects(_ a:MKMapItem,_ b:MKMapItem,driving:Bool)->Bool {
        guard line.pointCount>1 else { return false }
        let tolerance=driving ? 130.0 : 75.0
        let points=line.points()
        return points[0].distance(to:MKMapPoint(a.location.coordinate))<=tolerance &&
            points[line.pointCount-1].distance(to:MKMapPoint(b.location.coordinate))<=tolerance
    }

    func checked(from a:MKMapItem,to b:MKMapItem,driving:Bool)->Self? {
        if connects(a,b,driving:driving) { return self }
        guard line.pointCount>1 else { return nil }
        let points=line.points()
        let start=points[0].distance(to:MKMapPoint(a.location.coordinate))
        let end=points[line.pointCount-1].distance(to:MKMapPoint(b.location.coordinate))
        let direct=a.location.distance(from:b.location)
        // A misplaced origin, a far-off destination or an approach covering
        // little of the trip is not reliable enough to use even as a partial.
        guard start<=(driving ? 130 : 75),end<=min(600,direct*0.4),end>0 else { return nil }
        var approach=self
        approach.terminalGap=end
        if let last=steps.last,last.instruction.contains("到达目的地") {
            approach.steps.removeLast()
        }
        return approach
    }

    static func preferred(_ choices:[Self]) -> Self? {
        let usable=choices.filter {
            $0.line.pointCount>1 && $0.distance.isFinite && $0.distance>0 &&
            $0.seconds.isFinite && $0.seconds>0 && $0.seconds<7*86400
        }
        let complete=usable.filter { $0.terminalGap==nil }
        let valid=complete.isEmpty ? usable : complete
        guard let fastest=valid.map(\.seconds).min() else { return nil }
        // For nearly identical travel times prefer less distance.
        return valid.filter { $0.seconds<=fastest+min(45,fastest*0.04) }
            .min { $0.distance==$1.distance ? $0.seconds<$1.seconds : $0.distance<$1.distance }
    }
    @MainActor static func load(_ leg:MapLeg,_ from:MKMapItem,_ to:MKMapItem) async throws -> Self? {
        let request=MKDirections.Request()
        // A venue ID can be routed to a different entrance hundreds of metres
        // away. Ask for roads to the chosen pins and check the snapped ends.
        request.source=MKMapItem(location:from.location,address:nil)
        request.destination=MKMapItem(location:to.location,address:nil)
        request.transportType=leg.mode=="walk" ? .walking : .automobile
        request.requestsAlternateRoutes=true
        let directions=MKDirections(request:request)
        let response=try await withTaskCancellationHandler {
            try await directions.calculate()
        } onCancel: { directions.cancel() }
        return preferred(response.routes.map { route in
            let steps=route.steps.compactMap { step -> Step? in
                let text=step.instructions.trimmingCharacters(in:.whitespacesAndNewlines)
                guard !text.isEmpty else { return nil }
                return Step(instruction:text,metres:step.distance)
            }
            return RoadSection(name:route.name,line:route.polyline,distance:route.distance,
                               seconds:route.expectedTravelTime,steps:steps)
        }.compactMap { $0.checked(from:from,to:to,driving:leg.mode=="drive") })
    }
}

extension MapLeg {
    var title:String { mode=="drive" ? "驾车" : "步行" }
    var symbol:String { mode=="drive" ? "car" : "figure.walk" }

    @MainActor @discardableResult func open(in scene:MapScene,transit:Bool=false) -> Bool {
        guard let a=scene.places[from],let b=scene.places[to] else { return false }
        let type=transit ? MKLaunchOptionsDirectionsModeTransit :
            (mode=="drive" ? MKLaunchOptionsDirectionsModeDriving : MKLaunchOptionsDirectionsModeWalking)
        return MKMapItem.openMaps(with:[a,b],launchOptions:[MKLaunchOptionsDirectionsModeKey:type])
    }
}
