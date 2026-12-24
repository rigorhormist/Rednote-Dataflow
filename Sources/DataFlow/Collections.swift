import SwiftUI

struct CollectionTitle<Actions:View>:View {
    let title:String
    var count:Int?
    @ViewBuilder var actions:Actions
    var body:some View {
        HStack(spacing:12) {
            Text(title).font(.system(size:24,weight:.medium))
            if let count { Text("\(count)").font(.system(size:15)).foregroundStyle(Color.quiet).monospacedDigit() }
            Spacer()
            actions
        }.frame(minHeight:44)
    }
}
struct RowSurface:ViewModifier {
    @State private var hovering=false
    func body(content:Content) -> some View {
        content.padding(14).frame(maxWidth:.infinity,alignment:.leading)
            .background(.white.opacity(hovering ? 0.07 : 0),in:RoundedRectangle(cornerRadius:14))
            .contentShape(Rectangle()).onHover { hovering=$0 }
    }
}

struct DraftsView:View {
    @EnvironmentObject private var ws:Workspace
    @State private var drafts:[Draft]=[]
    @State private var remove:Draft?
    @State private var loading=true
    private var shown:[Draft] {
        drafts.filter { ws.draftScope=="全部" || (ws.draftScope=="私信") == $0.dm }
    }
    var body:some View {
        VStack(spacing:13) {
            CollectionTitle(title:"草稿",count:shown.count) {
                Button { ws.setPage(.history) } label: { Label("发送记录",systemImage:"paperplane") }
                    .buttonStyle(CapsuleAction(subtle:true))
                Button { ws.panel = .incoming } label: { Label("录入手机私信",systemImage:"iphone") }
                    .buttonStyle(CapsuleAction())
            }
            Segments(options:["全部","私信","公开回复"],current:$ws.draftScope)
                .frame(maxWidth:.infinity,alignment:.leading)
            Color.clear.frame(height:1).ground(.notes)
            if !loading && shown.isEmpty {
                Hint(title:"还没有草稿",detail:"可从笔记或评论开始写，也可录入手机私信。",symbol:"square.and.pencil")
            }
            ScrollView {
                LazyVStack(spacing:4) {
                    ForEach(shown) { d in
                        HStack(spacing:12) {
                            Button { ws.panel = .composer(Recipient(d)) } label: {
                                HStack(alignment:.top,spacing:13) {
                                    Avatar(person:d.displayAuthor,size:38)
                                    VStack(alignment:.leading,spacing:6) {
                                        HStack {
                                            Text(d.author.name).fontWeight(.semibold)
                                            Text(d.localOnly ? "本机草稿" : modeLabel(d.mode)).foregroundStyle(Color.focusInk)
                                            Text(d.title).foregroundStyle(Color.quiet).lineLimit(1)
                                            Spacer()
                                            Text(dateText(d.stamp ?? 0)).font(.caption).foregroundStyle(Color.quiet)
                                        }
                                        Text(d.body.isEmpty ? d.incoming : d.body).font(.system(size:15)).lineSpacing(4).lineLimit(3)
                                    }
                                }.multilineTextAlignment(.leading).modifier(RowSurface())
                            }.buttonStyle(.plain)
                            IconButton("删除草稿","trash") { remove=d }
                        }
                    }
                }
            }
        }.frame(maxWidth:1080)
        .confirmationDialog("删除这份本机草稿？",isPresented:Binding(get:{ remove != nil },set:{ if !$0 { remove=nil } }),titleVisibility:.visible,presenting:remove) { draft in
            Button("删除",role:.destructive) {
                Task {
                    do { try await ws.api.ok("discard",["key":draft.key]);ws.revision+=1 }
                    catch { ws.notify(message(error)) }
                }
            }
            Button("取消",role:.cancel) {}
        }.task(id:ws.revision) {
            do { drafts=try await ws.api.list("drafts") } catch { if !Task.isCancelled { ws.notify(message(error)) } }
            loading=false
        }
    }
}

struct HistoryView:View {
    @EnvironmentObject private var ws:Workspace
    @State private var entries:[Delivery]=[]
    @State private var loading=true
    var body:some View {
        VStack(spacing:14) {
            CollectionTitle(title:"发送记录") {
                IconButton("刷新记录","arrow.clockwise") { ws.revision+=1 }
            }
            Color.clear.frame(height:1).ground(.notes)
            if entries.isEmpty && !loading { Hint(title:"还没有发送记录",symbol:"paperplane") }
            ScrollView {
                LazyVStack(alignment:.leading,spacing:6) {
                    ForEach(entries.indices,id:\.self) { i in
                        let r=entries[i]
                        VStack(alignment:.leading,spacing:9) {
                            HStack {
                                Text(r.author).fontWeight(.medium)
                                Text(modeLabel(r.mode)).foregroundStyle(Color.quiet)
                                Text(r.stateTitle).foregroundStyle(r.state=="submitted" ? Color.focusInk : .orange)
                                Spacer()
                                Text(dateText(r.stamp)).foregroundStyle(Color.quiet)
                            }
                            Text(r.body).textSelection(.enabled).font(.system(size:15))
                            if !r.ref.hasPrefix("notice/"),let id=r.ref.split(separator:"/").first {
                                Button(r.title) { ws.open(id:String(id)) }.buttonStyle(.plain).foregroundStyle(Color.quiet)
                            }
                        }.modifier(RowSurface())
                    }
                }
            }
        }.frame(maxWidth:1080).task(id:ws.revision) {
            do { entries=try await ws.api.list("history") } catch { if !Task.isCancelled { ws.notify(message(error)) } }
            loading=false
        }
    }
}

