import SwiftUI

struct SheetContents:View {
    let item:Panel
    @EnvironmentObject private var ws:Workspace
    var body:some View {
        Group {
            switch item {
            case .range: if let r=ws.result { RangePanel(result:r) }
            case .account: AccountPanel()
            case .incoming: IncomingPanel()
            case .composer(let recipient): Composer(recipient:recipient)
            case .author(let person,let note): ProfilePanel(person:person,noteID:note)
            case .photo(let n,let index): PhotoPanel(note:n,index:index)
            case .help: helpPanel
            }
        }.preferredColorScheme(.dark)
    }
    private var helpPanel:some View {
        VStack(alignment:.leading,spacing:18) {
            PanelHeading("搜索说明")
            Text("点左下角头像或「更多」中的「账号管理」。用小红书 App 扫码后可搜索笔记，需要分析时再登录 ChatGPT。")
            Text("按 ⌘K 输入问题，回车搜索。点放大镜切换 Codex 或关键词搜索。")
            Text("点数字角标看来源。底部的「深入分析」会重新分析全部入选笔记，原记录仍保留。")
            Text("点开地图可切换行程和出行方式。地图只画查到的道路，半径和范围供参考。将行程存入规划后，可选地点、调整时间，再请 Codex 审查。")
            Text("按 ⌘F 查找标题或作者。多选笔记后可一次复制所有选中标题。")
            Text("按 ⌘, 调整搜索设置。「继续找」沿用原条件换词搜索并去重。可在底部更多菜单打开「本次检索」。")
            Text("最近 30 次搜索保存在本机。Codex 搜索会使用当前账号额度，关键词搜索不调用 Codex。")
                .foregroundStyle(Color.quiet)
        }.lineSpacing(5).panelStyle(510)
    }
}

struct RangePanel:View {
    let result:SearchResult
    @EnvironmentObject private var ws:Workspace
    var body:some View {
        VStack(alignment:.leading,spacing:16) {
            PanelHeading("本次检索")
            Text(result.request.query).font(.system(size:15)).lineSpacing(4).lineLimit(4).textSelection(.enabled)
            Text(dateText(result.stamp)).foregroundStyle(Color.quiet)
            HStack(spacing:23) {
                if let limit=result.request.limit { Text("每轮目标 \(limit) 篇") }
                Text("去重后 \(result.total) 篇")
                Text((result.canExtend ? "选中" : "返回")+" \(result.items.count) 篇")
            }.font(.system(size:14)).monospacedDigit()
            if !result.windows.isEmpty || result.reading != nil {
                HStack(spacing:23) {
                    if let count=result.reviewed?.count { Text("已读正文 \(count) 篇") }
                    Text("引用 \(result.citations.count) 篇")
                }.foregroundStyle(Color.quiet).monospacedDigit()
            }
            if let stats=result.reading {
                Text("本轮目标核对 \(stats.target) 篇，尝试 \(stats.attempted) 篇，未读到正文 \(stats.unavailable) 篇。")
                    .font(.system(size:13)).foregroundStyle(Color.quiet).monospacedDigit()
            }
            if let channels=result.channels {
                HStack(spacing:19) {
                    if channels.pages>0 { Text("公开页 \(channels.pages) 篇") }
                    if channels.details>0 { Text("完整详情 \(channels.details) 篇") }
                    if channels.pictures>0 { Text("读图 \(channels.pictures) 张") }
                    if channels.comments>0 { Text("评论 \(channels.comments) 条") }
                }.font(.system(size:13)).foregroundStyle(Color.quiet).monospacedDigit()
            }
            if result.analysisIssue==true {
                Text("分析未完成。可返回笔记列表，点「深入分析」重试。").foregroundStyle(.orange)
            }
            ScrollView {
                VStack(spacing:0) {
                    ForEach(result.calls.indices,id:\.self) { i in
                        let item=result.calls[i]
                        Line()
                        HStack {
                            VStack(alignment:.leading,spacing:5) {
                                Text(item.keyword).font(.system(size:14,weight:.medium)).textSelection(.enabled)
                                Text(item.description).foregroundStyle(Color.quiet)
                            }
                            Spacer()
                            Text(item.count.map { "\($0) 篇" } ?? "读取失败").monospacedDigit()
                        }.padding(.vertical,10)
                    }
                }
            }.frame(height:min(168,CGFloat(result.calls.count)*67))
            Text("只统计本次返回的笔记。小红书每批常见约 20 篇，批次之间可能重复。")
                .foregroundStyle(Color.quiet).lineSpacing(4)
            HStack {
                Button("搜索设置") { ws.panel=nil;ws.showTool(.settings) }.buttonStyle(CapsuleAction())
                Spacer()
                if result.canExtend && !ws.busy {
                    Button("继续找") { ws.panel=nil;ws.start(more:true) }.buttonStyle(CapsuleAction(primary:true))
                }
            }
        }.panelStyle(548)
    }
}

struct PhotoPanel:View {
    let note:Note
    @State var index:Int
    var body:some View {
        let frame=NSScreen.main?.visibleFrame ?? CGRect(x:0,y:0,width:1200,height:810)
        let photos=note.photos ?? []
        VStack {
            PanelHeading(note.title)
            if photos.indices.contains(index) {
                Picture(src:photos[index],alternate:index==0 ? note.thumb : "",edge:3650,fit:true,
                        fallback:"图片已过期，请刷新笔记。",nextPhoto:photos.indices.contains(index+1) ? photos[index+1] : nil)
                    .frame(height:min(840,frame.height*0.68))
                if photos.count>1 { PhotoSteps(index:$index,count:photos.count) }
            }
        }.panelStyle(min(1160,frame.width*0.77))
    }
}

struct ProfilePanel:View {
    let person:Person
    let noteID:String
    @EnvironmentObject private var ws:Workspace
    @State private var profile:Profile?
    @State private var reading=false
    @State private var problem=""
    var body:some View {
        VStack(alignment:.leading,spacing:15) {
            PanelHeading("作者主页")
            HStack {
                Avatar(person:person,size:44)
                Text(person.name).font(.headline)
                Spacer()
                if let url=person.profile {
                    Link(destination:url) { Label("原主页",systemImage:"arrow.up.right") }.buttonStyle(CapsuleAction())
                }
            }
            if let profile {
                ScrollView {
                    VStack(alignment:.leading,spacing:13) {
                        Text(profile.bio).lineSpacing(4).textSelection(.enabled)
                        ForEach(profile.items) { n in
                            Line()
                            Button { ws.open(id:n.id) } label: {
                                HStack { Text(n.title).lineLimit(2); Spacer(); Image(systemName:"chevron.right") }.contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }
                }.frame(maxHeight:342)
            } else {
                if !problem.isEmpty { Text(problem).foregroundStyle(.orange) }
                Button(reading ? "正在读取" : "读取公开主页") {
                    reading=true
                    Task {
                        defer { reading=false }
                        do { profile=try await ws.api.call("profile",["id":noteID]) }
                        catch { problem=message(error) }
                    }
                }.buttonStyle(CapsuleAction(primary:true)).disabled(reading)
            }
        }.panelStyle(482)
    }
}
