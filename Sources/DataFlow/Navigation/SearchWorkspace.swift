// SwiftUI port of the presentation in Paradev's WindowRail, LeftSidebar,
// SessionRow and TabBar. Adapted from Superset Inc. under the MIT license.
// See Resources/Paradev-LICENSE.txt. All search state belongs to DataFlow.
import SwiftUI

struct SearchTab:Identifiable,Equatable {
    let id,title:String
    static func neighbor(in tabs:[Self],closing index:Int)->Self? {
        guard tabs.indices.contains(index),tabs.count>1 else { return nil }
        return tabs[index+1 < tabs.count ? index+1 : index-1]
    }
}

enum WorkbenchMetrics {
    // Preserve a full-width DataFlow content pane at every sidebar position.
    static let rail:CGFloat=48
    static let edge:CGFloat=5
    // The footer centre is as far from the bottom as from the left window edge.
    static func footerInset(height:CGFloat)->CGFloat { (rail-height)/2-edge }
    static let defaultWidth:CGFloat=220
    static let threshold:CGFloat=1124
    static func sidebar(_ requested:CGFloat,in window:CGFloat)->CGFloat {
        max(190,min(312,window-855-rail-edge,requested))
    }
    // Paradev packages/panes TabBar/utils. Keep the add button outside the scroll track.
    static let minTab:CGFloat=72, maxTab:CGFloat=160, addSlot:CGFloat=40
    static func tabWidth(count:Int,track:CGFloat)->CGFloat {
        let available=track-addSlot
        return max(minTab,min(maxTab,available / CGFloat(max(count,1))))
    }
}

extension Page {
    var railIcon:String {
        switch self {
        case .search:"square.3.layers.3d"
        case .drafts:"doc.text"
        case .planning:"map"
        case .history:"paperplane"
        }
    }
}

// Session grouping uses the search timestamp, never the publication date.
enum RecordPeriod:Int,CaseIterable,Identifiable {
    case today,yesterday,week,earlier
    var id:Self { self }
    var title:String {
        switch self {
        case .today:"今天"
        case .yesterday:"昨天"
        case .week:"过去七天"
        case .earlier:"更早"
        }
    }
    static func section(_ stamp:Double,now:Date,calendar:Calendar = .current)->Self {
        let day=Date(timeIntervalSince1970:stamp>1e11 ? stamp/1000 : stamp)
        let difference=calendar.dateComponents([.day],from:calendar.startOfDay(for:day),
                                               to:calendar.startOfDay(for:now)).day ?? 8
        switch difference {
        case 0:return .today
        case 1:return .yesterday
        case 2...6:return .week
        default:return .earlier
        }
    }
}

struct WindowRail:View {
    @EnvironmentObject private var ws:Workspace
    @FocusState private var focus:Page?
    private let pages=Page.navigationPages
    var body:some View {
        VStack(spacing:5) {
            ForEach(Array(pages.enumerated()),id:\.element) { index,page in
                let active=ws.page.primary==page
                Button { ws.setPage(page) } label: {
                    Image(systemName:page.railIcon).font(.system(size:16,weight:.medium))
                }.buttonStyle(RailControl(active:active))
                    .accessibilityLabel(page.navigationTitle)
                    .accessibilityIdentifier("workspace.navigation.\(page.rawValue)")
                    .accessibilityAddTraits(active ? .isSelected : [])
                    .help("\(page.navigationTitle)  ⌘\(index+1)")
                    .keyboardShortcut(KeyEquivalent(Character(String(index+1))),modifiers:.command)
                    .focused($focus,equals:page)
            }
            Spacer(minLength:12)
            Button { ws.showTool(.settings) } label: { Image(systemName:"gearshape") }
                .buttonStyle(RailControl()).help("搜索设置  ⌘,").accessibilityLabel("搜索设置")
            Button { ws.panel = .account } label: {
                Image(systemName:ws.account?.logged==true ? "person.crop.circle.fill" : "person.crop.circle")
                    .font(.system(size:21,weight:.regular))
                    .frame(width:24,height:24)
            }.buttonStyle(RailControl(profile:true))
                .help("账号管理").accessibilityLabel("账号管理")
                .accessibilityIdentifier("workspace.accounts")
        }
        .font(.system(size:16)).padding(.top,6)
        .padding(.bottom,WorkbenchMetrics.footerInset(height:36)).frame(width:WorkbenchMetrics.rail)
        .accessibilityElement(children:.contain).accessibilityLabel("工作区")
        .onMoveCommand { direction in
            guard let focus,let i=pages.firstIndex(of:focus),
                  direction == .up || direction == .down else { return }
            let next=pages[(i+(direction == .up ? -1 : 1)+pages.count)%pages.count]
            self.focus=next
            ws.setPage(next)
        }
    }
}

