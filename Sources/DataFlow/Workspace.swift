import SwiftUI

struct ReadingTarget: Identifiable {
    let id: String
    var preview: Note?
}

enum Panel: Identifiable {
    case range, account, help, incoming
    case composer(Recipient), author(Person,String), photo(Note,Int)
    var id: String {
        switch self {
        case .range: "range"
        case .account: "account"
        case .help: "help"
        case .incoming: "incoming"
        case .composer(let target): "compose"+target.ref
        case .author(let user,_): "author"+user.id
        case .photo(let note,_): "image"+note.id
        }
    }
}

@MainActor
final class Workspace: ObservableObject {
    let api: Service
    lazy var plans=PlanLibrary(api:api,file:PlanLibrary.storage)
    @Published private(set) var page:Page = .search
    @Published var detail:ReadingTarget?
    @Published var panel:Panel?
    @Published var tool:WorkspaceTool?
    @Published var combining:TripSelection?
    @Published var toast:String?
    @Published var startupFailure:String?
    @Published var ready=false
    @Published var account:Account?
    @Published var codex:CodexStatus?
    @Published var codexSelection=0
    @Published var query=""
    @Published var settings=SearchSettings()
    @Published var result:SearchResult?
    @Published private(set) var openSearches=[SearchTab]()
    @Published private(set) var recordRevision=0
    @Published private(set) var switchingRecord=false
    @Published private(set) var historical=false
    @Published var job:SearchJob? {
        didSet { if oldValue?.id != job?.id { browsingWhileBusy=false } }
    }
    @Published var browsingWhileBusy=false
    @Published var preview:[Note]=[]
    @Published var starting=false
    private(set) var beganProcessing=Date()
    #if DEBUG
    @Published var motionSample:TimeInterval?
    #endif
    @Published var failure:String?
    @Published var collapsed=false
    @Published var expanded=false
    @Published var focusSection:Int?
    @Published var selectedMap:Int?
    @Published var checked=Set<String>()
    private(set) var maps:[Int:MapScene]=[:]
    @Published var filter=NoteFilter() {
        didSet {
            if oldValue != filter, resultMode.selection != nil { resultMode = .browse }
        }
    }
    @Published var resultMode:ResultMode = .browse
    @Published var findVersion=0
    @Published var focusVersion=0
    @Published var revision=0
    @Published var draftScope="全部"
    @Published var placement:Placement {
        didSet { UserDefaults.standard.set(placement.rawValue,forKey:"search.layout") }
    }

    private var trail:[Page]=[]
    private var poll:Task<Void,Never>?
    private var toastTask:Task<Void,Never>?
    private var booting=false
    private var attemptedExtension=false
    private var attemptedAnalysis=false

