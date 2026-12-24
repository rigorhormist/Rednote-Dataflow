import SwiftUI

/// Edits stay local until Save. Opening a tool never hides or recreates the results.
struct SearchPreferences:View {
    @EnvironmentObject private var ws:Workspace
    @State private var options:SearchSettings
    @State private var target:String
    @State private var saving=false
    @State private var error=""
    @FocusState private var editing:Bool
    @Namespace private var choices
    @Environment(\.accessibilityReduceMotion) private var reduced

    init(initial:SearchSettings) {
        _options=State(initialValue:initial)
        _target=State(initialValue:initial.limit.map(String.init) ?? "")
    }
    private var valid:Bool { target.isEmpty || (1...100).contains(Int(target) ?? 0) }
    private var targets:[String] { ["自动","10","20","40","60","100"] }
    private var selectedTarget:String { target.isEmpty ? "自动" : target }
    private var moreInfo:String {
        switch (options.readImages==true,options.readComments==true) {
        case (false,false):"只读正文。可另选图中文字或评论。"
        case (true,false):"本机识别最多 12 张图。将识别出的文字交给 Codex 分析。"
        case (false,true):"最多读取 4 篇笔记的 20 条公开评论，去掉账号信息后交给 Codex。"
        case (true,true):"最多识别 12 张图、读取 20 条评论。交给 Codex 的补充材料仅含文字和日期。"
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:0) {
            HStack(spacing:12) {
                Text("搜索设置").font(.system(size:21,weight:.medium))
                Spacer()
                Button("恢复默认") {
                    options=SearchSettings(); target=""; error=""; editing=false
                }.buttonStyle(CapsuleAction(subtle:true))
                Button(saving ? "保存中" : "保存",action:save)
                    .keyboardShortcut("s",modifiers:.command)
                    .buttonStyle(CapsuleAction(primary:true)).disabled(!valid || saving)
            }.padding(.top,12).padding(.bottom,12)
            ScrollView {
                VStack(alignment:.leading,spacing:0) {
                    row("搜索方式",trailingSpace:false) {
                        choice("Codex",group:"mode",selected:!options.direct,icon:"text.magnifyingglass") { options.mode="codex" }
                        choice("关键词",group:"mode",selected:options.direct,icon:"magnifyingglass") { options.mode="keyword" }
                        Spacer()
                        Button { ws.panel = .account } label: {
                            HStack(spacing:6) {
                                Image(systemName:"person.crop.circle")
                                Text("账号管理")
                            }
                        }.buttonStyle(CapsuleAction(height:32))
                            .help("管理小红书和 Codex 登录")
                    }
                    row("目标篇数",hint:valid ? (options.direct ? "指定排序时只取一批，不限排序时合并不同排名。" : "每轮 1 至 100 篇，重复的只算一次。") : "请输入 1 至 100 的整数。",invalid:!valid) {
                        ForEach(targets,id:\.self) { value in
                            choice(value,group:"limit",selected:selectedTarget==value) {
                                target=value=="自动" ? "" : value
                                editing=false
                            }
                        }
                        TextField("自定",text:$target)
                            .textFieldStyle(.plain).multilineTextAlignment(.center)
                            .frame(width:54,height:30)
                            .background(.black.opacity(0.18),in:Capsule())
                            .overlay { Capsule().strokeBorder(valid ? editing || !targets.contains(selectedTarget) ? Color.focusInk : .separatorLine : Color.red) }
                            .focused($editing).accessibilityLabel("自定目标篇数")
                            .onSubmit { if valid { save() } }
                        Text("篇").foregroundStyle(Color.toolSupportingInk)
                    }
                    if !options.direct {
                        row("核对正文",hint:readingHelp) {
                            ForEach([0,12,24,40,60,100],id:\.self) { value in
                                choice(value==0 ? "自动" : String(value),group:"read",selected:value==(options.readLimit ?? 0)) {
                                    options.readLimit=value==0 ? nil : value
                                }
                            }
                            Text("篇").foregroundStyle(Color.toolSupportingInk)
                        }
                        row("补充材料",hint:moreInfo) {
                            choice("图中文字",group:"pictures",selected:options.readImages==true,icon:"text.viewfinder") {
                                options.readImages=options.readImages != true
                            }
                            choice("公开评论",group:"comments",selected:options.readComments==true,icon:"text.bubble") {
                                options.readComments=options.readComments != true
                            }
                        }
                    }
                    filter("发布时间",["不限","一天内","一周内","半年内"],$options.span)
                    filter("笔记类型",["不限","图文","视频"],$options.kind)
                    filter("搜索范围",["不限","已看过","未看过","已关注"],$options.scope)
                    filter("位置",["不限","同城","附近"],$options.location)
                    filter("排序",["综合","最新","最多点赞","最多评论","最多收藏"],$options.sort)
                }.padding(.vertical,4).padding(.trailing,8)
            }.scrollBounceBehavior(.basedOnSize)
            HStack {
                Text(options.direct ? "关键词搜索使用小红书的默认筛选。" : "自动选项由 Codex 决定。继续找沿用原搜索条件。")
                    .foregroundStyle(Color.toolSupportingInk)
                Spacer()
                if !error.isEmpty { Text(error).foregroundStyle(.orange) }
            }.font(.system(size:12.5)).padding(.top,12).padding(.bottom,20)
        }.padding(.horizontal,24).disabled(saving)
            .onChange(of:ws.codexSelection) { options.mode="codex" }
            .animation(WorkspaceMotion.selection(reduced),value:options.direct)
    }

