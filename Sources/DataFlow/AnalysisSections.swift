import SwiftUI

struct SectionSummary:View {
    let index:Int
    let part:Insight
    @EnvironmentObject private var ws:Workspace

    var body:some View {
        if let scene=ws.maps[index] {
            MapCaption(scene:scene)
        } else if !part.summary.isEmpty {
            Text(part.summary)
        }
    }

    private struct MapCaption:View {
        @ObservedObject var scene:MapScene
        var body:some View {
            if !scene.caption.isEmpty { Text(scene.caption).help(scene.caption) }
        }
    }
}

struct AnalysisSection:View {
    let index:Int
    let part:Insight
    let wide:Bool
    var articleWidth:CGFloat=0
    @EnvironmentObject private var ws:Workspace
    private var checks:Int { part.rows.indices.filter { ws.checked.contains(key($0)) }.count }
    private func key(_ row:Int) -> String { "\(index)/\(row)" }
    private var showsHeading:Bool {
        index>0 || ws.sections.count>1 || !["groups","overview"].contains(part.kind)
    }
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            if showsHeading {
                Line().padding(.bottom,5)
                HStack(spacing:9) {
                    Text(part.heading(at:index,hasMap:!ws.maps.isEmpty))
                        .font(.system(size:wide ? 20 : 18,weight:.medium))
                        .foregroundStyle(Color.focusInk).lineSpacing(4)
                        .fixedSize(horizontal:false,vertical:true).accessibilityAddTraits(.isHeader)
                    Spacer(minLength:0)
                    if part.kind=="checklist" {
                        Text("\(checks)/\(part.rows.count)").monospacedDigit().foregroundStyle(Color.quiet)
                            .accessibilityLabel("已完成 \(checks) 项，共 \(part.rows.count) 项")
                    }
                    if !wide && part.columns != nil {
                        IconButton("展开对比表","tablecells",dimension:25,size:13) { ws.expand(index) }
                    }
                }
            }
            if index>0 {
                SectionSummary(index:index,part:part).font(.system(size:wide ? 15 : 14)).lineSpacing(6)
                    .foregroundStyle(Color.readingInk)
                    .fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
            }
            if let scene=ws.maps[index] {
                if ws.selectedMap==index && wide {
                    PlaceList(scene:scene)
                } else {
                    Button { ws.expand(index) } label: {
                        Label("查看地图",systemImage:"map")
                    }.buttonStyle(CapsuleAction())
                }
            } else if wide,let columns=part.columns,!columns.isEmpty,
                      articleWidth >= 138 + CGFloat(columns.count)*118 {
                comparison(columns)
            } else {
                VStack(alignment:.leading,spacing:part.kind=="plan" || part.kind=="timeline" ? 0 : 21) {
                    ForEach(part.rows.indices,id:\.self) { i in
                        row(i)
                    }
                }
            }
        }.frame(maxWidth:.infinity,alignment:.leading)
    }

    @ViewBuilder private func row(_ i:Int) -> some View {
        let data=part.rows[i]
        let time=part.kind=="plan" || part.kind=="timeline"
        let checked=ws.checked.contains(key(i))
        HStack(alignment:.top,spacing:10) {
            if time {
                VStack(spacing:5) {
                    Circle().fill(Color.clockInk).frame(width:6,height:6).padding(.top,6)
                    if i != part.rows.count-1 { Line(vertical:true) } else { Spacer(minLength:0) }
                }.frame(width:9)
            } else if part.kind=="checklist" {
                Button { ws.toggleCheck(key(i)) } label: {
                    Image(systemName:checked ? "checkmark.circle.fill" : "circle")
                        .font(.system(size:18)).foregroundStyle(checked ? Color.focusInk : .quiet)
                        .frame(width:23,height:24).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel(data.label)
                    .accessibilityValue(checked ? "已完成" : "未完成").help(checked ? "取消完成" : "标记完成")
            } else if part.kind=="cautions" {
                Image(systemName:"exclamationmark.circle").foregroundStyle(Color.quiet).font(.system(size:16))
                    .padding(.top,4)
            }
            VStack(alignment:.leading,spacing:6) {
                if time,let value=data.value ?? data.date {
                    Text(value).font(.system(size:wide ? 13.5 : 12.5,weight:.regular)).foregroundStyle(Color.clockInk)
                        .monospacedDigit().fixedSize(horizontal:false,vertical:true)
                }
                if part.kind=="facts",let value=data.value {
                    Text(value).font(.system(size:18,weight:.medium)).monospacedDigit().foregroundStyle(Color.timeInk)
                }
                HStack(alignment:.top,spacing:2) {
                    heading(data,checked:checked)
                    SourceLinks(ids:data.sources)
                }
                if let cells=data.cells,let columns=part.columns {
                    Grid(alignment:.topLeading,horizontalSpacing:12,verticalSpacing:6) {
                        ForEach(cells.indices,id:\.self) { j in
                            if columns.indices.contains(j) {
                                GridRow {
                                    Text(columns[j]).foregroundStyle(Color.timeInk).frame(maxWidth:84,alignment:.leading)
                                    Text(cells[j]).foregroundStyle(Color.readingInk).frame(maxWidth:.infinity,alignment:.leading)
                                }
                            }
                        }
                    }.font(.system(size:14)).lineSpacing(4).fixedSize(horizontal:false,vertical:true)
                } else if !data.explanation.isEmpty {
                    Text(data.explanation).font(.system(size:wide ? 15 : 14)).lineSpacing(wide ? 6 : 5)
                        .foregroundStyle(checked ? Color.quiet : Color.readingInk)
                        .fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
                }
            }.padding(.bottom,time && i != part.rows.count-1 ? 22 : 0)
        }.frame(maxWidth:.infinity,alignment:.leading).fixedSize(horizontal:false,vertical:true)
    }

    @ViewBuilder private func heading(_ row:Insight.Row,checked:Bool) -> some View {
        let title=Text(row.label).font(.system(size:wide ? 17 : 16,weight:.medium))
            .strikethrough(checked).foregroundStyle(checked ? Color.quiet : .white)
            .multilineTextAlignment(.leading).fixedSize(horizontal:false,vertical:true)
        if part.kind=="groups" || part.kind=="overview" || part.kind=="timeline" {
            Button {
                if row.sources.count==1,let id=row.sources.first { ws.open(id:id) }
                else { ws.focusGroup(row) }
            } label: {
                title.contentShape(Rectangle())
            }.buttonStyle(.plain).help(row.sources.count>1 ? "筛选这一组笔记" : "查看原帖")
        } else if part.kind=="options",let (map,route)=ws.routeNamed(row.label,at:index) {
            Button {
                ws.selectedMap=map
                ws.maps[map]?.show(.route(route))
                ws.expand()
            } label: {
                HStack(spacing:6) {
                    title
                    Image(systemName:"map").font(.system(size:13)).foregroundStyle(Color.focusInk)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).help("在地图上看这条路线")
        } else { title }
    }

    private func comparison(_ columns:[String]) -> some View {
        let cell=floor((articleWidth-138)/CGFloat(columns.count))-12
        return Grid(alignment:.topLeading,horizontalSpacing:12,verticalSpacing:12) {
                GridRow {
                    Text(part.kind=="options" ? "方案" : "笔记").frame(width:136,alignment:.leading)
                    ForEach(columns.indices,id:\.self) { i in
                        Text(columns[i]).frame(width:cell,alignment:.leading)
                            .fixedSize(horizontal:false,vertical:true)
                    }
                }.foregroundStyle(Color.timeInk).fontWeight(.regular)
                ForEach(part.rows.indices,id:\.self) { i in
                    let row=part.rows[i]
                    Line().gridCellUnsizedAxes(.horizontal)
                    GridRow {
                        HStack(alignment:.top,spacing:2) {
                            heading(row,checked:false)
                            SourceLinks(ids:row.sources)
                        }.frame(width:136,alignment:.leading)
                        let cells=row.cells ?? []
                        ForEach(cells.indices,id:\.self) { j in
                            Text(cells[j]).foregroundStyle(Color.readingInk).lineSpacing(5).frame(width:cell,alignment:.leading)
                                .fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
                        }
                    }
                }
        }.font(.system(size:14)).padding(.bottom,9)
    }
}

private struct MappedArticle:View {
    @ObservedObject var scene:MapScene
    @EnvironmentObject private var ws:Workspace
    let info:Insight
    let width:CGFloat
    var body:some View {
        if scene.activeRoute != nil {
            VStack(alignment:.leading,spacing:12) {
                HStack {
                    Button { scene.show(.all); ws.focusSection=nil } label: {
                        Label("全部分析",systemImage:"list.bullet")
                    }.buttonStyle(CapsuleAction(subtle:true,height:32))
                    Spacer()
                    IconButton("返回笔记列表","arrow.down.right.and.arrow.up.left",dimension:29,size:15) { ws.expanded=false }
                }
                ScrollViewReader { proxy in
                    ScrollView {
                        RouteBook(scene:scene).padding(.trailing,14)
                    }.id(scene.layer)
                        .safeAreaInset(edge:.bottom,alignment:.center,spacing:0) {
                            JourneySave(scene:scene,store:ws.plans)
                        }
                        .onChange(of:scene.selected) {
                            if let n=scene.selected,let i=scene.itinerary?.stops.firstIndex(of:n) {
                                proxy.scrollTo("visit-\(i)",anchor:.top)
                            }
                        }
                }
            }
        } else if case .area=scene.layer {
            VStack(alignment:.leading,spacing:14) {
                HStack {
                    Text(scene.title).font(.system(size:21,weight:.medium))
                    Spacer()
                    IconButton("全部分析","list.bullet") { scene.show(.all) }
                    IconButton("返回笔记列表","arrow.down.right.and.arrow.up.left") { ws.expanded=false }
                }
                ScrollView {
                    VStack(alignment:.leading,spacing:17) {
                        Text(scene.caption).foregroundStyle(Color.readingInk)
                        PlaceList(scene:scene)
                    }.padding(.trailing,14)
                }
            }
        } else { InsightArticle(info:info,width:width) }
    }
}

struct ExpandedInsight:View {
    let info:Insight
    @EnvironmentObject private var ws:Workspace

    var body:some View {
        GeometryReader { space in
            let column=ws.currentMap==nil ? min(space.size.width,785) : min(625,max(351,space.size.width*0.41))
            HStack(alignment:.top,spacing:36) {
                if let scene=ws.currentMap {
                    MapInspector(scene:scene).id(scene.id)
                        .frame(width:max(340,space.size.width-column-36))
                        .ground(.notes)
                }
                Group {
                    if let scene=ws.currentMap {
                        MappedArticle(scene:scene,info:info,width:column).id(scene.id)
                    } else { InsightArticle(info:info,width:column) }
                }.frame(width:column).ground(ws.currentMap==nil ? .notes : .right)
            }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.top)
        }
        .workspaceBackground()
    }

}