    init(api:Service) {
        self.api=api
        placement=Placement(rawValue:UserDefaults.standard.string(forKey:"search.layout") ?? "") ?? .right
    }
    var busy:Bool { starting || job != nil }
    var insight:Insight? {
        sections.first
    }
    var sections:[Insight] { previewing ? [] : result?.windows ?? [] }
    var currentMap:MapScene? {
        guard !previewing,let index=selectedMap else { return nil }
        return maps[index]
    }
    var previewing: Bool { !preview.isEmpty && job?.extending==false }
    var notes:[Note] { previewing ? preview : result?.items ?? [] }
    var displayed:[Note] { previewing ? preview : filter.filtered(notes) }
    var isFirstUse:Bool { result==nil && !previewing }
    var canGoBack:Bool { detail != nil || page != .search || expanded }
    var canFind:Bool {
        page == .search && panel==nil && tool==nil && !busy && !expanded && detail==nil && !notes.isEmpty
    }
    func showTool(_ value:WorkspaceTool) {
        guard panel==nil,combining==nil else { return }
        tool=value
    }
    func setPage(_ next:Page,openPlan:Bool=false) {
        if panel != nil { return }
        tool=nil
        detail=nil
        expanded=false
        if next == .planning && !plans.showing {
            if openPlan,let id=plans.current?.id { plans.select(id) }
            else {
                if page != .planning { plans.query="" }
                plans.showList()
            }
        }
        if page == next { return }
        resultMode = .browse
        if next == .search { trail.removeAll() }
        else { trail.append(page) }
        page=next
    }
    func back() {
        if panel != nil { return }
        if tool != nil { tool=nil;return }
        if detail != nil { detail=nil; return }
        if page == .planning && plans.layout.showingCalendar { plans.layout.showingCalendar=false;return }
        if page == .planning && plans.expanded { plans.togglePreview();return }
        if page == .planning && !plans.listing && !plans.showing { plans.showList();return }
        if expanded { expanded=false; return }
        if page == .search,resultMode != .browse {
            if resultMode == .find { filter.text="" }
            resultMode = .browse
            return
        }
        page=trail.popLast() ?? .search
    }
    func focusSearch(_ suggestion:String?=nil) {
        if panel != nil { return }
        setPage(.search)
        resultMode = .browse
        if let suggestion,!busy { query=suggestion }
        focusVersion+=1
    }
    // The empty editor is local. A new search does not delete the last result
    // or change what the service will restore on the next launch.
    func newSearch() {
        guard ready,!busy,!switchingRecord,panel==nil,combining==nil else { return }
        setPage(.search)
        clearSearchView()
        focusVersion+=1
    }
    private func clearSearchView() {
        maps.values.forEach { $0.cancel() }
        maps=[:]; selectedMap=nil; expanded=false; checked=[]
        resultMode = .browse
        filter=NoteFilter()
        result=nil; query=""; preview=[]
        historical=false; collapsed=false; failure=nil; focusSection=nil
        attemptedExtension=false; attemptedAnalysis=false
    }
    func loadRecords() async throws -> [Recent] {
        let revision=recordRevision
        let rows:[Recent]=try await api.list("recents")
        try Task.checkCancellation()
        guard revision==recordRevision else { throw CancellationError() }
        // The service retains the last 30 searches. An older tab can expire
        // even when the sidebar is hidden or the window is narrow.
        let retained=Set(rows.map(\.id))
        openSearches.removeAll { $0.id != result?.id && !retained.contains($0.id) }
        return rows
    }
    func closeSearch(_ id:String) async throws {
        guard !busy,!switchingRecord,panel==nil,combining==nil,
              let index=openSearches.firstIndex(where:{ $0.id==id }) else { return }
        if result?.id==id {
            if let adjacent=SearchTab.neighbor(in:openSearches,closing:index) { try await recall(adjacent.id) }
            else { newSearch() }
        }
        openSearches.removeAll { $0.id==id }
    }
    func show(_ n:Note) {
        panel=nil
        tool=nil
        detail=ReadingTarget(id:n.id,preview:n)
    }
    func open(id:String) {
        panel=nil
        tool=nil
        detail=ReadingTarget(id:id,preview:notes.first { $0.id==id })
    }
    func notify(_ text:String) {
        toastTask?.cancel()
        toast=text
        toastTask=Task { [weak self] in
            try? await Task.sleep(for:.seconds(3.8))
            if !Task.isCancelled { self?.toast=nil }
        }
    }
    func boot() async {
        guard !booting,!ready else { return }
        booting=true
        startupFailure=nil
        defer { booting=false }
        do {
            let response=try await api.resume()
            if let stored=response.settings { settings=stored }
            accept(response)
            historical=response.result != nil
            ready=true
        } catch { startupFailure=message(error) }
    }
    func save(_ preferences:SearchSettings) async throws {
        let reply:SearchState=try await api.call("searchSettings",preferences.fields)
        if let stored=reply.settings { settings=stored }
    }
    func refreshAccounts() async {
        guard panel==nil else { return }
        let local=await api.localAccounts()
        guard panel==nil,!Task.isCancelled else { return }
        account=local.0
        codex=local.1
    }
    func changeMode(_ mode:String) {
        if mode=="codex",codex?.logged == false { panel = .account; return }
        var next=settings
        next.mode=mode
        Task {
            do { try await save(next); focusSearch() }
            catch { notify(message(error)) }
        }
    }
    func start(more:Bool=false,analysis:Bool=false) {
        guard ready,!busy,!switchingRecord else { return }
        let input=query.trimmingCharacters(in:.whitespacesAndNewlines)
        if analysis && (result?.canExtend != true || notes.isEmpty) { return }
        guard more || analysis || !input.isEmpty else { focusSearch(); return }
        if (more || analysis || (!settings.direct && !input.hasPrefix("https://"))),codex?.logged==false {
            panel = .account
            return
        }
        attemptedExtension=more
        attemptedAnalysis=analysis
        resultMode = .browse
        expanded=false
        beganProcessing=Date()
        starting=true
        failure=nil
        preview=[]
        Task {
            defer { starting=false }
            do {
                if analysis,let result {
                    accept(try await api.call("analyze",["id":result.id]))
                } else if more,let result {
                    accept(try await api.call("extend",["id":result.id]))
                } else if input.hasPrefix("https://") {
                    let first:Note=try await api.call("resolve",["query":input])
                    query=result?.request.query ?? ""
                    show(first)
                } else {
                    var values=settings.fields
                    values["query"]=input
                    accept(try await api.call("discover",values))
                }
            } catch { failure=message(error) }
        }
    }
    func retry() {
        let same=query==result?.request.query
        start(more:attemptedExtension && same,analysis:attemptedAnalysis && same)
    }