private struct RailControl:ButtonStyle {
    var active=false
    var profile=false
    func makeBody(configuration:Configuration)->some View {
        Face(label:configuration.label,active:active,profile:profile,pressed:configuration.isPressed)
    }
    private struct Face:View {
        let label:Configuration.Label
        let active,profile,pressed:Bool
        @State private var hover=false
        var body:some View {
            label.frame(width:36,height:36)
                .foregroundStyle(.white.opacity(active || hover ? 1 : 0.65))
                .background {
                    let fill=Color.white.opacity(pressed ? 0.18 : active ? 0.13 : hover ? 0.075 : 0)
                    if profile { Circle().fill(fill).padding(2) }
                    else { ConcentricRectangle(corners:.concentric(minimum:.fixed(8))).fill(fill) }
                }
                .contentShape(Rectangle()).onHover { hover=$0 }
        }
    }
}

struct SearchSidebar:View {
    @EnvironmentObject private var ws:Workspace
    @State private var term=""
    let records:[Recent]?
    @State private var hovered:String?
    let error:String
    @State private var collapsed=Set<RecordPeriod>()
    @FocusState private var filtering:Bool
    private var groups:[RecordPeriod:[Recent]] {
        let text=term.trimmingCharacters(in:.whitespacesAndNewlines)
        let today=Date()
        return Dictionary(grouping:(records ?? []).filter {
            text.isEmpty || $0.title.localizedStandardContains(text) || $0.query.localizedStandardContains(text)
        }) { RecordPeriod.section($0.stamp,now:today) }
    }
    var body:some View {
        let sections=groups
        VStack(alignment:.leading,spacing:12) {
            HStack(spacing:4) {
                HStack(spacing:7) {
                    Image(systemName:"magnifyingglass").foregroundStyle(Color.quiet)
                    TextField("查找搜索记录",text:$term)
                        .textFieldStyle(.plain).focused($filtering)
                        .accessibilityLabel("查找搜索记录")
                        .onExitCommand { term=""; filtering=false }
                    if !term.isEmpty {
                        IconButton("清空查找","xmark.circle.fill",dimension:22,size:12) { term="";filtering=true }
                    }
                }.padding(.leading,9).padding(.trailing,4).frame(height:31)
                    .background(.white.opacity(0.06),in:RoundedRectangle(cornerRadius:7))
                    .overlay { RoundedRectangle(cornerRadius:7).stroke(.white.opacity(filtering ? 0.45 : 0)) }
                IconButton("新搜索  ⌘N","square.and.pencil",dimension:32,size:15) { ws.newSearch() }
                    .disabled(ws.busy || ws.switchingRecord)
            }
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:12) {
                        if ws.busy {
                            HStack(spacing:8) {
                                ProgressView().controlSize(.mini)
                                Text(ws.job?.request.query ?? ws.query).lineLimit(1)
                            }.padding(.horizontal,8).frame(height:30)
                                .accessibilityLabel("正在搜索")
                        }
                        if !error.isEmpty {
                            Text(error).foregroundStyle(.orange).padding(8)
                        } else if sections.isEmpty && records != nil {
                            Text(term.isEmpty ? "搜索记录会保存在这台 Mac 上" : "没有匹配的记录")
                                .foregroundStyle(Color.quiet).padding(8).lineSpacing(4)
                        }
                        ForEach(RecordPeriod.allCases) { key in
                            if let rows=sections[key] {
                                let closed=term.isEmpty && collapsed.contains(key)
                                VStack(spacing:2) {
                                    Button {
                                        if !collapsed.insert(key).inserted { collapsed.remove(key) }
                                    } label: {
                                        HStack(spacing:6) {
                                            Image(systemName:closed ? "chevron.right" : "chevron.down")
                                                .font(.system(size:9,weight:.medium)).frame(width:10)
                                            Text(key.title).font(.system(size:12,weight:.medium))
                                            Spacer()
                                        }.padding(.horizontal,8).frame(height:26).contentShape(Rectangle())
                                    }.buttonStyle(.plain).foregroundStyle(.white.opacity(0.58))
                                        .disabled(!term.isEmpty)
                                    if !closed { ForEach(rows) { row in record(row).id(row.id) } }
                                }
                            }
                        }
                    }.frame(maxWidth:.infinity,alignment:.leading).padding(.bottom,14)
                }.scrollIndicators(.hidden)
                .onChange(of:ws.result?.id) { _,id in
                    if let id,term.isEmpty { reader.scrollTo(id) }
                }
            }
            Button { ws.showTool(.recent) } label: {
                HStack(spacing:8) {
                    Image(systemName:"clock.arrow.circlepath")
                    Text("管理搜索记录")
                    Spacer()
                    Text("⌘Y").font(.system(size:12))
                }.frame(height:32).padding(.horizontal,8).contentShape(Rectangle())
            }.buttonStyle(.plain).foregroundStyle(Color.quiet)
        }
        .font(.system(size:13)).padding(.horizontal,8).padding(.top,8)
        .padding(.bottom,WorkbenchMetrics.footerInset(height:32))
        .background(Color.sessionGround,in:ConcentricRectangle(
            uniformLeadingCorners:.concentric(minimum:.fixed(10)),uniformTrailingCorners:.fixed(0)))
    }

    private func record(_ row:Recent)->some View {
        let active=ws.page == .search && row.id==ws.result?.id && !ws.previewing
        let title=row.title.isEmpty ? row.query : row.title
        return Button {
            if row.id==ws.result?.id { ws.setPage(.search) }
            else { Task { do { try await ws.recall(row.id) } catch { ws.notify(message(error)) } } }
        } label: {
            HStack(spacing:8) {
                Text(title).lineLimit(1).frame(maxWidth:.infinity,alignment:.leading)
                Text("\(row.count)").font(.system(size:11.5)).monospacedDigit().fixedSize().foregroundStyle(Color.quiet)
            }.frame(height:32).padding(.horizontal,8)
                .foregroundStyle(.white.opacity(active || hovered==row.id ? 0.97 : 0.78))
                .background(.white.opacity(active ? 0.10 : hovered==row.id ? 0.06 : 0),
                            in:RoundedRectangle(cornerRadius:6))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(ws.busy || ws.switchingRecord)
            .onHover { hovered=$0 ? row.id : nil }
            .accessibilityLabel("\(title)，\(row.count) 篇")
            .accessibilityAddTraits(active ? .isSelected : [])
            .help("\(row.query)\n\(dateText(row.stamp))，\(row.count) 篇，打开历史结果")
    }
}

