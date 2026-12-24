import SwiftUI
import AVKit

struct NoteReader:View {
    let target:ReadingTarget
    let images:Namespace.ID
    @EnvironmentObject private var ws:Workspace
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var section="正文"
    @State private var index=0
    @State private var loading=true
    @State private var problem=""
    @State private var instant:NotePreview?
    private var note:Note? {
        guard var record=ws.detail?.id==target.id ? ws.detail?.preview : target.preview else { return nil }
        if !record.hasDetail,record.publicBody != true,let instant {
            if !instant.text.isEmpty { record.desc=instant.text }
            record.photos=instant.photos
            record.video=instant.video
        }
        return record
    }
    var body:some View {
        GeometryReader { box in
            HStack(spacing:max(24,box.size.width*0.032)) {
                if let note, !note.thumb.isEmpty || note.photos?.isEmpty==false || note.video?.isEmpty==false {
                    media(note)
                        .matchedGeometryEffect(id:reduced ? "still-"+note.id : note.id,in:images)
                }
                VStack(alignment:.leading,spacing:14) {
                    if let note {
                        titleBar(note)
                        Line()
                        if !problem.isEmpty { failure }
                        Group {
                            HStack {
                                Avatar(person:note.author,size:38)
                                VStack(alignment:.leading,spacing:3) {
                                    Text(note.author.name).font(.system(size:14,weight:.medium)).lineLimit(1)
                                    if note.time>0 {
                                        Text(dateText(note.time)+" 发布").font(.caption).foregroundStyle(Color.quiet)
                                    } else if let date=note.publicDate,!date.isEmpty {
                                        Text(date).font(.caption).foregroundStyle(Color.quiet)
                                    }
                                }
                                Spacer()
                                if note.hasDetail && !note.author.id.isEmpty {
                                    Button { ws.panel = .composer(Recipient(note,dm:true)) } label: {
                                        Label("私信",systemImage:"bubble.left.and.bubble.right")
                                    }.buttonStyle(CapsuleAction())
                                    IconButton("作者主页","person.crop.circle") { ws.panel = .author(note.author,note.id) }
                                }
                            }
                            Text(note.title).font(.system(size:22,weight:.medium)).lineSpacing(4).textSelection(.enabled).lineLimit(3)
                            Segments(options:["正文","评论"],current:$section)
                            ScrollView {
                                if section=="正文" { article(note) }
                                else { comments(note) }
                            }.id(section)
                            Line()
                            HStack {
                                Button { ws.panel = .composer(Recipient(note)) } label: {
                                    Label("写评论",systemImage:"square.and.pencil")
                                }.buttonStyle(CapsuleAction(primary:true)).disabled(!note.hasDetail)
                                Spacer()
                                if note.refreshed>0 { Text(dateText(note.refreshed)+" 读取").font(.caption).foregroundStyle(Color.quiet) }
                            }
                        }
                    } else if loading {
                        ProgressView("正在读取笔记").frame(maxWidth:.infinity,maxHeight:.infinity)
                    } else { failure }
                }
                .frame(width:min(518,max(360,box.size.width*0.35)))
                .frame(maxHeight:.infinity,alignment:.top)
                .ground(.right)
            }.frame(width:box.size.width,height:box.size.height).ground(.notes)
        }
        .padding(.horizontal,42).padding(.top,12).padding(.bottom,32)
        .workspaceBackground().background(Color.navigationGround)
        .task(id:target.id) { await load() }
    }
    private var failure:some View {
        HStack {
            Text(note?.publicBody==true ? "已读公开正文，评论未加载。" : instant==nil ? problem : "仅显示预览，完整笔记未加载。")
                .foregroundStyle(.orange).help(problem)
            Button("重试") { Task { await load(refresh:true) } }.buttonStyle(CapsuleAction())
        }
    }
    private func titleBar(_ note:Note) -> some View {
        HStack(spacing:8) {
            if loading {
                ProgressView().controlSize(.small).frame(width:18)
                Text(note.hasDetail ? "正在刷新" : note.publicBody==true ? "已读公开正文，正在加载评论" : instant != nil ? "预览，正在加载完整笔记" : "正在读取正文")
                    .font(.caption).foregroundStyle(Color.quiet).lineLimit(1)
            } else {
                IconButton("刷新笔记与评论","arrow.clockwise") { Task { await load(refresh:true) } }
            }
            Spacer()
            if let raw=note.link,let url=URL(string:raw) {
                Link(destination:url) { Label("原帖",systemImage:"arrow.up.right") }.buttonStyle(CapsuleAction())
            }
        }
    }
    @ViewBuilder private func media(_ note:Note) -> some View {
        if let video=note.video,!video.isEmpty,let source=URL(string:video) {
            VideoCover(note:note,source:source)
        } else {
            let photos=note.photos ?? []
            let src=photos.indices.contains(index) ? photos[index] : note.thumb
            ZStack(alignment:.bottom) {
                Button { if photos.indices.contains(index) { ws.panel = .photo(note,index) } } label: {
                    Picture(src:src,alternate:index==0 ? note.thumb : "",edge:src==note.thumb ? 740 : 2200,
                            fit:true,fallback:"图片已过期，请刷新笔记。",
                            nextPhoto:photos.indices.contains(index+1) ? photos[index+1] : nil)
                        .frame(maxWidth:.infinity,maxHeight:.infinity).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("放大图片")
                if photos.count>1 {
                    PhotoSteps(index:$index,count:photos.count).padding(.bottom,12)
                }
            }
        }
    }
    private func article(_ note:Note) -> some View {
        VStack(alignment:.leading,spacing:16) {
            if !note.desc.isEmpty || note.hasDetail {
                Text(note.desc.isEmpty ? "这篇笔记没有附加正文。" : note.desc)
                    .font(.system(size:15)).lineSpacing(7).textSelection(.enabled)
                    .fixedSize(horizontal:false,vertical:true)
            }
            HStack(spacing:22) {
                Label(note.likes?.text ?? "—",systemImage:"heart")
                Label(note.collects?.text ?? "—",systemImage:"bookmark")
                Button { section="评论" } label: { Label(note.count?.text ?? "—",systemImage:"bubble.right") }.buttonStyle(.plain)
            }.foregroundStyle(Color.quiet)
            if !note.summary.isEmpty {
                Line()
                Label(note.summary,systemImage:"note.text").foregroundStyle(Color.quiet).lineSpacing(5).textSelection(.enabled)
            }
        }.frame(maxWidth:.infinity,alignment:.leading).padding(.bottom,18)
    }
    private func comments(_ note:Note) -> some View {
        let list=note.comments ?? []
        return LazyVStack(alignment:.leading,spacing:16) {
            if list.isEmpty {
                Text(note.hasDetail ? "暂无可查看的评论。" : loading ? "正在加载评论" : "暂时无法读取评论。")
                    .foregroundStyle(Color.quiet)
            }
            ForEach(list) { c in
                HStack(alignment:.top,spacing:11) {
                    Avatar(person:c.user,size:28)
                    VStack(alignment:.leading,spacing:6) {
                        HStack {
                            Text(c.user.name).fontWeight(.medium).lineLimit(1)
                            if c.user.id==note.author.id,!c.user.id.isEmpty { Text("作者").font(.caption).foregroundStyle(Color.focusInk) }
                            Spacer()
                            Text(dateText(c.time)).font(.caption)
                        }.foregroundStyle(Color.quiet)
                        Text(c.text.isEmpty ? "图片评论，请在原帖查看" : c.text)
                            .font(.system(size:14)).lineSpacing(5).textSelection(.enabled)
                        HStack(spacing:15) {
                            Button("回复") { ws.panel = .composer(Recipient(note,comment:c)) }
                            if !c.user.id.isEmpty {
                                Button("私信") { ws.panel = .composer(Recipient(note,comment:c,dm:true)) }
                            }
                        }.buttonStyle(.plain).foregroundStyle(Color.quiet)
                    }
                }.padding(.leading,c.depth>0 ? 30 : 0)
            }
            if note.hasDetail && (note.more==true || (note.count?.magnitude ?? 0)>Double(list.count)) {
                Button(loading ? "正在加载" : "加载更多评论") {
                    Task { await load(refresh:true,more:true) }
                }.buttonStyle(CapsuleAction()).disabled(loading)
            }
        }.padding(.bottom,20)
    }
    private func load(refresh:Bool=false,more:Bool=false) async {
        loading=true
        problem=""
        var peek:Task<Void,Never>?
        defer { loading=false; peek?.cancel() }
        do {
            if !refresh || note?.hasDetail != true {
                let local:Note=try await ws.api.call("reader",["id":target.id])
                guard !Task.isCancelled,ws.detail?.id==target.id else { return }
                if local.hasDetail {
                    ws.update(local)
                    if !refresh { return }
                } else {
                    instant=nil
                    ws.detail?.preview=local
                    if let link=local.link,local.publicBody != true {
                        peek=Task {
                            let share=await LinkPreviews.shared.load(link,id:target.id)
                            guard !Task.isCancelled,ws.detail?.id==target.id,note?.hasDetail != true else { return }
                            instant=share
                        }
                    }
                }
            }
            let n:Note=try await ws.api.call("open",["id":target.id,"refresh":refresh,"more":more])
            guard !Task.isCancelled,ws.detail?.id==target.id else { return }
            if index>=(n.photos?.count ?? 0) { index=0 }
            ws.update(n)
            instant=nil
        } catch {
            if !Task.isCancelled { await peek?.value }
            if !Task.isCancelled { problem=message(error) }
        }
    }
}

struct PhotoSteps:View {
    @Binding var index:Int
    let count:Int
    var body:some View {
        HStack(spacing:8) {
            IconButton("上一张","chevron.left",dimension:34,size:14) { index=(index+count-1)%count }
                .keyboardShortcut(.leftArrow,modifiers:[])
            Text("\(index+1) / \(count)").monospacedDigit().fontWeight(.medium)
            IconButton("下一张","chevron.right",dimension:34,size:14) { index=(index+1)%count }
                .keyboardShortcut(.rightArrow,modifiers:[])
        }.padding(4).modifier(FloatingSurface(overArtwork:true))
    }
}

struct VideoCover:View {
    let note:Note
    let source:URL
    @State private var player:AVPlayer?
    @State private var failed=false
    var body:some View {
        ZStack {
            if let player,let item=player.currentItem {
                VideoPlayer(player:player)
                    .onDisappear { player.pause() }
                    .onReceive(item.publisher(for:\.status)) { status in
                        if status == .failed { failed=true;self.player=nil }
                    }
            } else {
                Picture(src:note.thumb,alternate:note.preview,edge:740,fit:true)
                if failed {
                    Text("视频暂时无法播放，请刷新笔记或查看原帖。")
                        .padding().background(.thickMaterial,in:Capsule())
                } else {
                    IconButton("播放视频","play.fill",dimension:58,size:22,filled:true) {
                        let playback=AVPlayer(url:source)
                        player=playback
                        playback.play()
                    }
                }
            }
        }.frame(maxWidth:.infinity,maxHeight:.infinity)
    }
}
