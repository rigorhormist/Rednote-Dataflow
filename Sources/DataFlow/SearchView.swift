import SwiftUI

struct SearchView:View {
    @EnvironmentObject private var ws:Workspace
    @Environment(\.accessibilityReduceMotion) private var reduced
    let images:Namespace.ID
    private var hasPanel:Bool { ws.insight != nil && !ws.collapsed }
    private var waiting:Bool { ws.busy && (!ws.browsingWhileBusy || ws.displayed.isEmpty) }

    var body:some View {
        GeometryReader { geo in
            let width=geo.size.width
            let panelWidth=min(432,max(294,width*0.277))
            let reading=ws.previewing && !waiting ? ws.job?.report : nil
            VStack(spacing:0) {
                if ws.isFirstUse {
                    start
                } else {
                    header(width)
                    failure
                    if hasPanel,ws.placement == .top,let info=ws.insight {
                        HorizontalInsight(info:info).ground(.top).padding(.bottom,18)
                    }
                    if ws.placement == .top,let reading {
                        EarlyReading(part:reading,compact:true).ground(.top).padding(.bottom,18)
                    }
                    HStack(alignment:.top,spacing:0) {
                        if ws.placement == .left,let reading {
                            EarlyReading(part:reading).frame(width:min(292,max(220,width*0.185)))
                                .ground(.left).padding(.trailing,32)
                        }
                        if hasPanel,ws.placement == .left,let info=ws.insight {
                            LeftInsight(info:info).frame(width:min(292,max(220,width*0.185)))
                                .ground(.left).padding(.trailing,32).padding(.bottom,18)
                        }
                        VStack(alignment:.leading,spacing:0) {
                            if ws.placement == .right {
                                heading(wide:width>1220).frame(minHeight:35).padding(.bottom,13)
                            }
                            results
                        }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading).ground(.notes)
                        if ws.placement == .right,let reading {
                            EarlyReading(part:reading).frame(width:panelWidth)
                                .ground(.right).padding(.leading,width>1180 ? 42 : 32)
                        }
                        if hasPanel,ws.placement == .right,let info=ws.insight {
                            RightInsight(info:info).frame(width:panelWidth)
                                .ground(.right).padding(.leading,width>1180 ? 42 : 32)
                                .transition(.opacity)
                        }
                    }.frame(maxHeight:.infinity,alignment:.top)
                }
            }
            .frame(width:width,height:geo.size.height,alignment:.top)
            .animation(WorkspaceMotion.navigation(reduced),value:ws.collapsed)
        }
        .workspaceBackground()
    }

    @ViewBuilder private func header(_ width:CGFloat) -> some View {
        if ws.placement == .right {
            SearchField()
                .frame(maxWidth:max(635,min(858,width*0.625)))
                .padding(.top,4).padding(.bottom,18)
        } else {
            HStack(spacing:14) {
                heading(wide:width>1380)
                Spacer(minLength:0)
                SearchField(compact:true).frame(width:width*(ws.placement == .left ? 0.51 : 0.615))
            }.padding(.bottom,17)
        }
    }
    private var start:some View {
        VStack(spacing:0) {
            Spacer().frame(maxHeight:138)
            Text("搜索小红书").font(.system(size:27,weight:.medium))
            SearchField().padding(.vertical,24)
            failure
            VStack(spacing:0) {
                if ws.busy {
                    BotProgress().frame(height:185)
                } else {
                    if ws.account?.logged != true || ws.codex?.logged == false {
                        Button { ws.panel = .account } label: {
                            Label("账号管理",systemImage:"person.crop.circle").frame(width:108)
                        }.buttonStyle(CapsuleAction()).padding(.bottom,10)
                    }
                    ForEach(ws.settings.direct ? ["上海散步街区","眼镜 耳机 久戴","小户型书桌"] :
                                ["找一周内上海适合独自散步的街区","戴眼镜每天听两小时，哪种耳机更舒服？看看长期体验和反例","比较几种小户型书桌布置方式"],id:\.self) { sample in
                        Button { ws.focusSearch(sample) } label: {
                            HStack { Text(sample);Spacer();Image(systemName:"arrow.up.right") }.frame(maxWidth:.infinity)
                        }.buttonStyle(CapsuleAction(subtle:true,height:47)).padding(.horizontal,24)
                    }
                }
            }.padding(.top,15).frame(maxWidth:760)
            Spacer()
        }.frame(maxWidth:760).background {
            GeometryReader { geo in
                Color.clear.frame(width:geo.size.width,height:1).offset(y:min(238,geo.size.height*0.45)).ground(.notes)
            }
        }
    }

    @ViewBuilder private var failure:some View {
        if let failure=ws.failure {
            HStack {
                Image(systemName:"exclamationmark.circle")
                Text(failure).lineLimit(2)
                if !ws.busy {
                    Button("重试") { ws.retry() }.buttonStyle(CapsuleAction(subtle:true))
                    IconButton("关闭","xmark",dimension:26,size:12) { ws.failure=nil }
                }
            }.foregroundStyle(.orange).padding(.bottom,12)
        }
    }

    private func heading(wide:Bool) -> some View {
        HStack(spacing:9) {
            Text(ws.previewing ? ws.job?.title ?? "候选笔记" :
                 hasPanel && ws.placement == .right ? "入选笔记" : ws.result?.title ?? "搜索结果")
                .font(.system(size:wide ? 24 : 21,weight:.medium))
                .lineLimit(1).truncationMode(.tail)
            if hasPanel,ws.placement == .right,!ws.previewing {
                Text("\(ws.displayed.count) 篇").font(.system(size:13)).foregroundStyle(Color.quiet)
            }
            if ws.historical,!ws.busy,let prior=ws.result {
                Button {
                    ws.focusSearch(prior.request.query)
                    ws.start()
                } label: {
                    HStack(spacing:6) {
                        Image(systemName:"arrow.clockwise").font(.system(size:12,weight:.medium))
                        if ws.placement == .right || wide {
                            Text("历史  " + dateText(prior.stamp)).font(.system(size:12.5)).monospacedDigit()
                        }
                    }.foregroundStyle(Color.quiet).padding(.horizontal,7)
                        .frame(height:30).contentShape(Capsule())
                }.buttonStyle(.plain).fixedSize()
                    .help("上次搜索于 \(dateText(prior.stamp))。按当前设置重新搜索")
                    .accessibilityLabel("重新搜索，上次结果来自 \(dateText(prior.stamp))")
            }
        }
    }

    private var results:some View {
        let notes=ws.displayed
        return ZStack {
            Group {
                if notes.isEmpty {
                    empty
                } else {
                    Gallery(notes:notes,images:images)
                }
            }
            .frame(maxWidth:.infinity,maxHeight:.infinity)
            .opacity(waiting ? 0 : 1)
            .allowsHitTesting(!waiting)
            .accessibilityHidden(waiting)
            if waiting {
                BotProgress(onBrowse:notes.isEmpty ? nil : { ws.browsingWhileBusy=true })
            }
        }
        .overlay(alignment:.bottom) {
            if ws.busy {
                if !waiting {
                    Button { ws.browsingWhileBusy=false } label: {
                        HStack(spacing:8) {
                            SwirlBot().frame(width:37,height:37)
                            Text(BotProgress.caption).font(.system(size:13.5))
                        }.padding(.leading,7).padding(.trailing,18).frame(height:47)
                            .background(Color.dockGround.opacity(0.78),in:Capsule()).contentShape(Capsule())
                    }.buttonStyle(.plain).modifier(FloatingSurface(overArtwork:true))
                        .help("查看进度").padding(.bottom,19)
                }
            } else if ws.result != nil {
                ResultDock(notes:notes).padding(.bottom,19)
            }
        }
        .animation(WorkspaceMotion.selection(reduced),value:waiting)
    }

    private var empty:some View {
        VStack {
            if ws.filter != NoteFilter() {
                Hint(title:"没有匹配的笔记",symbol:"line.3.horizontal.decrease")
                Button("清除筛选") { ws.filter=NoteFilter() }.buttonStyle(CapsuleAction())
            } else {
                Hint(title:"没有找到合适的笔记",detail:"换个说法，或放宽搜索条件。")
                Button("搜索设置") { ws.showTool(.settings) }.buttonStyle(CapsuleAction())
            }
        }.padding(.bottom,60)
    }
}

