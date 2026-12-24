import SwiftUI

/// Lay out the next note in the shortest column, using its actual measured title.
struct Waterfall:Layout {
    var gap:CGFloat=15
    static func columns(for width:CGFloat) -> Int {
        guard width.isFinite else { return 4 }
        if width < 564 { return 2 }
        if width < 813 { return 3 }
        return max(4,Int(min(12,(width+15)/233)))
    }
    static func distribute(_ heights:[CGFloat],columns:Int,vertical:CGFloat) -> ([CGPoint],CGFloat) {
        var bottom=[CGFloat](repeating:0,count:columns)
        let positions=heights.map { height -> CGPoint in
            let col=bottom.indices.min(by:{ bottom[$0]<bottom[$1] }) ?? 0
            let point=CGPoint(x:CGFloat(col),y:bottom[col])
            bottom[col]+=height+vertical
            return point
        }
        return (positions,bottom.max() ?? 0)
    }
    private func layout(_ width:CGFloat,_ subviews:Subviews) -> (CGFloat,[CGPoint],CGFloat) {
        let cols=Self.columns(for:width)
        let cell=max(1,(width-gap*CGFloat(cols-1))/CGFloat(cols))
        let sizes=subviews.map { $0.sizeThatFits(.init(width:cell,height:nil)).height }
        let (positions,height)=Self.distribute(sizes,columns:cols,vertical:22)
        return (cell,positions,height)
    }
    func sizeThatFits(proposal:ProposedViewSize,subviews:Subviews,cache:inout ()) -> CGSize {
        // SwiftUI probes the ideal, zero and unbounded sizes before the real frame.
        let width=proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? 900
        return CGSize(width:width,height:layout(width,subviews).2)
    }
    func placeSubviews(in bounds:CGRect,proposal:ProposedViewSize,subviews:Subviews,cache:inout ()) {
        let (cell,positions,_)=layout(bounds.width,subviews)
        for (view,origin) in zip(subviews,positions) {
            view.place(at:CGPoint(x:bounds.minX+origin.x*(cell+gap),y:bounds.minY+origin.y),
                       anchor:.topLeading,proposal:.init(width:cell,height:nil))
        }
    }
}

struct Gallery:View {
    let notes:[Note]
    let images:Namespace.ID
    @EnvironmentObject private var ws:Workspace
    @State private var anchor:String?
    var body:some View {
        ScrollView {
            Waterfall {
                ForEach(notes) { note in
                    Tile(note:note,images:images).id(note.id)
                }
            }.scrollTargetLayout().padding(.bottom,84)
        }
        .scrollPosition(id:$anchor,anchor:.top)
        .onChange(of:ws.result?.id) { if ws.result?.added==nil { anchor=notes.first?.id } }
        .onChange(of:ws.filter) { anchor=notes.first?.id }
        .scrollIndicators(.hidden)
        .accessibilityLabel("搜索结果")
    }
}

struct Tile:View {
    let note:Note
    let images:Namespace.ID
    @EnvironmentObject private var ws:Workspace
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var visible=false
    @State private var hover=false
    var body:some View {
        let choosing=ws.resultMode.selection != nil
        let selected=ws.resultMode.selection?.contains(note.id)==true
        Button {
            if choosing { ws.toggleSelection(note.id) }
            else { ws.show(note) }
        } label: {
            VStack(alignment:.leading,spacing:8) {
                cover
                    .overlay {
                        if selected { RoundedRectangle(cornerRadius:12).strokeBorder(Color.focusInk,lineWidth:2) }
                    }
                Text(note.title).font(.system(size:15.5,weight:.regular)).lineSpacing(3)
                    .foregroundStyle(.white.opacity(0.94))
                    .multilineTextAlignment(.leading).lineLimit(2)
                    .fixedSize(horizontal:false,vertical:true).padding(.horizontal,2)
                HStack(spacing:7) {
                    Avatar(person:note.author,size:21)
                    Text(note.author.name).lineLimit(1).truncationMode(.tail)
                    Spacer(minLength:1)
                    HStack(spacing:4) {
                        Image(systemName:"heart").font(.system(size:14))
                        Text(note.likes?.text ?? "—").monospacedDigit()
                    }.fixedSize()
                }.font(.system(size:13)).foregroundStyle(.white.opacity(0.76)).padding(.horizontal,2)
            }.contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(note.title+"，"+note.author.name)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("post."+note.id)
        .overlay(alignment:.topTrailing) {
            if choosing {
                Image(systemName:selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size:21,weight:.medium))
                    .foregroundStyle(selected ? Color.focusInk : .white)
                    .frame(width:31,height:31).background(.black.opacity(0.6),in:Circle())
                    .padding(9).allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .onScrollVisibilityChange(threshold:0.001) { visible=$0 }
        .onHover { hover=$0 }
        .contextMenu {
            Button("查看笔记") { ws.show(note) }
            if choosing {
                Button(selected ? "取消选中" : "选中笔记") { ws.toggleSelection(note.id) }
            } else if !ws.busy {
                Button("选择多篇") { ws.resultMode = .select([note.id]) }
            }
            Button("复制标题") { NSPasteboard.general.clearContents();NSPasteboard.general.setString(note.title,forType:.string) }
        }
    }
    private func refreshCover() async -> String? {
        struct Cover:Decodable { let url:String }
        guard visible,ws.historical,!ws.busy,!Task.isCancelled else { return nil }
        let reply:Cover?=try? await ws.api.call("cover",["id":note.id])
        return reply?.url
    }
    private var cover:some View {
        Group {
            if ws.detail?.id==note.id && !reduced {
                Color.clear
            } else if !visible {
                RoundedRectangle(cornerRadius:12).fill(.white.opacity(0.062))
            } else {
                Picture(src:note.thumb,alternate:note.preview,fallback:note.desc.isEmpty ? note.title : note.desc,
                        renewCover:{ await refreshCover() })
                    .clipShape(RoundedRectangle(cornerRadius:12))
                    .brightness(hover ? 0.032 : 0)
                    .overlay(alignment:.topLeading) {
                        if note.isVideo {
                            Image(systemName:"play.fill").font(.system(size:10))
                                .frame(width:26,height:26).background(.black.opacity(0.52),in:Circle()).padding(9)
                        }
                    }
                    .matchedGeometryEffect(id:note.id,in:images)
            }
        }
        .aspectRatio(note.ratio,contentMode:.fit)
        .frame(maxWidth:.infinity)
    }
}
