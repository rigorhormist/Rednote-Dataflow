import SwiftUI

/// One shared scroll surface, with no per-stop limit or disclosure.
struct StopChoices:View {
    @ObservedObject var store:PlanLibrary
    let plan:SavedPlan
    let width:CGFloat
    let height:CGFloat
    let query:String
    private var visible:[Int] {
        plan.stops.indices.filter { index in
            let stop=plan.stops[index]
            return query.isEmpty || stop.label.localizedCaseInsensitiveContains(query) ||
                (stop.details ?? []).contains { $0.label.localizedCaseInsensitiveContains(query) }
        }
    }
    private var count:Int { max(1,min(plan.stops.count,4,Int(width/196))) }
    var body:some View {
        ScrollView {
            if visible.isEmpty {
                Text("没有匹配的地点").font(.system(size:14)).foregroundStyle(Color.quiet)
                    .frame(maxWidth:.infinity,minHeight:72)
            } else {
                Grid(alignment:.topLeading,horizontalSpacing:0,verticalSpacing:15) {
                    ForEach(Array(stride(from:0,to:visible.count,by:count)),id:\.self) { start in
                        GridRow(alignment:.top) {
                            ForEach(0..<count,id:\.self) { column in
                                Group {
                                    if start+column<visible.count {
                                        let index=visible[start+column]
                                        StopGroup(store:store,plan:plan,index:index,query:query)
                                            .id(index)
                                    } else { Color.clear.frame(height:1) }
                                }
                                .padding(.horizontal,width>1050 ? 17 : 11)
                                .frame(width:width/CGFloat(count),alignment:.leading)
                                .overlay(alignment:.leading) {
                                    if column>0 && start+column<visible.count { Line(vertical:true) }
                                }
                            }
                        }
                        if start+count<visible.count { Line().gridCellUnsizedAxes(.horizontal) }
                    }
                }.padding(.vertical,13)
            }
        }.scrollBounceBehavior(.basedOnSize)
            .frame(height:height)
    }
}

private struct StopGroup:View {
    @ObservedObject var store:PlanLibrary
    let plan:SavedPlan
    let index:Int
    let query:String
    @State private var adding=false
    @State private var addition=""
    private var row:Insight.Row { plan.stops[index] }
    private var entries:[Insight.DetailStop] { row.details ?? [] }
    private var matches:[Insight.DetailStop] {
        guard !query.isEmpty,!row.label.localizedCaseInsensitiveContains(query) else { return entries }
        return entries.filter { $0.label.localizedCaseInsensitiveContains(query) }
    }
    private var enabled:Bool { !plan.skipped.contains(index) }
    private var removable:Bool {
        var next=plan
        next.setStop(index,active:!enabled)
        return next.isValid
    }
    private var validName:Bool {
        let name=addition.trimmingCharacters(in:.whitespacesAndNewlines)
        return !name.isEmpty && name.count<=30 && !entries.contains(where:{ $0.label==name })
    }
    private func add() {
        guard validName else { return }
        store.edit { $0.addDetail(addition,at:index) }
        addition=""
        adding=false
    }
    private func check(_ title:String,on:Bool,action:@escaping ()->Void)->some View {
        Button(action:action) {
            HStack(spacing:9) {
                Image(systemName:on ? "checkmark.square.fill" : "square")
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(on ? Color.white : Color.quiet,Color(rgb:0x3889de))
                    .font(.system(size:16))
                Text(title).font(.system(size:14)).lineLimit(2).multilineTextAlignment(.leading)
                    .foregroundStyle(on ? Color.white.opacity(0.95) : Color.quiet)
                Spacer(minLength:0)
            }.frame(minHeight:26).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(title).accessibilityValue(on ? "已选" : "未选")
            .accessibilityAddTraits(on ? .isSelected : []).help(title)
    }
    var body:some View {
        VStack(alignment:.leading,spacing:5) {
            HStack(spacing:7) {
                Button { store.edit { $0.setStop(index,active:!enabled) } } label: {
                    HStack(spacing:8) {
                        Image(systemName:enabled ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(enabled ? Color.focusInk : Color.quiet).font(.system(size:16))
                        Text(row.label).font(.system(size:16,weight:.medium))
                            .foregroundStyle(enabled ? Color.focusInk : Color.quiet)
                            .strikethrough(!enabled).lineLimit(1)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(!removable || store.pending)
                    .help(removable ? (enabled ? "跳过" : "恢复")+row.label : "至少保留相邻的两站")
                    .accessibilityLabel(row.label).accessibilityValue(enabled ? "保留" : "跳过")
                Spacer(minLength:0)
                if !entries.isEmpty {
                    Text("\(plan.selected(index).count)/\(entries.count)").font(.system(size:12.5)).monospacedDigit()
                        .foregroundStyle(Color.quiet).fixedSize()
                        .accessibilityLabel("已选 \(plan.selected(index).count) 处，共 \(entries.count) 处")
                }
                IconButton("给"+row.label+"添加地点","plus",dimension:26,size:13) { adding=true }
                    .disabled(!enabled || store.pending || entries.count>=48)
                    .popover(isPresented:$adding) {
                        VStack(alignment:.leading,spacing:13) {
                            Text("添加到"+row.label).font(.system(size:15,weight:.medium))
                            HStack {
                                TextField("地点名称",text:$addition).textFieldStyle(.roundedBorder).onSubmit { add() }
                                Button("添加") { add() }.disabled(!validName).keyboardShortcut(.defaultAction)
                            }
                        }.padding(16).frame(width:268)
                    }
            }.frame(height:30)
            if entries.isEmpty {
                if let tip=row.suggestions.first {
                    Text(tip.text).font(.system(size:13)).lineSpacing(4)
                        .foregroundStyle(Color.readingInk).fixedSize(horizontal:false,vertical:true)
                }
                Button("补充地点") { adding=true }.buttonStyle(.plain).font(.system(size:13))
                    .foregroundStyle(Color.focusInk).disabled(!enabled || store.pending)
            }
            ForEach(matches) { point in
                let checked = !((plan.unchecked[index] ?? []).contains(point.label))
                HStack(spacing:7) {
                    check(point.label,on:checked) { store.edit { $0.choose(point,at:index,on:!checked) } }
                    Text("\(point.minutes) 分钟").font(.system(size:12)).monospacedDigit()
                        .foregroundStyle(Color.quiet).fixedSize().help("建议停留时间")
                    if point.sources.isEmpty {
                        IconButton("移除"+point.label,"minus.circle",dimension:21,size:13) {
                            store.edit { $0.removeDetail(point,at:index) }
                        }
                    }
                }.disabled(!enabled || store.pending).opacity(enabled ? 1 : 0.45)
            }
        }
    }
}