struct SearchField:View {
    var compact=false
    @EnvironmentObject private var ws:Workspace
    @FocusState private var focused:Bool
    @State private var hover=false
    @State private var fieldHeight:CGFloat=0
    private var submitDiameter:CGFloat { compact ? 30 : 34 }
    private var inset:CGFloat { compact ? 6 : 7 }
    private var endInset:CGFloat { max(inset,(fieldHeight-submitDiameter)/2) }
    private func submit(_ key:KeyPress) -> KeyPress.Result {
        let editor=NSApp.keyWindow?.firstResponder as? NSTextView
        if key.modifiers.contains(.shift) || editor?.hasMarkedText()==true { return .ignored }
        ws.start()
        return .handled
    }
    private var empty:Bool { ws.query.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty }
    var body:some View {
        HStack(spacing:11) {
            if ws.busy {
                modeMark.frame(width:26,height:28)
                Text(ws.job?.request.query ?? ws.query)
                    .font(.system(size:compact ? 15 : 16.5))
                    .lineLimit(3).foregroundStyle(.white.opacity(0.84))
                    .frame(maxWidth:.infinity,alignment:.leading)
            } else { editor }
            IconButton(ws.busy ? "停止搜索" : "搜索",ws.busy ? "stop.fill" : "arrow.up",
                       dimension:submitDiameter,size:ws.busy ? 13 : 18,filled:true) {
                if ws.busy { ws.stop() } else { ws.start() }
            }.disabled(ws.starting || (!ws.busy && empty))
        }
        // Keep both controls on the centres of the two semicircles, even at three lines.
        .padding(.leading,endInset+(submitDiameter-26)/2)
        .padding(.trailing,endInset).padding(.vertical,inset)
        .onGeometryChange(for:CGFloat.self,of:{ $0.size.height }) { fieldHeight=$0 }
        .background(.white.opacity(focused ? 0.095 : 0.068),in:fieldShape)
        .background { if ws.busy { SearchHalo() } }
        .overlay { fieldShape.strokeBorder(.white.opacity(ws.busy ? 0.135 : focused ? 0.55 : 0.16),lineWidth:0.85) }
        .onHover { hover=$0 }
        .onAppear { if ws.focusVersion>0 && ws.page == .search { focused=true } }
        .onChange(of:ws.focusVersion) { focused=true }
        .onChange(of:ws.page) { if ws.page != .search { focused=false } }
    }

