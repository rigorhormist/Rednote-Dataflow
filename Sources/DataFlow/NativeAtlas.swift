import AppKit
import SwiftUI
import MapKit

/// Apply the camera once the map has its final AppKit bounds, including after a split-view resize.
final class FittedMap:MKMapView {
    // The macOS scale occupies the top 42 pt and a marker sits above its anchor.
    static let scaleClearance:CGFloat = 42 + 54 + 8
    var fitRequest:MKMapRect?
    var onResize:(()->Void)?
    var didFit:(()->Void)?
    var interactive=false
    private var fitting=false
    private var lastSize=CGSize.zero

    override func layout() {
        super.layout()
        if lastSize != bounds.size {
            lastSize=bounds.size
            onResize?()
        }
        scheduleFit()
    }

    func scheduleFit() {
        guard !fitting,fitRequest != nil,bounds.width>60,bounds.height>60 else { return }
        fitting=true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.fitting=false
            guard let rect=self.fitRequest,!rect.isNull,self.window != nil else { return }
            self.fitRequest=nil
            let dx=min(self.interactive ? 54.0 : 23.0,self.bounds.width*0.18)
            let dy=min(self.interactive ? 60.0 : 33.0,self.bounds.height*0.23)
            let top=self.interactive ? min(Self.scaleClearance,self.bounds.height*0.34) : dy
            self.setVisibleMapRect(rect,edgePadding:NSEdgeInsets(top:top,left:dx,bottom:dy,right:dx),animated:false)
            self.didFit?()
        }
    }
}

private final class NumberedStop:MKPointAnnotation {
    var number=0
}

struct NativeAtlas:NSViewRepresentable {
    @ObservedObject var scene:MapScene
    let interactive:Bool
    let expand:()->Void

    func makeCoordinator() -> Coordinator { Coordinator(scene:scene,interactive:interactive,expand:expand) }
    func makeNSView(context:Context) -> FittedMap {
        let map=FittedMap(frame:.zero)
        let configuration=MKStandardMapConfiguration(elevationStyle:.flat,emphasisStyle:.muted)
        configuration.pointOfInterestFilter = .excludingAll
        map.preferredConfiguration=configuration
        map.appearance=NSAppearance(named:.darkAqua)
        map.isRotateEnabled=false
        map.isPitchEnabled=false
        map.showsPitchControl=false
        map.showsCompass=false
        map.showsScale=interactive
        map.showsZoomControls=interactive
        map.showsUserTrackingButton=false
        map.showsUserLocation=false
        map.isScrollEnabled=interactive
        map.isZoomEnabled=interactive
        map.interactive=interactive
        map.onResize={ [weak coordinator=context.coordinator,weak map] in
            if let map { coordinator?.fit(map) }
        }
        map.delegate=context.coordinator
        return map
    }
    func updateNSView(_ map:FittedMap,context:Context) {
        context.coordinator.refresh(map)
    }
    static func dismantleNSView(_ map:FittedMap,coordinator:Coordinator) {
        map.delegate=nil
        map.onResize=nil
        map.didFit=nil
    }

    @MainActor
    final class Coordinator:NSObject,MKMapViewDelegate {
        let scene:MapScene
        let interactive:Bool
        let expand:()->Void
        private var previousRevision = -1
        private var previousCount = -1
        private var previousRoads = -1
        private var drawing=MapDrawing(points:[])
        private var points=[NumberedStop]()
        private var bounds=MKMapRect.null
        private var revision = -1

