import SwiftUI

/// The glyph is small and quiet. Its click target is intentionally larger.
struct SourceCount:View {
    let count:Int
    var highlighted=false
    var body:some View {
        Text("\(count)").font(.system(size:10.5,weight:.regular,design:.rounded))
            .monospacedDigit().lineLimit(1).fixedSize().padding(.horizontal,4)
            .frame(minWidth:16,minHeight:15)
            .foregroundStyle(highlighted ? .white : Color.readingInk)
            .background(.white.opacity(highlighted ? 0.22 : 0.10),in:RoundedRectangle(cornerRadius:5))
            .frame(minWidth:23,minHeight:24,alignment:.top)
            .contentShape(Rectangle())
    }
}

/// A citation is always actionable, including when several sources support the same advice.
struct SourceLinks:View {
    let ids:[String]
    @EnvironmentObject private var ws:Workspace
    @State private var open=false
    @State private var hover=false

    var body:some View {
        Button {
            if ids.count==1,let id=ids.first { ws.open(id:id) }
            else { open=true }
        } label: {
            SourceCount(count:ids.count,highlighted:hover)
        }.buttonStyle(.plain).onHover { hover=$0 }
            .accessibilityLabel("查看 \(ids.count) 篇来源笔记").help("查看 \(ids.count) 篇来源笔记")
            .popover(isPresented:$open,arrowEdge:.leading) {
                VStack(alignment:.leading,spacing:9) {
                    HStack {
                        Text("来源笔记").font(.headline)
                        Spacer()
                        Button("只看这些") {
                            open=false
                            ws.filter=NoteFilter(ids:Set(ids),group:"来源笔记")
                            ws.expanded=false
                        }.buttonStyle(CapsuleAction(subtle:true,height:29)).disabled(ws.previewing)
                    }
                    ScrollView {
                        LazyVStack(spacing:12) {
                            ForEach(ids,id:\.self) { id in
                                if let note=ws.notes.first(where:{ $0.id==id }) {
                                    Button { open=false; ws.show(note) } label: {
                                        HStack(spacing:11) {
                                            MiniCover(note:note,width:65)
                                            VStack(alignment:.leading,spacing:4) {
                                                Text(note.title).lineLimit(2)
                                                Text(note.author.name).lineLimit(1).foregroundStyle(Color.quiet)
                                            }.frame(maxWidth:.infinity,alignment:.leading)
                                            Image(systemName:"chevron.right").font(.caption).foregroundStyle(Color.quiet)
                                        }.frame(height:54).multilineTextAlignment(.leading).contentShape(Rectangle())
                                    }.buttonStyle(.plain)
                                }
                            }
                        }
                    }.frame(height:min(342,CGFloat(ids.count)*66))
                }.padding(16).frame(width:333).font(.system(size:13)).preferredColorScheme(.dark)
            }
    }
}

struct InsightHeader:View {
    @EnvironmentObject private var ws:Workspace
    var compact=false
    var expanded=false
    var jump:((Int)->Void)?

    var body:some View {
        ViewThatFits(in:.horizontal) {
            HStack(spacing:4) {
                topic.fixedSize()
                Spacer(minLength:2)
                controls
            }
            VStack(alignment:.leading,spacing:7) {
                HStack(spacing:5) {
                    Spacer(minLength:4)
                    controls
                }
                topic
            }
        }.frame(minHeight:35)
    }
    private var topic:some View {
        HStack(alignment:.top,spacing:2) {
            Text(ws.insight?.title ?? "分析")
                .font(.system(size:expanded ? 23 : compact ? 18 : 20,weight:.medium))
                .foregroundStyle(.white).lineSpacing(4).lineLimit(3)
                .fixedSize(horizontal:false,vertical:true).accessibilityAddTraits(.isHeader)
                .help(ws.insight?.title ?? "分析")
            if let ids=ws.result?.citations,!ids.isEmpty {
                SourceLinks(ids:ids)
            }
        }
    }
    @ViewBuilder private var controls:some View {
        if ws.sections.count>1 {
            Menu {
                ForEach(ws.sections.indices,id:\.self) { i in
                    let part=ws.sections[i]
                    Button { if let jump { jump(i) } else { ws.expand(i) } } label: {
                        Label(part.heading(at:i,hasMap:!ws.maps.isEmpty),systemImage:part.icon)
                    }
                }
            } label: {
                Image(systemName:"list.bullet").font(.system(size:14)).frame(width:23,height:27).contentShape(Rectangle())
            }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help("目录").accessibilityLabel("目录")
        }
        if expanded {
            IconButton("返回笔记列表","arrow.down.right.and.arrow.up.left",dimension:29,size:15) { ws.expanded=false }
        } else {
            IconButton("展开分析","arrow.up.left.and.arrow.down.right",dimension:27,size:13) { ws.expand() }
            IconButton("收起分析","minus",dimension:27,size:14) { ws.collapsed=true }
        }
    }
}

