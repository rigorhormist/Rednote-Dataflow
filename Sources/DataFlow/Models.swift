import Foundation

enum Page: String, Hashable {
    case search, drafts, planning, history
    static let navigationPages: [Page] = [.search, .drafts, .planning]
    var primary: Page {
        switch self {
        case .history: return .drafts
        default: return self
        }
    }
    var navigationTitle: String {
        switch self {
        case .search: "搜索"
        case .drafts: "草稿"
        case .planning: "规划"
        case .history: "发送记录"
        }
    }
}

enum Placement: String, CaseIterable, Identifiable {
    case left, top, right
    var id: Self { self }
    var label: String {
        switch self { case .left: "左侧分组"; case .top: "顶部概览"; case .right: "右侧解读" }
    }
    var symbol: String {
        switch self { case .left: "sidebar.left"; case .top: "rectangle.topthird.inset.filled"; case .right: "sidebar.right" }
    }
}

struct SearchSettings: Codable, Equatable {
    var mode = "codex"
    var limit: Int?
    var readLimit:Int?
    var readImages:Bool? = false
    var readComments:Bool? = false
    var sort: String?
    var span: String?
    var kind: String?
    var scope: String?
    var location: String?
    var direct: Bool { mode == "keyword" }
    var labels: [String] {
        [limit.map { "\($0) 篇" }, direct ? nil : readLimit.map { "核对 \($0) 篇正文" },
         direct || readImages != true ? nil : "图中文字",
         direct || readComments != true ? nil : "评论", span,kind,scope,location,sort].compactMap { $0 }
    }
    var fields: [String: Any] {
        ["mode":mode, "limit":limit as Any, "readLimit":readLimit as Any,
         "readImages":readImages ?? false, "readComments":readComments ?? false,
         "sort":sort as Any, "span":span as Any, "kind":kind as Any,
         "scope":scope as Any, "location":location as Any]
    }
}

struct Person: Decodable, Hashable {
    let id: String
    let name: String
    let avatar: String
    var profile: URL? { id.isEmpty ? nil : URL(string:"https://www.xiaohongshu.com/user/profile/"+id) }
}

// The upstream service uses both localized counts (e.g. 1.2万) and JSON numbers.
struct Metric: Decodable {
    let text: String
    var magnitude: Double {
        let numeric = text.replacingOccurrences(of:",",with:"").prefix { $0.isASCII && ($0.isNumber || $0 == ".") }
        guard let value=Double(numeric),value.isFinite else { return -1 }
        return value * (text.contains("亿") ? 100_000_000 : text.contains("万") ? 10_000 : 1)
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let s = try? c.decode(String.self) { text = s }
        else { text = String(try c.decode(Int.self)) }
    }
}

struct Comment: Decodable, Identifiable {
    let id: String
    let user: Person
    let text: String
    let time: Double
    let depth: Int
    let likes: Metric?
}

struct Note: Decodable, Identifiable {
    let id, title, kind, summary, thumb, preview: String
    var desc:String
    let author: Person
    let hasDetail:Bool
    let publicBody:Bool?
    let publicDate:String?
    let time, refreshed: Double
    let width, height: Double?
    let likes, count, collects: Metric?
    var photos: [String]?
    var video: String?
    let link, opener: String?
    let comments: [Comment]?
    let more: Bool?
    var ratio: Double {
        guard let width, let height, width>0, height>0 else { return 0.8 }
        return max(0.2,min(5,width/height))
    }
    var isVideo: Bool { kind == "video" }
}

