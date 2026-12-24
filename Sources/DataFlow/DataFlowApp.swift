import AppKit
import SwiftUI

@main
@MainActor
struct DataFlowApp: App {
    @StateObject private var workspace = Workspace(api:Service())
    init() {
        // MapKit localizes POIs to the process language. Match the app's Chinese
        // place names even on an English Mac, without changing any saved preferences.
        var arguments=UserDefaults.standard.volatileDomain(forName:UserDefaults.argumentDomain)
        if arguments["AppleLanguages"]==nil {
            arguments["AppleLanguages"]=["zh-Hans"]
            if arguments["AppleLocale"]==nil { arguments["AppleLocale"]="zh_CN" }
            UserDefaults.standard.setVolatileDomain(arguments,forName:UserDefaults.argumentDomain)
        }
    }
    var body:some Scene {
        Window("DataFlow",id:"main") {
            MainWindow()
                .environmentObject(workspace)
                .preferredColorScheme(.dark)
                .onOpenURL { url in
                    guard url.scheme=="dataflow",workspace.panel==nil else { return }
                    switch url.host {
                    case "settings": workspace.showTool(.settings)
                    case "search": workspace.focusSearch()
                    case "planning": workspace.setPage(.planning)
                    default: break
                    }
                }
        }
        .defaultSize(width:1350,height:865)
        .windowStyle(.titleBar)
        .windowToolbarStyle(.unified(showsTitle:false))
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing:.appSettings) {
                Button("搜索设置…") { workspace.showTool(.settings) }
                    .keyboardShortcut(",",modifiers:.command)
                    .disabled(!workspace.ready || workspace.panel != nil)
            }
            CommandGroup(replacing:.newItem) {
                Button("新搜索") { workspace.newSearch() }
                    .keyboardShortcut("n",modifiers:.command)
                    .disabled(!workspace.ready || workspace.busy || workspace.switchingRecord ||
                              workspace.panel != nil || workspace.combining != nil)
            }
            CommandMenu("浏览") {
                Button("返回") { workspace.back() }.keyboardShortcut("[",modifiers:.command)
                    .disabled(!workspace.canGoBack || workspace.panel != nil)
                Button("聚焦搜索") { workspace.focusSearch() }.keyboardShortcut("k",modifiers:.command)
                Button("在结果中查找") { workspace.findInResults() }.keyboardShortcut("f",modifiers:.command)
                    .disabled(!workspace.canFind)
                Button("搜索记录") { workspace.showTool(.recent) }
                    .keyboardShortcut("y",modifiers:.command).disabled(workspace.panel != nil)
                Divider()
                ForEach(Placement.allCases) { place in
                    Button(place.label) { workspace.placement=place;workspace.setPage(.search) }
                }
            }
        }
    }
}