struct Followups:View {
    @EnvironmentObject private var ws:Workspace
    private var prompts:[String] {
        var seen=Set<String>()
        return Array(ws.sections.flatMap(\.followups).filter { seen.insert($0).inserted }.prefix(4))
    }
    var body:some View {
        if !prompts.isEmpty {
            VStack(alignment:.leading,spacing:7) {
                Line().padding(.bottom,7)
                ForEach(prompts,id:\.self) { prompt in
                    Button {
                        let base=ws.result?.request.query ?? ""
                        ws.focusSearch(base+(base.hasSuffix("。") ? "" : "。")+prompt)
                    } label: {
                        HStack {
                            Text(prompt).multilineTextAlignment(.leading)
                            Spacer()
                            Image(systemName:"arrow.right")
                        }.frame(minHeight:34).contentShape(Rectangle())
                    }.buttonStyle(.plain).font(.system(size:14))
                }
            }.disabled(ws.busy)
        }
    }
}

private struct Lead:View {
    let info:Insight
    var body:some View {
        SectionSummary(index:0,part:info).font(.system(size:15)).foregroundStyle(.white.opacity(0.88)).lineSpacing(6)
            .fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
    }
}

struct RightInsight:View {
    let info:Insight
    @EnvironmentObject private var ws:Workspace
    var body:some View {
        ScrollViewReader { proxy in
            VStack(alignment:.leading,spacing:6) {
                InsightHeader { index in
                    if ws.sections[index].kind=="map" || (ws.sections[index].kind=="plan" && ws.currentMap?.itinerary != nil) { ws.expand(index) }
                    else { proxy.scrollTo(index,anchor:.top) }
                }
                ScrollView {
                    VStack(alignment:.leading,spacing:24) {
                        if let scene=ws.currentMap {
                            PreviewArticle(info:info,scene:scene)
                        } else {
                            Lead(info:info)
                            PreviewSections()
                        }
                        Followups()
                    }.frame(maxWidth:.infinity,alignment:.leading).padding(.vertical,10)
                        .padding(.bottom,ws.currentMap==nil ? 16 : 0)
                }.scrollIndicators(.hidden)
                .safeAreaInset(edge:.bottom,alignment:.center,spacing:0) {
                    if let scene=ws.currentMap { JourneySave(scene:scene,store:ws.plans) }
                }
                #if DEBUG
                .onChange(of:ws.focusSection) {
                    if !ws.expanded,let index=ws.focusSection { proxy.scrollTo(index,anchor:.top) }
                }
                #endif
            }
        }.id(ws.result?.id)
    }
}

private struct PreviewSections:View {
    @EnvironmentObject private var ws:Workspace
    var hasItinerary=false
    var body:some View {
        ForEach(ws.sections.indices,id:\.self) { i in
            if i != ws.selectedMap && (!hasItinerary || ws.sections[i].kind != "plan") {
                AnalysisSection(index:i,part:ws.sections[i],wide:false).id(i)
            }
        }
    }
}

private struct PreviewArticle:View {
    let info:Insight
    @ObservedObject var scene:MapScene
    var body:some View {
        if scene.itinerary==nil { Lead(info:info) }
        MapPreview(scene:scene)
        if scene.itinerary != nil { RouteBook(scene:scene,compact:true) }
        PreviewSections(hasItinerary:scene.itinerary != nil)
    }
}

struct LeftInsight:View {
    let info:Insight
    @EnvironmentObject private var ws:Workspace
    private var plain:Bool { ws.sections.count==1 && ["overview","groups","timeline"].contains(info.kind) }
    var body:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:14) {
                InsightHeader(compact:true)
                SectionSummary(index:0,part:info).font(.system(size:14)).lineSpacing(5).foregroundStyle(Color.readingInk)
                if let scene=ws.currentMap { MapPreview(scene:scene,compact:true) }
                if plain {
                    VStack(spacing:3) {
                        group("全部笔记",ws.notes.count,ws.filter.group==nil) { ws.filter.resetGroup() }
                        ForEach(info.rows.indices,id:\.self) { i in
                            let row=info.rows[i]
                            group(row.label,row.sources.count,ws.filter.ids==Set(row.sources)) { ws.filter.focus(row) }
                        }
                    }
                } else {
                    VStack(spacing:0) {
                        ForEach(ws.sections.indices,id:\.self) { i in
                            let part=ws.sections[i]
                            Button { ws.expand(i) } label: {
                                HStack(spacing:8) {
                                    Image(systemName:part.icon).foregroundStyle(Color.focusInk).frame(width:17)
                                    Text(part.heading(at:i,hasMap:!ws.maps.isEmpty)).font(.system(size:14))
                                        .lineLimit(2).multilineTextAlignment(.leading)
                                    Spacer(minLength:0)
                                    Image(systemName:"chevron.right").font(.caption2).foregroundStyle(Color.quiet)
                                }.padding(.vertical,9).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }
                }
                Followups()
            }.padding(.bottom,17)
        }.scrollIndicators(.hidden)
            .id(ws.result?.id)
    }
    private func group(_ name:String,_ count:Int,_ active:Bool,press:@escaping ()->Void) -> some View {
        Button(action:press) {
            HStack(spacing:6) {
                Text(name).lineLimit(2).multilineTextAlignment(.leading)
                Spacer(minLength:0)
                Text("\(count)").monospacedDigit().foregroundStyle(Color.quiet)
            }.font(.system(size:13.5)).padding(.horizontal,10).padding(.vertical,9).contentShape(Rectangle())
                .background(.white.opacity(active ? 0.105 : 0),in:RoundedRectangle(cornerRadius:10))
        }.buttonStyle(.plain)
    }
}