struct Insight: Codable {
    struct Tip:Codable {
        let text:String
        let sources:[String]
    }
    struct DetailStop:Codable,Equatable,Identifiable {
        let label:String
        var minutes:Int
        var sources:[String]=[]
        var id:String { label }
    }
    struct Row: Codable {
        let label: String
        let text, date, value, locality: String?
        let sources: [String]
        let cells: [String]?
        var tips:[Tip]?
        var mentions:[String]?
        var details:[DetailStop]?
        var exit:String?
        var sunset:Bool?
        var references:[String] {
            var seen=Set<String>()
            return ((mentions ?? [])+sources+(tips ?? []).flatMap(\.sources)+(details ?? []).flatMap(\.sources))
                .filter { seen.insert($0).inserted }
        }
        var suggestions:[Tip] {
            let values=tips ?? []
            if values.isEmpty && !explanation.isEmpty { return [Tip(text:explanation,sources:sources)] }
            return values.sorted { $0.sources.count>$1.sources.count }
        }
        var explanation: String { text ?? cells?.joined(separator:"，") ?? "" }
    }
    struct Visit:Codable {
        var stay:Int
        var at:String?
        var beforeSunset:Int?
        var via:String?
        var meal:Bool=false
    }
    struct TransitOption:Codable {
        let from:String
        let to:String
        let station:String
        let sources:[String]
    }
    struct Route:Codable {
        let label: String
        var stops: [Int]
        let mode: String
        var start:String?
        var finish:String?
        var visits:[Visit]?
        var flexible:Bool?
        var option:Row?
        var transit:[TransitOption]?
        var suggestedMode:String { ["walk","drive"].contains(mode) ? mode : "auto" }
    }
    struct Area:Codable {
        let label: String
        let stops: [Int]
        let radius: Int?
    }
    let routes: [Route]?
    let areas: [Area]?
    let kind, title, summary: String
    let rows: [Row]
    let columns: [String]?
    let followups: [String]
    var sources:[String] {
        var seen=Set<String>()
        // Count the citations of the analysis itself. Further mentions found
        // while restoring an old roadbook belong to their individual stops.
        return rows.flatMap(\.sources).filter { seen.insert($0).inserted }
    }
    // The first section's original title is already the document title.
    func heading(at index:Int,hasMap:Bool) -> String {
        guard index==0 else { return title }
        switch kind {
        case "plan": return hasMap ? "行程安排" : "步骤安排"
        case "checklist": return "行动清单"
        case "map": return "地点与路线"
        case "cautions": return "还要核对"
        case "timeline": return "时间线"
        case "comparison", "options": return "方案对比"
        case "facts": return "关键信息"
        case "groups": return "笔记分组"
        default: return "主要结论"
        }
    }
    var icon:String {
        switch kind {
        case "map": "map"
        case "plan": "point.topleft.down.to.point.bottomright.curvepath"
        case "timeline": "calendar"
        case "checklist": "checklist"
        case "comparison","options": "tablecells"
        case "facts": "list.bullet.rectangle"
        case "cautions": "exclamationmark.circle"
        case "groups": "square.grid.2x2"
        default: "text.alignleft"
        }
    }
}
struct SearchRequest: Decodable {
    let query, mode: String
    let limit: Int?
}
struct SearchCall: Decodable {
    let keyword: String
    let filters: [String:String]
    let count: Int?
    var description: String {
        ["sort_by","publish_time","note_type","search_scope","location"]
            .compactMap { filters[$0] }.filter { $0 != "不限" }.joined(separator:"，")
    }
}
struct SearchResult: Decodable, Identifiable {
    struct Reading:Decodable {
        let target,attempted,unavailable:Int
    }
    let id, title: String
    let stamp: Double
    let request: SearchRequest
    let total: Int
    let added: Int?
    let partial: Bool?
    let calls: [SearchCall]
    let windows: [Insight]
    let reviewed:[String:Double]?
    let reading:Reading?
    struct Channels:Decodable {
        let pages,details,pictures,comments:Int
    }
    var channels:Channels? = nil
    let analysisIssue:Bool?
    let basedOn:String?
    var citations:[String] {
        var seen=Set<String>()
        return windows.flatMap(\.sources).filter { seen.insert($0).inserted }
    }
    var items: [Note]
    var canExtend: Bool { request.mode == "codex" }
}
struct SearchJob: Decodable {
    let id, phase: String
    let count: Int
    let request: SearchRequest
    let extending: Bool
    let analyzing: Bool?
    let preview: [Note]?
    let keywords: [String]
    var selected: Bool? = nil
    var title: String? = nil
    var report: Insight? = nil
}
struct SearchState: Decodable {
    var localRuntime: Int? = nil
    let error: String?
    let result: SearchResult?
    let running: SearchJob?
    let settings: SearchSettings?
}
struct Recent: Decodable, Identifiable {
    let id, query, title: String
    let analysis: Bool?
    let stamp: Double
    let count: Int
}
struct Account: Decodable {
    let logged: Bool
    let name: String
    enum State:String,Decodable { case checked, saved, missing, unknown }
    var state:State?=nil
}
struct Draft: Decodable, Identifiable {
    var id: String { key }
    let ref, key, mode, title, quote, body, incoming: String
    let author: Person
    let dm: Bool
    let stamp: Double?