struct SearchTabs:View {
    @EnvironmentObject private var ws:Workspace
    @Environment(\.accessibilityReduceMotion) private var reduced
    let track:CGFloat
    private var active:String { ws.result?.id ?? "" }
    private var tabs:[SearchTab] {
        ws.openSearches + (ws.result==nil ? [SearchTab(id:"",title:"新搜索")] : [])
    }
    var body:some View {
        let width=WorkbenchMetrics.tabWidth(count:tabs.count,track:track)
        HStack(spacing:0) {
            ScrollViewReader { reader in
                ScrollView(.horizontal) {
                    HStack(spacing:0) {
                        ForEach(tabs) { item in
                            tab(item).padding(.horizontal,2).frame(width:width).id(item.id)
                        }
                    }
                }.scrollIndicators(.hidden)
                    .frame(width:min(track-WorkbenchMetrics.addSlot,width*CGFloat(tabs.count)),height:36)
                    .onChange(of:active,initial:true) { _,id in
                        withAnimation(reduced ? nil : .easeOut(duration:0.16)) { reader.scrollTo(id) }
                    }
            }
            IconButton("新搜索  ⌘N","plus",dimension:32,size:14) { ws.newSearch() }
                .frame(width:WorkbenchMetrics.addSlot).disabled(ws.busy || ws.switchingRecord)
        }.font(.system(size:13)).frame(width:track,height:40)
            .accessibilityElement(children:.contain).accessibilityLabel("已打开的搜索")
    }
    private func tab(_ item:SearchTab)->some View {
        let current=item.id==active
        return HStack(spacing:3) {
            Button {
                if current { ws.focusSearch() }
                else { Task { do { try await ws.recall(item.id) } catch { ws.notify(message(error)) } } }
            } label: {
                HStack(spacing:6) {
                    Image(systemName:item.id.isEmpty ? "square.and.pencil" : "text.magnifyingglass")
                        .foregroundStyle(current ? Color.focusInk : Color.quiet)
                    Text(item.title).lineLimit(1).frame(maxWidth:.infinity,alignment:.leading)
                }.padding(.leading,8).frame(height:30).contentShape(Rectangle())
            }.buttonStyle(.plain).help(item.title).accessibilityAddTraits(current ? .isSelected : [])
            if current && !item.id.isEmpty {
                IconButton("关闭标签，保留搜索记录","xmark",dimension:24,size:10) {
                    Task { do { try await ws.closeSearch(item.id) } catch { ws.notify(message(error)) } }
                }
            }
        }.padding(.trailing,4).foregroundStyle(.white.opacity(current ? 0.95 : 0.72))
            .background(.white.opacity(current ? 0.12 : 0),in:RoundedRectangle(cornerRadius:6))
            .disabled(ws.busy || ws.switchingRecord)
    }
}

struct SidebarHandle:View {
    @Binding var preferred:Double
    let width:CGFloat
    let window:CGFloat
    @State private var origin:CGFloat?
    @State private var hover=false
    var body:some View {
        Color.clear.frame(width:6)
            .overlay { Rectangle().fill(.white.opacity(hover || origin != nil ? 0.28 : 0)).frame(width:1) }
            .contentShape(Rectangle())
            .onHover { hover=$0 }
            .gesture(DragGesture(minimumDistance:2).onChanged { drag in
                if origin==nil { origin=width }
                preferred=WorkbenchMetrics.sidebar((origin ?? width)+drag.translation.width,in:window)
            }.onEnded { _ in origin=nil })
            .onTapGesture(count:2) { preferred=WorkbenchMetrics.defaultWidth }
            .accessibilityLabel("记录栏宽度")
            .accessibilityAdjustableAction {
                preferred=WorkbenchMetrics.sidebar(width+($0 == .increment ? 12 : -12),in:window)
            }
    }
}