        init(scene:MapScene,interactive:Bool,expand:@escaping ()->Void) {
            self.scene=scene; self.interactive=interactive; self.expand=expand
        }
        func refresh(_ map:FittedMap) {
            guard previousRevision != scene.cameraRevision || previousCount != scene.places.count ||
                    previousRoads != scene.segments.count else { return }
            previousRevision=scene.cameraRevision
            previousCount=scene.places.count
            previousRoads=scene.segments.count
            map.removeAnnotations(points)
            map.removeOverlays(map.overlays)
            drawing=scene.drawing
            bounds = .null
            points=drawing.points.compactMap { index in
                guard let item=scene.places[index] else { return nil }
                let pin=NumberedStop()
                pin.number=index
                pin.coordinate=item.location.coordinate
                pin.title=scene.info.rows[index-1].label
                let p=MKMapPoint(pin.coordinate)
                bounds=bounds.union(MKMapRect(x:p.x,y:p.y,width:1,height:1))
                return pin
            }
            for zone in drawing.zones {
                if let area=zone.polygon { add(area,to:map) }
                if let area=zone.circle { add(area,to:map) }
            }
            for path in drawing.paths { add(path.line,to:map) }
            map.addAnnotations(points)
            fit(map)
        }

        private func add(_ overlay:MKOverlay,to map:MKMapView) {
            bounds=bounds.union(overlay.boundingMapRect)
            map.addOverlay(overlay,level:.aboveRoads)
        }

        func fit(_ map:FittedMap) {
            if bounds.isNull,let city=scene.worldCenter {
                let c=MKMapPoint(city.coordinate)
                let half=3900*MKMapPointsPerMeterAtLatitude(city.lat)
                bounds=MKMapRect(x:c.x-half,y:c.y-half,width:half*2,height:half*2)
            }
            guard !bounds.isNull else { return }
            var target=bounds
            if interactive,let n=scene.selected,let item=scene.places[n] {
                let p=MKMapPoint(item.location.coordinate)
                let half=max(410,Double(scene.radius ?? 0)*1.08)*MKMapPointsPerMeterAtLatitude(item.location.coordinate.latitude)
                target=MKMapRect(x:p.x-half,y:p.y-half,width:half*2,height:half*2)
            } else {
                let scale=MKMapPointsPerMeterAtLatitude(MKCoordinateRegion(target).center.latitude)
                let minimum=scale*390
                target=target.insetBy(dx:-max(0,(minimum-target.width)*0.5),
                                      dy:-max(0,(minimum-target.height)*0.5))
            }
            #if DEBUG
            revision = -1
            scene.renderedFrame[interactive]=nil
            map.didFit={ [weak self] in
                guard let self else { return }
                self.revision=self.previousRevision
            }
            #endif
            map.fitRequest=target
            map.scheduleFit()
        }

        #if DEBUG
        func mapViewDidFinishRenderingMap(_ mapView:MKMapView,fullyRendered:Bool) {
            if fullyRendered && revision==scene.cameraRevision {
                scene.renderedFrame[interactive]=revision
            }
        }
        #endif

        func mapView(_ mapView:MKMapView,regionDidChangeAnimated animated:Bool) {
            guard interactive else { return }
            // On manual pan and zoom the pins may enter the scale's corner again.
            // Leave the map camera alone and temporarily hide the scale in that case.
            let covered=points.contains { point in
                let p=mapView.convert(point.coordinate,toPointTo:mapView)
                let y=mapView.isFlipped ? p.y-mapView.bounds.minY : mapView.bounds.maxY-p.y
                return p.x >= -22 && p.x <= 268 && y >= -20 && y < FittedMap.scaleClearance-3
            }
            if mapView.showsScale == covered { mapView.showsScale = !covered }
        }