// This must be a mounted View. Calling a helper on a newly constructed
// ExpandedInsight bypasses SwiftUI's installation of its environment objects.
private struct InsightArticle:View {
    let info:Insight
    let width:CGFloat
    @EnvironmentObject private var ws:Workspace
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body:some View {
        let sections=ws.sections
        ScrollViewReader { proxy in
            VStack(alignment:.leading,spacing:6) {
                InsightHeader(expanded:true) { i in
                    if ws.maps[i] != nil { ws.selectedMap=i }
                    withAnimation(WorkspaceMotion.selection(reduced)) { proxy.scrollTo(i,anchor:.top) }
                }
                ScrollView {
                    VStack(alignment:.leading,spacing:23) {
                        SectionSummary(index:0,part:info).font(.system(size:16.5)).lineSpacing(7)
                            .foregroundStyle(.white.opacity(0.88))
                            .textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
                        ForEach(sections.indices,id:\.self) { i in
                            AnalysisSection(index:i,part:sections[i],wide:true,articleWidth:width).id(i)
                        }
                        Followups()
                    }.frame(maxWidth:.infinity,alignment:.leading).padding(.top,12).padding(.bottom,40).padding(.trailing,12)
                }
                .onAppear { if let index=ws.focusSection { proxy.scrollTo(index,anchor:.top) } }
                .onChange(of:ws.focusSection) { if let index=ws.focusSection { proxy.scrollTo(index,anchor:.top) } }
            }
        }
    }
}