    #if DEBUG
    func replaceReview(_ sample:SearchResult) {
        guard Bundle.main.bundleIdentifier=="studio.dataflow.review" else { return }
        accept(SearchState(error:nil,result:sample,running:nil,settings:nil))
    }
    #endif

    private func accept(_ response:SearchState) {
        if let r=response.result {
            let priorID=result?.id
            result=r
            if !openSearches.contains(where: { $0.id==r.id }) {
                openSearches.append(SearchTab(id:r.id,title:r.title.isEmpty ? r.request.query : r.title))
            }
            if priorID != r.id { recordRevision+=1 }
            historical=false
            query=r.request.query
            expanded=false
            focusSection=nil
            maps.values.forEach { $0.cancel() }
            maps=Dictionary(uniqueKeysWithValues:r.windows.enumerated().compactMap { i,part in
                guard part.kind=="map" else { return nil }
                let selector=r.request.mode=="codex" ? api.placeSelector(searchID:r.id) : nil
                return (i,MapScene(part,selector:selector,world:api.worldLookup(searchID:r.id)))
            })
            selectedMap=maps.keys.min()
            checked=Set(UserDefaults.standard.stringArray(forKey:"checks."+r.id) ?? [])
            if let added=r.added,added>=0,let priorID,job?.extending==true {
                checked=Set(UserDefaults.standard.stringArray(forKey:"checks."+priorID) ?? [])
                persistChecks()
            }
            collapsed=false
            resultMode = .browse
            filter=NoteFilter()
        }
        if let running=response.running {
            let canBrowse=running.selected==true && job?.selected != true
            job=running
            if canBrowse { browsingWhileBusy=true }
            attemptedAnalysis=running.analyzing==true
            attemptedExtension=running.extending
            query=running.request.query
            if let items=running.preview {
                preview=items
                // The previous guide can be opened again while the new search is starting.
                // Its content leaves the hierarchy when we switch to the first candidate batch.
                if previewing { expanded=false }
            }
            schedulePoll(running)
        } else {
            let previous=job
            job=nil
            preview=[]
            failure=response.error
            if previous != nil,let r=response.result {
                if r.analysisIssue==true { notify("分析未完成，笔记已保留。可点「深入分析」重试。") }
                else if previous?.analyzing==true { notify("已生成新分析，原记录保留在搜索记录中。") }
                else if r.partial==true { notify("部分检索未完成，已保留找到的笔记。") }
                else if let added=r.added { notify(added>0 ? "新增 \(added) 篇笔记" : "没有找到新的匹配笔记。") }
            }
        }
    }

