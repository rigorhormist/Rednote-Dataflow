import SwiftUI

/// Explicitly export visible fields only. A cached Note can also contain a signed
/// URL and comments which never belong on the clipboard.
extension SearchResult {
    func analysisText(checked:Set<String>) -> String {
        guard let first=windows.first else { return "" }
        let references=citations
        let numbers=Dictionary(uniqueKeysWithValues:references.enumerated().map { ($0.element,$0.offset+1) })
        let hasMap=windows.contains { $0.kind=="map" }
        var lines=[first.title]
        for (i,part) in windows.enumerated() {
            if i>0 { lines.append("\n"+part.title) }
            if !part.summary.isEmpty { lines.append(part.summary) }
            if i==0,windows.count>1 { lines.append("\n"+part.heading(at:0,hasMap:hasMap)) }
            for (j,row) in part.rows.enumerated() {
                let state=part.kind=="checklist" ? (checked.contains("\(i)/\(j)") ? "[✓] " : "[ ] ") : ""
                let label=[row.value ?? row.date,row.label].compactMap { $0 }.joined(separator:"  ")
                let refs=row.sources.compactMap { numbers[$0].map { "[\($0)]" } }.joined()
                lines.append(state+label+" "+refs)
                if let cells=row.cells,let headings=part.columns {
                    lines.append(contentsOf:zip(headings,cells).map { "  "+$0+"  "+$1 })
                } else if !row.explanation.isEmpty { lines.append("  "+row.explanation) }
            }
            func names(_ stops:[Int],separator:String) -> String {
                stops.compactMap { part.rows.indices.contains($0-1) ? part.rows[$0-1].label : nil }.joined(separator:separator)
            }
            for route in part.routes ?? [] { lines.append(route.label+"  "+names(route.stops,separator:" → ")) }
            for area in part.areas ?? [] {
                let distance=area.radius.map { "  半径 \($0) 米" } ?? ""
                lines.append(area.label+"  "+names(area.stops,separator:"、")+distance)
            }
        }
        if !references.isEmpty {
            lines.append("\n来源笔记")
            for (i,id) in references.enumerated() {
                if let note=items.first(where:{ $0.id==id }) { lines.append("[\(i+1)] \(note.title)  \(note.author.name)") }
            }
        }
        return lines.joined(separator:"\n")
    }
}

/// The bar belongs to the result column. It never crosses a map or analysis.
struct ResultDock:View {
    let notes:[Note]
    @EnvironmentObject private var ws:Workspace
    @Environment(\.accessibilityReduceTransparency) private var solid
    @FocusState private var finding:Bool
    private var filtered:Bool { ws.filter != NoteFilter() }
    private var ids:Set<String> { Set(notes.map(\.id)) }
    private var activeGroup:String? {
        var labels=[ws.filter.group]
        if !ws.filter.text.isEmpty { labels.append("「\(ws.filter.text)」") }
        if ws.filter.kind != "全部" { labels.append(ws.filter.kind) }
        if ws.filter.order != "搜索顺序" { labels.append(ws.filter.order) }
        let result=labels.compactMap { $0 }.joined(separator:"，")
        return result.isEmpty ? nil : result
    }