    private let fieldShape=Capsule(style:.circular)
    private var modeMark:some View {
        Image(systemName:ws.settings.direct ? "magnifyingglass" : "text.magnifyingglass")
            .font(.system(size:compact ? 16 : 18))
        .frame(width:24,height:28)
        .overlay(alignment:.bottom) {
            if !ws.settings.labels.isEmpty { Circle().fill(.white).frame(width:4,height:4).offset(y:3) }
        }
    }

    @ViewBuilder private var editor:some View {
        Menu {
            Section("搜索方式") {
                Button { ws.changeMode("codex") } label: { Label("Codex",systemImage:ws.settings.direct ? "text.magnifyingglass" : "checkmark") }
                Button { ws.changeMode("keyword") } label: { Label("关键词",systemImage:ws.settings.direct ? "checkmark" : "magnifyingglass") }
            }
            Button("账号管理…") { ws.panel = .account }
            Button("搜索设置…") { ws.showTool(.settings) }
            if !ws.settings.labels.isEmpty { Text(ws.settings.labels.joined(separator:"，")) }
        } label: {
            modeMark
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden)
        .frame(width:26,height:28).clipped()
        .accessibilityLabel("搜索方式").accessibilityValue(ws.settings.direct ? "关键词" : "Codex").help(ws.settings.direct ? "关键词搜索，点击切换" : "Codex 搜索，点击切换")
        TextField(ws.settings.direct ? "输入关键词或粘贴笔记链接" : "想在小红书找什么？",text:$ws.query,axis:.vertical)
            .textFieldStyle(.plain).lineLimit(1...3).font(.system(size:compact ? 15 : 16.5))
            .focused($focused).accessibilityLabel("搜索小红书")
            .accessibilityIdentifier("search.query")
            .onKeyPress(.return,phases:.down,action:submit)
            .onSubmit { ws.start() }
        if !empty {
            IconButton("清空","xmark.circle.fill",dimension:24,size:16) { ws.query=""; focused=true }
                .opacity(hover || focused ? 0.8 : 0)
        }
    }
}

/// Already accepted, source-bound findings can be read while the map and other
/// sections finish. No map, saved-plan action or checklist mutates provisional data.
private struct EarlyReading:View {
    let part:Insight
    var compact=false
    var body:some View {
        VStack(alignment:.leading,spacing:13) {
            Text(part.title).font(.system(size:19,weight:.medium)).foregroundStyle(.white)
                .lineLimit(compact ? 1 : 3).accessibilityAddTraits(.isHeader)
            if !part.summary.isEmpty {
                Text(part.summary).font(.system(size:15)).foregroundStyle(Color.readingInk)
                    .lineSpacing(5).lineLimit(compact ? 2 : nil).textSelection(.enabled)
            }
            if !compact {
                ScrollView {
                    VStack(alignment:.leading,spacing:20) {
                        ForEach(part.rows.indices,id:\.self) { index in
                            let row=part.rows[index]
                            VStack(alignment:.leading,spacing:5) {
                                HStack(alignment:.top,spacing:4) {
                                    Text(row.label).font(.system(size:16,weight:.medium)).foregroundStyle(Color.focusInk)
                                    SourceLinks(ids:row.sources)
                                }
                                if let copy=row.text, !copy.isEmpty { Text(copy) }
                                if let cells=row.cells {
                                    ForEach(cells.indices,id:\.self) { i in
                                        HStack(alignment:.top,spacing:10) {
                                            if let names=part.columns,names.indices.contains(i) {
                                                Text(names[i]).foregroundStyle(Color.quiet)
                                            }
                                            Text(cells[i])
                                        }
                                    }
                                }
                            }
                        }
                    }.frame(maxWidth:.infinity,alignment:.leading).padding(.vertical,8)
                }.scrollIndicators(.hidden)
            }
        }.font(.system(size:14)).foregroundStyle(Color.readingInk).lineSpacing(4)
            .frame(maxWidth:.infinity,alignment:.leading)
    }
}