    private func schedulePoll(_ run:SearchJob, reconnect:Bool=false) {
        poll=Task { [weak self] in
            do {
                try await Task.sleep(for:.milliseconds(reconnect ? 3500 : 1100))
                guard let self,job?.id==run.id else { return }
                let response:SearchState=try await api.call("progress",["id":run.id,"known":run.count,"selected":run.selected==true])
                guard !Task.isCancelled,job?.id==run.id else { return }
                failure=nil
                accept(response)
            } catch {
                guard let self,!Task.isCancelled,job?.id==run.id else { return }
                if error is URLError {
                    failure="连接中断，正在重新连接"
                    schedulePoll(run,reconnect:true)
                } else {
                    job=nil
                    preview=[]
                    failure=message(error)
                }
            }
        }
    }
    func stop() {
        guard let current=job else { return }
        Task {
            do {
                try await api.ok("cancel",["id":current.id])
                if job?.id==current.id {
                    poll?.cancel()
                    job=nil; preview=[]; failure=nil
                }
            } catch { notify(message(error)) }
        }
    }
    func recall(_ id:String) async throws {
        guard !busy else { throw FlowError("请先停止正在进行的搜索。") }
        guard !switchingRecord else { throw FlowError("正在切换搜索记录。") }
        switchingRecord=true
        defer { switchingRecord=false }
        let response:SearchState=try await api.call("recall",["id":id])
        guard response.result?.id==id else { throw FlowError("无法打开这条搜索记录。") }
        guard panel==nil,combining==nil else { throw FlowError("请先关闭当前窗口再打开搜索记录。") }
        setPage(.search)
        accept(response)
        historical=true
    }
    func forget(_ id:String) async throws {
        guard !busy else { throw FlowError("请先停止正在进行的搜索。") }
        guard !switchingRecord else { throw FlowError("正在切换搜索记录。") }
        switchingRecord=true
        defer { switchingRecord=false }
        let response:SearchState=try await api.call("forget",["id":id])
        UserDefaults.standard.removeObject(forKey:"checks."+id)
        openSearches.removeAll { $0.id==id }
        recordRevision+=1
        if id==result?.id {
            clearSearchView()
            accept(response)
            historical=response.result != nil
        }
    }
    func planKey(for scene:MapScene)->String? {
        guard let id=result?.id,let section=maps.first(where:{ $0.value===scene })?.key,
              let route=scene.activeRoute else { return nil }
        return "\(id)/\(section)/\(route)"
    }
    func saveItinerary(_ scene:MapScene) {
        guard let key=planKey(for:scene) else { return }
        if plans.pending && plans.current?.source != key {
            setPage(.planning)
            notify("请先处理当前的审查建议。")
            return
        }
        if plans.add(scene,key:key) {
            setPage(.planning,openPlan:true)
        } else { notify(plans.storageError ?? "这条行程暂时无法保存。") }
    }
    func routeNamed(_ label:String,at index:Int) -> (Int,Int)? {
        let key=PlaceMatching.normalized(label)
        for n in maps.keys.sorted(by:{ abs($0-index)<abs($1-index) }) {
            if let route=maps[n]?.routes.firstIndex(where:{ PlaceMatching.normalized($0.label)==key }) {
                return (n,route)
            }
        }
        return nil
    }
    func expand(_ index:Int?=nil) {
        guard insight != nil,detail==nil else { return }
        if let index {
            if maps[index] != nil { selectedMap=index }
            else { currentMap?.show(.all) }
        }
        resultMode = .browse
        focusSection=index
        expanded=true
    }

    func focusGroup(_ row:Insight.Row) {
        filter.focus(row)
        expanded=false
    }

    func toggleCheck(_ key:String) {
        if !checked.insert(key).inserted { checked.remove(key) }
        persistChecks()
    }

    private func persistChecks() {
        guard let id=result?.id else { return }
        let key="checks."+id
        if checked.isEmpty { UserDefaults.standard.removeObject(forKey:key) }
        else { UserDefaults.standard.set(checked.sorted(),forKey:key) }
    }
    func update(_ note:Note) {
        if let index=result?.items.firstIndex(where: { $0.id==note.id }) { result?.items[index]=note }
        if let index=preview.firstIndex(where: { $0.id==note.id }) { preview[index]=note }
        if detail?.id==note.id { detail?.preview=note }
    }
    func findInResults() {
        guard canFind else { return }
        resultMode = .find
        findVersion+=1
    }
    func toggleSelection(_ id:String) {
        guard var ids=resultMode.selection else { return }
        if !ids.insert(id).inserted { ids.remove(id) }
        resultMode = .select(ids)
    }
}
