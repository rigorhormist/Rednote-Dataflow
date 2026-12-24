import SwiftUI
import MapKit

func ink(_ index:Int) -> Color {
    let colors=[Color.focusInk,Color(red:1,green:0.78,blue:0.49),Color.mint,Color.pink]
    return colors[max(0,index)%colors.count]
}
func routeIcon(_ mode:String) -> String {
    ["walk":"figure.walk","drive":"car","auto":"point.topleft.down.to.point.bottomright.curvepath"][mode] ?? "map"
}

struct StopNumber:View {
    let number:Int
    var selected=false
    var size:CGFloat=24
    var body:some View {
        Text("\(number)").monospacedDigit().font(.system(size:size*0.5,weight:.bold))
            .foregroundStyle(Color.graphite).frame(width:size,height:size)
            .background(selected ? Color.focusInk : Color.white,in:Circle())
            .overlay { Circle().strokeBorder(Color.black.opacity(0.6),lineWidth:1) }
    }
}

struct AtlasCanvas:View {
    @ObservedObject var scene:MapScene
    var interactive=false
    @EnvironmentObject private var ws:Workspace
    var body:some View {
        Group {
            if scene.drawing.points.isEmpty && scene.worldCenter==nil {
                VStack(spacing:9) {
                    if scene.resolving || (scene.places.isEmpty && scene.failed.isEmpty) {
                        ProgressView().controlSize(.small)
                        Text(scene.lookupStatus)
                    } else {
                        Image(systemName:"map").font(.system(size:21))
                        Text("暂时无法定位")
                        if interactive {
                            Button("重新查找") { scene.retry() }.buttonStyle(CapsuleAction())
                        } else {
                            Button("查看地点") { ws.expand(ws.selectedMap) }.buttonStyle(.plain).foregroundStyle(Color.focusInk)
                        }
                    }
                }.font(.system(size:13)).foregroundStyle(Color.quiet)
                    .frame(maxWidth:.infinity,maxHeight:.infinity).background(.white.opacity(0.05))
            } else {
                NativeAtlas(scene:scene,interactive:interactive) { ws.expand(ws.selectedMap) }
                    .id(scene.id)
                    .accessibilityLabel(scene.info.title)
                    .overlay(alignment:.bottom) {
                        if let city=scene.worldCenter {
                            VStack(spacing:6) {
                                if scene.drawing.points.isEmpty {
                                    HStack(spacing:8) {
                                        Text(scene.resolving ? scene.lookupStatus : "暂未定位到站点")
                                        if !scene.resolving {
                                            Button("重试") { scene.retry() }.buttonStyle(.plain).foregroundStyle(Color.focusInk)
                                        }
                                    }.font(.system(size:13)).padding(.horizontal,12).frame(height:30)
                                        .background(.regularMaterial,in:Capsule())
                                }
                                InternationalCredits(city:city)
                            }.padding(.bottom,5)
                        }
                    }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius:12))
        .task(id:scene.id) { scene.start() }
    }

}

private struct InternationalCredits:View {
    let city:WorldCity
    @State private var sources=false
    var body:some View {
        HStack(spacing:5) {
            Link("© OpenStreetMap",destination:URL(string:"https://www.openstreetmap.org/copyright")!)
            Link(destination:URL(string:"https://www.openstreetmap.org/fixthemap")!) {
                Image(systemName:"pencil").frame(width:17,height:20)
            }.help("纠正地图").accessibilityLabel("纠正地图")
            Button { sources.toggle() } label:{
                Image(systemName:"info.circle").frame(width:17,height:20)
            }.buttonStyle(.plain).accessibilityLabel("地图来源").popover(isPresented:$sources) {
                VStack(alignment:.leading,spacing:11) {
                    Text(city.name).font(.headline)
                    Link("城市位置来自 GeoNames",destination:URL(string:"https://www.geonames.org/")!)
                    Link("地点来自 Wikipedia 与 OpenStreetMap",destination:URL(string:"https://en.wikipedia.org/")!)
                    Link("道路由 FOSSGIS OSRM 计算",destination:URL(string:"https://routing.openstreetmap.de/about.html")!)
                }.font(.body).padding(16)
            }
        }.font(.system(size:11)).foregroundStyle(.white).tint(.white)
            .padding(.horizontal,9).background(.black.opacity(0.74),in:Capsule())
    }
}