struct HorizontalInsight:View {
    let info:Insight
    @EnvironmentObject private var ws:Workspace
    private var plain:Bool { ws.sections.count==1 && ["overview","groups","timeline"].contains(info.kind) }

    var body:some View {
        VStack(spacing:0) {
            GeometryReader { area in
                let summaryWidth=min(530,area.size.width*0.4)
                let mapWidth=min(254,area.size.width*0.23)
                let available=area.size.width-summaryWidth-16-(ws.currentMap==nil ? 0 : mapWidth+16)
                let visible=max(1,min(ws.sections.count,Int(available/134)))
                HStack(spacing:16) {
                    VStack(alignment:.leading,spacing:5) {
                        InsightHeader(compact:area.size.width<980)
                        SectionSummary(index:0,part:info).font(.system(size:14)).lineSpacing(4)
                            .foregroundStyle(Color.readingInk)
                            .lineLimit(area.size.width<980 ? 2 : 3).help(info.summary)
                    }.frame(width:summaryWidth,alignment:.leading)
                    if let scene=ws.currentMap {
                        MapPreview(scene:scene,compact:true).frame(width:mapWidth)
                    }
                    ScrollView(.horizontal) {
                        HStack(spacing:0) {
                            if plain {
                                let count=max(1,min(info.rows.count,Int((area.size.width-summaryWidth-16)/138)))
                                ForEach(info.rows.indices,id:\.self) { i in
                                    let row=info.rows[i]
                                    Button { ws.filter.focus(row) } label: {
                                        VStack(spacing:6) {
                                            if let date=row.date {
                                                Text(date).font(.system(size:15,weight:.light)).monospacedDigit()
                                            } else {
                                                HStack(alignment:.firstTextBaseline,spacing:4) {
                                                    Text("\(row.sources.count)").font(.system(size:23,weight:.light)).monospacedDigit()
                                                    Text("篇").font(.system(size:13))
                                                }
                                            }
                                            Text(row.label).lineLimit(2).font(.system(size:13)).foregroundStyle(Color.quiet)
                                        }
                                        .padding(.horizontal,10)
                                        .frame(width:(area.size.width-summaryWidth-16)/CGFloat(count),height:78).contentShape(Rectangle())
                                        .background(.white.opacity(ws.filter.ids==Set(row.sources) ? 0.07 : 0))
                                    }.buttonStyle(.plain).overlay(alignment:.leading) { Line(vertical:true) }.help(row.explanation)
                                }
                            } else {
                                ForEach(ws.sections.indices,id:\.self) { i in
                                    let part=ws.sections[i]
                                    let title=part.heading(at:i,hasMap:!ws.maps.isEmpty)
                                    HStack(alignment:.top,spacing:1) {
                                        Button { ws.expand(i) } label: {
                                            VStack(alignment:.leading,spacing:8) {
                                                Image(systemName:part.icon).foregroundStyle(Color.focusInk).font(.system(size:15))
                                                Text(title).font(.system(size:14)).lineLimit(2).multilineTextAlignment(.leading)
                                            }.contentShape(Rectangle())
                                        }.buttonStyle(.plain).help(title)
                                        SourceLinks(ids:part.sources).padding(.top,24)
                                    }.padding(.horizontal,13)
                                        .frame(width:max(1,available/CGFloat(visible)),height:78,alignment:.leading)
                                        .overlay(alignment:.leading) { Line(vertical:true) }
                                }
                            }
                        }.scrollTargetLayout()
                    }.scrollTargetBehavior(.viewAligned).scrollIndicators(.automatic)
                }
            }.frame(height:ws.currentMap==nil ? 120 : 140)
        }.id(ws.result?.id)
    }
}