    var body:some View {
        HStack(spacing:3) {
            switch ws.resultMode {
            case .browse: actions
            case .find: find
            case .select(let selected): selection(selected)
            }
        }
        .font(.system(size:13.5,weight:.regular))
        .lineLimit(1)
        .padding(.horizontal,10).frame(height:49)
        .background(Color.dockGround.opacity(solid ? 1 : 0.70),in:Capsule())
        .modifier(FloatingSurface(overArtwork:true))
        .shadow(color:.black.opacity(0.31),radius:12,y:5)
        .padding(.horizontal,6)
        .accessibilityElement(children:.contain)
        .accessibilityLabel("笔记操作")
        .onChange(of:ws.findVersion) { finding=true }
        .onChange(of:ws.detail?.id) { if ws.detail==nil && ws.resultMode == .find { finding=true } }
    }
    private var rule:some View {
        Rectangle().fill(Color.white.opacity(0.22)).frame(width:1,height:17).padding(.horizontal,5)
    }
    @ViewBuilder private var actions:some View {
        if ws.insight != nil,ws.collapsed {
            IconButton("显示分析","text.alignleft",dimension:34) { ws.collapsed=false }
        }
        if ws.result?.canExtend==true {
            ViewThatFits(in:.horizontal) {
                analysisActions.fixedSize()
                analysisActions.labelStyle(.iconOnly).fixedSize()
            }
            rule
        }
        if !ws.notes.isEmpty {
            IconButton("在结果中查找  ⌘F","magnifyingglass",dimension:34) { ws.findInResults() }
            Menu {
                if let activeGroup {
                    Text(activeGroup)
                    Button("清除筛选") { ws.filter=NoteFilter() }
                    Divider()
                }
                Picker("排序",selection:$ws.filter.order) {
                    ForEach(NoteFilter.orders,id:\.self) { Text($0).tag($0) }
                }.pickerStyle(.inline)
                Divider()
                Picker("类型",selection:$ws.filter.kind) {
                    ForEach(NoteFilter.kinds,id:\.self) { Text($0).tag($0) }
                }.pickerStyle(.inline)
                if let group=ws.filter.group { Button("退出「\(group)」") { ws.filter.resetGroup() } }
            } label: {
                symbol(filtered ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease")
                    .foregroundStyle(filtered ? Color.focusInk : .white)
            }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel("筛选结果").help(activeGroup ?? "筛选结果")
            IconButton("选择笔记","checkmark.circle",dimension:34,size:16) { ws.resultMode = .select([]) }
                .disabled(notes.isEmpty)
        }
        Menu {
            if let result=ws.result,!result.windows.isEmpty {
                Button { copy(result.analysisText(checked:ws.checked),notice:"已复制分析和来源") } label: {
                    Label("复制分析",systemImage:"doc.on.doc")
                }
            }
            Button { ws.panel = .range } label: { Label("本次检索",systemImage:"info.circle") }
            Button { ws.showTool(.settings) } label: { Label("搜索设置",systemImage:"slider.horizontal.3") }
        } label: {
            symbol("ellipsis").overlay(alignment:.topTrailing) {
                if ws.result?.partial==true || ws.result?.analysisIssue==true {
                    Circle().fill(.orange).frame(width:6,height:6).padding(4)
                }
            }
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help(ws.result?.partial==true ? "部分检索未完成，查看本次检索" : "更多操作").accessibilityLabel("更多操作")
    }
    private var analysisActions:some View {
        HStack(spacing:3) {
            if !ws.notes.isEmpty {
                Button { ws.start(analysis:true) } label: { Label("深入分析",systemImage:"text.magnifyingglass") }
                    .help("深入分析本次入选的全部笔记，保留原记录")
            }
            Button { ws.start(more:true) } label: { Label("继续找",systemImage:"plus") }
                .help("继续找，沿用本次条件搜索并去重")
        }.buttonStyle(DockButton())
    }
    private func symbol(_ name:String) -> some View {
        Image(systemName:name).font(.system(size:16)).frame(width:31,height:34).contentShape(Circle())
    }
    @ViewBuilder private var find:some View {
        Image(systemName:"magnifyingglass").padding(.leading,10).foregroundStyle(Color.quiet)
        TextField("查找标题或作者",text:$ws.filter.text)
            .textFieldStyle(.plain).frame(minWidth:80,idealWidth:210,maxWidth:210).padding(.horizontal,6)
            .focused($finding).onAppear { finding=true }
            .onSubmit { ws.resultMode = .browse }
            .onExitCommand { ws.back() }
            .accessibilityLabel("在结果中查找标题或作者")
        Text("\(notes.count) 篇").monospacedDigit().foregroundStyle(Color.quiet).fixedSize()
        IconButton("退出查找","xmark.circle.fill",dimension:30,size:14) { ws.back() }
        rule
        Button("完成") { ws.resultMode = .browse }.buttonStyle(DockButton()).help("保留查找条件")
    }
    @ViewBuilder private func selection(_ selected:Set<String>) -> some View {
        let all=ids==selected && !selected.isEmpty
        Text("已选 \(selected.count) 篇").monospacedDigit().padding(.leading,9).fixedSize()
        Button(all ? "取消全选" : "全选") { ws.resultMode = .select(all ? [] : ids) }
            .buttonStyle(DockButton()).help(all ? "取消全选" : "选择筛选后的全部笔记")
        rule
        ViewThatFits(in:.horizontal) {
            selectionActions(selected).fixedSize()
            selectionActions(selected).labelStyle(.iconOnly).fixedSize()
        }
    }
    private func selectionActions(_ selected:Set<String>) -> some View {
        HStack(spacing:3) {
            Button {
                let titles=notes.filter { selected.contains($0.id) }.map(\.title)
                copy(titles.joined(separator:"\n"),notice:"已复制 \(titles.count) 个标题")
            } label: { Label("复制标题",systemImage:"doc.on.doc") }
            .help("复制所选笔记的标题").disabled(selected.isEmpty)
            Button { ws.resultMode = .browse } label: { Label("取消选择",systemImage:"xmark") }
                .help("取消选择  Esc")
        }.buttonStyle(DockButton())
    }
    private func copy(_ text:String,notice:String) {
        let board=NSPasteboard.general
        board.clearContents()
        ws.notify(board.setString(text,forType:.string) ? notice : "无法复制，请重试。")
    }
}

private struct DockButton:ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @State private var hover=false
    func makeBody(configuration:Configuration) -> some View {
        configuration.label.fixedSize()
            .padding(.horizontal,10).frame(height:33)
            .foregroundStyle(.white.opacity(enabled ? 0.96 : 0.46))
            .background(.white.opacity(configuration.isPressed ? 0.21 : hover && enabled ? 0.12 : 0),in:Capsule())
            .contentShape(Capsule()).onHover { hover=$0 }
    }
}