struct MapPreview:View {
    @ObservedObject var scene:MapScene
    var compact=false
    @EnvironmentObject private var ws:Workspace
    var body:some View {
        AtlasCanvas(scene:scene)
            .frame(height:compact ? 130 : 182)
            .onTapGesture { ws.expand(ws.selectedMap) }
            .help("展开地图")
            .overlay(alignment:.topTrailing) {
                IconButton("展开地图，\(scene.info.title)","arrow.up.left.and.arrow.down.right",dimension:27,size:12) {
                    ws.expand(ws.selectedMap)
                }.background(.black.opacity(0.58),in:Circle()).padding(8)
            }
    }
}

/// Keyboard navigation remains available if the map tiles or a place are unavailable.
struct PlaceList:View {
    @ObservedObject var scene:MapScene
    @State private var expanded=false
    var body:some View {
        let ordered=scene.orderedPlaces
        VStack(alignment:.leading,spacing:18) {
            ForEach(expanded ? ordered : Array(ordered.prefix(6)),id:\.self) { n in
                let row=scene.info.rows[n-1]
                VStack(alignment:.leading,spacing:5) {
                    HStack(alignment:.top,spacing:2) {
                        Button { scene.focus(n) } label: {
                            HStack(spacing:9) {
                                StopNumber(number:scene.ordinal(n),selected:scene.selected==n)
                                Text(row.label).font(.system(size:16,weight:.medium))
                            }.multilineTextAlignment(.leading).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        SourceLinks(ids:row.references)
                        if scene.failed.contains(n) { Text(scene.locationStatus(n)).font(.system(size:12)).foregroundStyle(Color.quiet) }
                    }
                    TipList(row:row).padding(.leading,33)
                }
            }
            if ordered.count>6 {
                Button(expanded ? "收起地点" : "再看 \(ordered.count-6) 个地点") { expanded.toggle() }
                    .buttonStyle(.plain).foregroundStyle(Color.disclosureInk)
            }
        }.onChange(of:scene.layer) { expanded=false }
    }
}

struct TipList:View {
    let row:Insight.Row
    var compact=false
    @State private var expanded=false
    var body:some View {
        let items=row.suggestions
        let limit=compact ? 1 : 2
        VStack(alignment:.leading,spacing:6) {
            ForEach(items.indices.prefix(expanded ? items.count : limit),id:\.self) { index in
                let tip=items[index]
                HStack(alignment:.top,spacing:6) {
                    Text("·").font(.system(size:17,weight:.semibold)).foregroundStyle(Color.disclosureInk).accessibilityHidden(true)
                    Text(tip.text).font(.system(size:compact ? 13.5 : 14.5))
                        .foregroundStyle(Color.readingInk).lineSpacing(5)
                        .fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
                    if tip.sources != row.references { SourceLinks(ids:tip.sources) }
                }
            }
            if items.count>limit {
                Button { expanded.toggle() } label: {
                    HStack(spacing:5) {
                        Text(expanded ? "收起" : "展开其余 \(items.count-limit) 条")
                        Image(systemName:expanded ? "chevron.up" : "chevron.down").font(.system(size:10))
                    }.font(.system(size:12.5)).foregroundStyle(Color.disclosureInk).frame(minHeight:24).contentShape(Rectangle())
                }.buttonStyle(.plain).padding(.leading,11)
            }
        }
    }
}

enum MapPanel:String,Identifiable { case trips,travel,layers,time
    var id:String { rawValue }
}

struct MapControlStyle:ButtonStyle {
    var highlighted=false
    func makeBody(configuration:Configuration) -> some View {
        Face(label:configuration.label,highlighted:highlighted,pressed:configuration.isPressed)
    }
    private struct Face:View {
        let label:Configuration.Label
        let highlighted,pressed:Bool
        @State private var over=false
        var body:some View {
            label.font(.system(size:14,weight:.medium))
                .padding(.horizontal,12).frame(minHeight:40)
                .background((highlighted ? Color.focusInk : .white)
                    .opacity(pressed ? 0.22 : over ? 0.16 : highlighted ? 0.12 : 0.072),
                    in:RoundedRectangle(cornerRadius:12))
                .contentShape(RoundedRectangle(cornerRadius:12)).onHover { over=$0 }
        }
    }
}

struct JourneyControls:View {
    @ObservedObject var scene:MapScene
    var editing=false
    var onTravel:((String)->Void)?
    @State private var panel:MapPanel?
    private func visible(_ item:MapPanel)->Binding<Bool> {
        Binding(get:{ panel==item },set:{ panel=$0 ? item : nil })
    }
    private func present(_ item:MapPanel) { panel=panel==item ? nil : item }
    private func option(_ title:String,_ icon:String,_ active:Bool,detail:String="",action:@escaping ()->Void)->some View {
        Button { panel=nil;action() } label: {
            HStack(spacing:11) {
                Image(systemName:icon).foregroundStyle(active ? Color.focusInk : Color.quiet).frame(width:21)
                VStack(alignment:.leading,spacing:4) {
                    Text(title).font(.system(size:14.5,weight:.medium))
                    if !detail.isEmpty {
                        Text(detail).font(.system(size:12.5)).foregroundStyle(Color.quiet).lineLimit(2)
                    }
                }.multilineTextAlignment(.leading).fixedSize(horizontal:false,vertical:true)
                Spacer(minLength:5)
                if active { Image(systemName:"checkmark").font(.system(size:13)).foregroundStyle(Color.focusInk) }
            }.padding(.horizontal,10).padding(.vertical,9).frame(minHeight:38)
                .background(.white.opacity(active ? 0.095 : 0),in:RoundedRectangle(cornerRadius:10))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
    }
    private var tripPicker:some View {
        VStack(alignment:.leading,spacing:5) {
            Text("行程").font(.system(size:13)).foregroundStyle(Color.quiet).padding(.leading,10).padding(.top,5)
            ForEach(scene.routes.indices,id:\.self) { i in
                let trip=scene.routes[i]
                let caption=trip.stops.map { scene.info.rows[$0-1].label }.joined(separator:" → ")
                option(trip.label,routeIcon(trip.suggestedMode),scene.layer == .route(i),detail:caption) {
                    scene.show(.route(i))
                }
            }
        }.padding(10).frame(width:315).preferredColorScheme(.dark)
    }
    private var layerPicker:some View {
        VStack(alignment:.leading,spacing:4) {
            option("全部地点","map",scene.layer == .all) { scene.show(.all) }
            ForEach(scene.areas.indices,id:\.self) { i in
                option(scene.areas[i].label,"circle.dashed",scene.layer == .area(i)) { scene.show(.area(i)) }
            }
        }.padding(10).frame(width:247).preferredColorScheme(.dark)
    }
    var body:some View {
        HStack(spacing:8) {
            if !editing {
                if !scene.routes.isEmpty {
                    Button { present(.trips) } label: {
                        HStack(spacing:9) {
                            Image(systemName:"point.topleft.down.to.point.bottomright.curvepath").foregroundStyle(Color.focusInk)
                            Text(scene.activeRoute==nil ? "选择行程" : scene.title)
                                .font(.system(size:16,weight:.medium)).lineLimit(1)
                            Spacer(minLength:0)
                            Image(systemName:"chevron.down").font(.system(size:11)).foregroundStyle(Color.disclosureInk)
                        }
                    }.buttonStyle(MapControlStyle(highlighted:true)).help("切换行程")
                        .accessibilityLabel("选择行程").accessibilityValue(scene.title)
                        .popover(isPresented:visible(.trips),arrowEdge:.top) { tripPicker }
                } else { Text(scene.title).font(.system(size:16,weight:.medium));Spacer() }
            }
            if let index=scene.activeRoute {
                let mode=scene.mode(index)
                let label=mode=="auto" ? "自动" : mode=="walk" ? "步行" : "驾车"
                Button { present(.travel) } label: {
                    HStack(spacing:6) {
                        Image(systemName:mode=="auto" ? "arrow.triangle.branch" : routeIcon(mode))
                        Text(label)
                        Image(systemName:"chevron.down").font(.system(size:10))
                    }
                }.buttonStyle(MapControlStyle()).fixedSize()
                    .help("交通方式").accessibilityLabel("交通方式").accessibilityValue(label)
                    .popover(isPresented:visible(.travel),arrowEdge:.top) {
                        VStack(alignment:.leading,spacing:4) {
                            ForEach(["auto","walk","drive"],id:\.self) { choice in
                                option(choice=="walk" ? "步行" : choice=="drive" ? "驾车" : "自动",
                                       choice=="auto" ? "arrow.triangle.branch" : routeIcon(choice),mode==choice,
                                       detail:choice=="auto" ? "按每段路程选择" : "") {
                                    if let onTravel { onTravel(choice) } else { scene.setTravel(choice) }
                                }
                            }
                        }.padding(9).frame(width:194).preferredColorScheme(.dark)
                    }
            }
            if editing { Spacer(minLength:0) }
            if !editing && (!scene.routes.isEmpty || !scene.areas.isEmpty) {
                IconButton("全部地点与范围","square.3.layers.3d",dimension:36,size:17) { present(.layers) }
                    .popover(isPresented:visible(.layers),arrowEdge:.top) { layerPicker }
            }
            IconButton("显示全图","arrow.up.left.and.down.right.magnifyingglass",dimension:36,size:16) { scene.fit() }
        }
    }
}

struct MapInspector:View {
    @ObservedObject var scene:MapScene
    @EnvironmentObject private var ws:Workspace
    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            AtlasCanvas(scene:scene,interactive:true)
                .overlay(alignment:.bottomLeading) {
                    if let n=scene.selected { PinDetails(scene:scene,number:n).padding(12) }
                }
            JourneyControls(scene:scene)
            HStack(spacing:8) {
                Text(scene.summary).font(.system(size:13)).foregroundStyle(Color.quiet).lineLimit(2)
                Spacer(minLength:0)
                if scene.hasFailures {
                    Button("重试") { scene.retry() }.buttonStyle(.plain).foregroundStyle(Color.focusInk)
                        .disabled(scene.routing || scene.resolving)
                }
            }.frame(minHeight:19)
        }.padding(.bottom,18)
    }
}