    // Older drafts can still be edited without resolving a retired target,
    // loading its avatar or exposing its profile to the handoff flow.
    var localOnly:Bool { ref.hasPrefix("notice/") }
    var displayAuthor:Person { localOnly ? Person(id:"",name:author.name,avatar:"") : author }
}
struct Delivery: Decodable {
    let mode, ref, author, title, body, state: String
    let stamp: Double
    var stateTitle: String {
        ["submitted":"已提交","pending":"提交中","unknown":"待核实","failed":"失败"][state] ?? "待核实"
    }
}
struct Recipient {
    let ref, mode, title, quote: String
    let author: Person
    var draft: Draft? = nil
    var opener: String? = nil
    var dm: Bool { mode == "dm" }
    var localOnly:Bool { draft?.localOnly==true }
    var label: String { localOnly ? "本机草稿" : modeLabel(mode) }
    init(_ note: Note, comment: Comment? = nil, dm: Bool = false) {
        ref=note.id + (comment.map { "/"+$0.id } ?? "")
        mode=dm ? "dm" : comment == nil ? "comment" : "reply"
        title=note.title
        author=comment?.user ?? note.author
        quote=comment?.text ?? ""
        if mode=="comment" { opener=note.opener }
    }
    init(_ d: Draft) {
        ref=d.ref; mode=d.mode; title=d.title; quote=d.quote; author=d.displayAuthor; draft=d
    }
}
struct Preview: Decodable {
    let ticket, account, mode, author, title, quote, body: String
}
struct Profile: Decodable {
    struct Post: Identifiable, Decodable { let id, title: String }
    let bio: String
    let items: [Post]
}
struct ListResponse<Row: Decodable>: Decodable { let items:[Row] }
struct Acknowledgement: Decodable { let ok: Bool }
struct Submission: Decodable { let status:String }
struct Suggestion: Decodable { let body:String }

func modeLabel(_ mode:String) -> String {
    ["comment":"公开评论","reply":"公开回复","notification":"历史回复","dm":"私信草稿"][mode] ?? "回复"
}
func dateText(_ input: Double) -> String {
    guard input>0 else { return "" }
    let date=Date(timeIntervalSince1970: input>1e11 ? input/1000 : input)
    return date.formatted(.dateTime.locale(Locale(identifier:"zh_CN")).month(.defaultDigits).day().hour().minute())
}

enum ResultMode: Equatable {
    case browse, find, select(Set<String>)

    var selection:Set<String>? {
        if case .select(let ids)=self { return ids }
        return nil
    }
}

struct NoteFilter: Equatable {
    var kind = "全部"
    var order = "搜索顺序"
    var ids: Set<String>?
    var group: String?
    var text=""
    static let kinds=["全部","图文","视频"]
    static let orders=["搜索顺序","最多点赞","最多收藏","最多评论"]
    mutating func resetGroup() { ids=nil; group=nil }
    mutating func focus(_ row:Insight.Row) {
        if ids==Set(row.sources) { resetGroup() }
        else { ids=Set(row.sources); group=row.label; kind="全部" }
    }
    func filtered(_ notes:[Note]) -> [Note] {
        let term=text.trimmingCharacters(in:.whitespacesAndNewlines)
        let matches=notes.filter { note in
            (ids?.contains(note.id) ?? true) &&
            (kind=="全部" || (kind=="视频") == note.isVideo) &&
            (term.isEmpty || note.title.localizedStandardContains(term) || note.author.name.localizedStandardContains(term))
        }
        if order=="搜索顺序" { return matches }
        let measure: (Note) -> Double = { note in
            (order=="最多点赞" ? note.likes : order=="最多收藏" ? note.collects : note.count)?.magnitude ?? -1
        }
        return matches.sorted { measure($0)>measure($1) }
    }
}