        func mapView(_ mapView:MKMapView,rendererFor overlay:MKOverlay) -> MKOverlayRenderer {
            if let line=overlay as? MKPolyline,
               let path=drawing.paths.first(where:{ $0.line === line }) {
                let renderer=MKPolylineRenderer(polyline:line)
                renderer.strokeColor=NSColor(ink(path.route))
                renderer.lineWidth=interactive ? 5 : 3.5
                renderer.lineJoin = .round
                renderer.lineCap = .round
                return renderer
            }
            for zone in drawing.zones {
                let renderer:MKOverlayPathRenderer
                if let c=overlay as? MKCircle,zone.circle===c { renderer=MKCircleRenderer(circle:c) }
                else if let p=overlay as? MKPolygon,zone.polygon===p { renderer=MKPolygonRenderer(polygon:p) }
                else { continue }
                let color=NSColor(ink(zone.id))
                renderer.fillColor=color.withAlphaComponent(0.18)
                renderer.strokeColor=color
                renderer.lineWidth=2.1
                return renderer
            }
            return MKOverlayRenderer(overlay:overlay)
        }

        func mapView(_ mapView:MKMapView,viewFor annotation:MKAnnotation) -> MKAnnotationView? {
            if let group=annotation as? MKClusterAnnotation {
                let label="\(group.memberAnnotations.count)处"
                let view=MKAnnotationView(annotation:group,reuseIdentifier:nil)
                view.image=badge(label,group:true)
                view.displayPriority = .required
                view.toolTip=group.memberAnnotations.compactMap { ($0 as? NumberedStop)?.title }.joined(separator:"、")
                view.setAccessibilityLabel("放大查看"+label+"地点")
                return view
            }
            guard let point=annotation as? NumberedStop else { return nil }
            let chosen=interactive && point.number==scene.selected
            let view:MKAnnotationView
            if interactive {
                let marker=MKMarkerAnnotationView(annotation:point,reuseIdentifier:nil)
                marker.markerTintColor=chosen ? NSColor(Color.focusInk) : .white
                marker.glyphTintColor=NSColor(Color.graphite)
                marker.glyphText=String(scene.ordinal(point.number))
                marker.titleVisibility = .adaptive
                marker.subtitleVisibility = .hidden
                marker.animatesWhenAdded=false
                view=marker
            } else {
                view=MKAnnotationView(annotation:point,reuseIdentifier:nil)
                view.image=badge(String(scene.ordinal(point.number)),group:false)
            }
            view.clusteringIdentifier=chosen ? nil : "places"
            view.displayPriority=chosen ? .required : .defaultHigh
            view.collisionMode = .circle
            view.canShowCallout=false
            view.toolTip=point.title
            view.setAccessibilityLabel("\(scene.ordinal(point.number)) 号，"+(point.title ?? "地点"))
            return view
        }

        func mapView(_ mapView:MKMapView,didSelect view:MKAnnotationView) {
            if let group=view.annotation as? MKClusterAnnotation {
                let members=group.memberAnnotations.compactMap { $0 as? NumberedStop }
                if interactive {
                    mapView.deselectAnnotation(group,animated:false)
                    mapView.showAnnotations(members,animated:!NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
                } else { expand() }
            } else if let pin=view.annotation as? NumberedStop {
                if !interactive { expand() }
                scene.focus(pin.number)
            }
        }

        private func badge(_ text:String,group:Bool) -> NSImage {
            let h:CGFloat=interactive ? 29 : 21
            let w=group ? h*1.72 : h
            let rect=NSRect(x:0,y:0,width:w,height:h)
            let image=NSImage(size:rect.size)
            image.lockFocus()
            let shape=NSBezierPath(roundedRect:rect.insetBy(dx:0.6,dy:0.6),xRadius:h*0.5,yRadius:h*0.5)
            (group ? NSColor(Color.focusInk) : .white).setFill()
            shape.fill()
            NSColor.black.withAlphaComponent(0.55).setStroke()
            shape.lineWidth=1
            shape.stroke()
            let title=NSAttributedString(string:text,attributes:[
                .font:NSFont.systemFont(ofSize:interactive ? 13 : 11,weight:.semibold),
                .foregroundColor:NSColor(Color.graphite)])
            let size=title.size()
            title.draw(at:NSPoint(x:(w-size.width)/2,y:(h-size.height)/2))
            image.unlockFocus()
            return image
        }
    }
}