struct MainWindow:View {
    @EnvironmentObject private var ws:Workspace
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.displayScale) private var displayScale
    @State private var records:[Recent]?
    @State private var recordError=""
    @State private var width:CGFloat=1350
    @State private var height:CGFloat=810
    @Namespace private var images
    private var chrome:WindowChromeMetrics { WindowChromeMetrics(width:width,displayScale:displayScale) }
    @AppStorage("workspace.sidebar") private var showRecords=true
    @AppStorage("workspace.record.width") private var preferredWidth=220.0
    private var wide:Bool { width >= WorkbenchMetrics.threshold }
    private var recordWidth:CGFloat { WorkbenchMetrics.sidebar(preferredWidth,in:width) }
    private var gutter:CGFloat { wide ? 19 : 17 }

    var body:some View {
        ZStack {
            Color.navigationGround.ignoresSafeArea()
            if ws.ready {
                HStack(spacing:0) {
                    if wide {
                        WindowRail()
                        if showRecords {
                            SearchSidebar(records:records,error:recordError)
                                .frame(width:recordWidth)
                                .overlay(alignment:.trailing) {
                                    SidebarHandle(preferred:$preferredWidth,width:recordWidth,window:width)
                                }
                                .transition(.opacity)
                        }
                    }
                    ZStack {
                        content
                        if ws.page == .planning && ws.detail==nil {
                            PlanReviewLayer(store:ws.plans).zIndex(1)
                        }
                    }
                    .frame(maxWidth:.infinity,maxHeight:.infinity)
                    .background(Color.graphite)
                    .clipShape(ConcentricRectangle(corners:.concentric(minimum:.fixed(10))))
                    .background(alignment:.leading) {
                        if wide && showRecords {
                            Color.sessionGround.frame(width:12).allowsHitTesting(false)
                        }
                    }
                    .padding(.trailing,wide ? WorkbenchMetrics.edge : 0)
                }
                .padding(.bottom,wide ? WorkbenchMetrics.edge : 0)
                .task(id:ws.recordRevision) {
                    do {
                        records=try await ws.loadRecords()
                        recordError=""
                    } catch {
                        if !Task.isCancelled { recordError=message(error) }
                    }
                }
                .allowsHitTesting(ws.detail==nil).accessibilityHidden(ws.detail != nil)
                .opacity(ws.detail==nil ? 1 : 0.12)
                .animation(reduced ? nil : .smooth(duration:0.2),value:showRecords)
                if let current=ws.detail {
                    NoteReader(target:current,images:images)
                        .id(current.id)
                        .transition(.opacity)
                        .zIndex(2)
                }
            } else if let reason=ws.startupFailure {
                VStack {
                    Hint(title:"无法打开 DataFlow",detail:reason,symbol:"exclamationmark.circle")
                    Button("重试") { Task { await ws.boot() } }.buttonStyle(CapsuleAction())
                }
            } else { ProgressView().controlSize(.small) }
        }
        .overlay(alignment:.bottom) {
            if let toast=ws.toast {
                Text(toast).font(.system(size:14,weight:.medium)).padding(.horizontal,19).padding(.vertical,11)
                    .background(.thickMaterial,in:Capsule())
                    .padding(.bottom,ws.page == .search && !ws.expanded && ws.detail==nil && !ws.isFirstUse ? 88 : 24)
                    .transition(.opacity).allowsHitTesting(false)
            }
        }
        .animation(WorkspaceMotion.selection(reduced),value:ws.toast)
        .animation(ws.detail==nil ? WorkspaceMotion.close(reduced) : WorkspaceMotion.expand(reduced),value:ws.detail?.id)
        .onGeometryChange(for:CGSize.self,of:{ $0.size }) { size in width=size.width; height=size.height }
        .frame(minWidth:855,minHeight:575)
        .toolbar(removing:.title)
        .toolbarBackground(.hidden,for:.windowToolbar)
        .toolbar {
            ToolbarItem(placement:.navigation) { leading }
                .sharedBackgroundVisibility(.hidden)
            ToolbarItem(id:"navigation",placement:.principal) {
                if wide {
                    Group {
                        if ws.page == .search {
                            SearchTabs(track:500)
                        } else {
                            Text(ws.page.navigationTitle)
                                .font(.system(size:14,weight:.medium))
                        }
                    }.opacity(ws.detail==nil ? 1 : 0)
                        .allowsHitTesting(ws.detail==nil).accessibilityHidden(ws.detail != nil)
                } else {
                    WorkspaceNavigation(scale:chrome.scale,showsControls:ws.detail==nil)
                }
            }.sharedBackgroundVisibility(.hidden)
            ToolbarSpacer(.flexible,placement:.primaryAction)
            ToolbarItem(id:"actions",placement:.primaryAction) { actions }
                .sharedBackgroundVisibility(.hidden)
        }
        .sheet(item:$ws.panel) { item in SheetContents(item:item).environmentObject(ws) }
        .sheet(item:$ws.combining) { item in
            TripPicker(store:ws.plans,choice:item) {
                ws.combining=nil
                ws.setPage(.planning,openPlan:true)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)) { _ in
            if ws.ready,ws.panel==nil { Task { await ws.refreshAccounts() } }
        }
        .onExitCommand { if ws.panel==nil && ws.combining==nil { ws.back() } }
        .task {
            await ws.boot()
            if ws.ready { await ws.refreshAccounts() }
            #if DEBUG
            await VisualReview.run(ws)
            #endif
        }
    }

    private var content:some View {
        ZStack {
            // Preserve the grid, scroll view and selections when returning to search.
            SearchView(images:images)
                .opacity(ws.page == .search && !ws.expanded ? 1 : 0)
                .allowsHitTesting(ws.page == .search && ws.detail==nil && !ws.expanded)
                .accessibilityHidden(ws.page != .search || ws.expanded)
                .disabled(ws.page != .search || ws.detail != nil || ws.expanded)
            if ws.page == .search,ws.expanded,let info=ws.insight {
                ExpandedInsight(info:info)
                    .id(ws.result?.id)
                    .transition(.opacity)
            }
            if ws.page != .search {
                Group {
                    switch ws.page {
                    case .drafts: DraftsView()
                    case .planning: PlanningPage(store:ws.plans)
                    case .history: HistoryView()
                    case .search: EmptyView()
                    }
                }
                .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.top)
                .workspaceBackground()
                .id(ws.page)
                .transition(reduced ? .opacity : .opacity.combined(with:.offset(y:9)))
            }
        }
        .padding(.horizontal,gutter)
        .padding(.top,12)
        .animation(WorkspaceMotion.navigation(reduced),value:ws.page)
        .animation(WorkspaceMotion.selection(reduced),value:ws.expanded)
    }

    private var leading:some View {
        HStack(spacing:7) {
            if wide && ws.detail==nil {
                IconButton(showRecords ? "收起记录栏" : "展开记录栏","sidebar.left",dimension:36,size:16) {
                    showRecords.toggle()
                }.keyboardShortcut("s",modifiers:[.command,.control])
            }
            if ws.canGoBack {
                IconButton("返回","chevron.left",dimension:chrome.controlHeight,size:16) { ws.back() }
                    .modifier(ProximityGlass())
            }
        }
        .padding(.leading,6)
        .frame(width:WindowChromeMetrics.leadingItemWidth,height:WindowChromeMetrics.itemHeight,alignment:.leading)
    }

    private var actions:some View {
        ToolAnchor(ws:ws,metrics:ToolMetrics(chrome:chrome,available:height),reduced:reduced,
                   visible:ws.detail==nil || ws.tool != nil)
            .frame(width:chrome.toolsWidth,height:chrome.controlHeight)
            .padding(.trailing,gutter-4)
            .frame(width:WindowChromeMetrics.trailingItemWidth,height:WindowChromeMetrics.itemHeight,alignment:.trailing)
            .fixedSize()
    }
}