struct PinDetails:View {
    @ObservedObject var scene:MapScene
    let number:Int
    var body:some View {
        let row=scene.info.rows[number-1]
        VStack(alignment:.leading,spacing:7) {
            HStack(spacing:5) {
                StopNumber(number:scene.ordinal(number),selected:true)
                Text(row.label).font(.system(size:15,weight:.medium)).lineLimit(1)
                Spacer(minLength:2)
                IconButton("取消选择","xmark",dimension:25,size:12) { scene.fit() }
            }
            if let place=scene.places[number] {
                let name=(place.name==row.label ? nil : place.name)
                Text([name,place.address?.fullAddress ?? row.locality].compactMap { $0 }.joined(separator:"，"))
                    .lineLimit(2).foregroundStyle(Color.readingInk).font(.system(size:13)).textSelection(.enabled)
                HStack {
                    Picker("附近范围",selection:Binding(get:{ scene.radius ?? 0 },set:{ scene.setRadius($0==0 ? nil : $0) })) {
                        Text("不画圈").tag(0)
                        ForEach([500,1000,3000,5000,10000],id:\.self) { r in Text(MapScene.distance(Double(r))).tag(r) }
                    }.labelsHidden().fixedSize().help("附近范围")
                    Spacer()
                    Button { place.openInMaps(launchOptions:nil) } label: {
                        Label("打开地图",systemImage:"arrow.up.right")
                    }.buttonStyle(CapsuleAction(subtle:true))
                }
                if !scene.nearby.isEmpty {
                    Text(scene.nearby.map { scene.info.rows[$0-1].label }.joined(separator:"、"))
                        .foregroundStyle(Color.focusInk).font(.system(size:13)).lineLimit(2)
                }
            } else { Text(scene.locationStatus(number)).foregroundStyle(Color.quiet) }
        }.padding(12).frame(maxWidth:300)
            .background(.regularMaterial,in:RoundedRectangle(cornerRadius:14))
    }
}