    private var readingHelp:String {
        if let input=options.readLimit {
            return "本轮最多读 \(input) 篇。只看原帖时跳过分析。"
        }
        let n=Int(target).map { min(100,max(1,$0)) } ?? 60
        let count=min(n,60,max(12,(n*2+2)/3))
        return "入选 \(n) 篇时，普通分析读 \(count) 篇，深入分析最多读 \(n) 篇。"
    }

    private func row<Content:View>(_ title:String,hint:String?=nil,invalid:Bool=false,trailingSpace:Bool=true,
                                   @ViewBuilder items:()->Content) -> some View {
        VStack(alignment:.leading,spacing:0) {
            HStack(spacing:6) {
                Text(title).font(.system(size:14.5,weight:.medium)).frame(width:98,alignment:.leading)
                items()
                if trailingSpace { Spacer(minLength:0) }
            }
            .padding(.top,8).padding(.bottom,hint==nil ? 8 : 4)
            if let hint {
                Text(hint).font(.system(size:12.5)).foregroundStyle(invalid ? Color.orange : Color.toolSupportingInk)
                    .fixedSize(horizontal:false,vertical:true)
                    .padding(.leading,115).padding(.bottom,10)
            }
            Line().opacity(0.72)
        }.accessibilityElement(children:.contain)
    }
    private func choice(_ title:String,group:String,selected:Bool,icon:String?=nil,
                        action:@escaping ()->Void)->some View {
        Button {
            withAnimation(WorkspaceMotion.selection(reduced)) { action() }
        } label: {
            HStack(spacing:6) {
                if let icon {
                    Image(systemName:icon).font(.system(size:14))
                }
                Text(title)
            }.padding(.horizontal,11).frame(minWidth:44,minHeight:32)
                .background {
                    if selected {
                        Capsule().fill(.white.opacity(0.15))
                            .matchedGeometryEffect(id:group,in:choices)
                    }
                }
        }
        .buttonStyle(ToolChoiceStyle(selected:selected))
        .accessibilityLabel(title)
        .accessibilityIdentifier("setting."+group+"."+title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
    private func filter(_ title:String,_ values:[String],_ selection:Binding<String?>)->some View {
        row(title) {
            ForEach(["自动"]+values,id:\.self) { value in
                choice(value,group:title,selected:(selection.wrappedValue ?? "自动")==value) {
                    selection.wrappedValue=value=="自动" ? nil : value
                }
            }
        }
    }
    private func save() {
        guard valid,!saving else { return }
        options.limit=Int(target)
        saving=true
        Task {
            defer { saving=false }
            do {
                try await ws.save(options)
                if ws.tool == .settings { ws.tool=nil }
                ws.notify("已保存搜索设置")
            } catch { self.error=message(error) }
        }
    }
}

private struct ToolChoiceStyle:ButtonStyle {
    let selected:Bool
    func makeBody(configuration:Configuration)->some View {
        ChoiceFace(label:configuration.label,selected:selected,pressed:configuration.isPressed)
    }
    private struct ChoiceFace:View {
        let label:ButtonStyleConfiguration.Label
        let selected:Bool
        let pressed:Bool
        @State private var hover=false
        var body:some View {
            label.font(.system(size:13.5,weight:selected ? .medium : .regular))
                .lineLimit(1).fixedSize()
                .foregroundStyle(.white.opacity(selected || hover ? 1 : 0.88))
                .background(.white.opacity(pressed ? 0.17 : hover ? 0.065 : 0),in:Capsule())
                .contentShape(Capsule())
                .onHover { hover=$0 }
        }
    }
}
