import SwiftUI

struct RecentPanel:View {
    @EnvironmentObject private var ws:Workspace
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var items:[Recent]=[]
    @State private var loading=true
    @State private var problem=""
    @State private var term=""
    @State private var remove:String?
    @State private var active:String?
    @State private var hovered:String?
    @FocusState private var focus:Bool
    private var filtered:[Recent] {
        let text=term.trimmingCharacters(in:.whitespacesAndNewlines)
        return text.isEmpty ? items : items.filter {
            $0.title.localizedCaseInsensitiveContains(text) || $0.query.localizedCaseInsensitiveContains(text)
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:0) {
            HStack(spacing:12) {
                Text("搜索记录").font(.system(size:21,weight:.medium))
                Spacer()
                HStack(spacing:8) {
                    Image(systemName:"magnifyingglass").font(.system(size:13)).foregroundStyle(Color.toolSupportingInk)
                    TextField("查找标题或问题",text:$term).textFieldStyle(.plain)
                        .focused($focus).accessibilityLabel("查找搜索记录")
                    if !term.isEmpty {
                        IconButton("清除","xmark.circle.fill",dimension:20,size:13) { term="" }
                    }
                }
                .padding(.horizontal,13).frame(width:230,height:34)
                .background(.black.opacity(0.21),in:Capsule())
                .overlay { Capsule().stroke(.white.opacity(focus ? 0.46 : 0.13),lineWidth:1) }
            }.padding(.horizontal,23).padding(.top,12).padding(.bottom,16)
            if loading {
                ProgressView().controlSize(.small).frame(maxWidth:.infinity,maxHeight:.infinity)
            } else if filtered.isEmpty {
                Hint(title:term.isEmpty ? "还没有搜索记录" : "没找到这条记录",symbol:"clock.arrow.circlepath")
                    .frame(maxWidth:.infinity,maxHeight:.infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing:3) {
                        ForEach(filtered) { row in
                            record(row)
                        }
                    }.padding(.horizontal,10).padding(.bottom,12)
                }.scrollIndicators(.automatic)
            }
            if !problem.isEmpty || ws.busy {
                Text(problem.isEmpty ? "搜索结束后可以切换记录" : problem)
                    .foregroundStyle(problem.isEmpty ? Color.toolSupportingInk : .orange)
                    .padding(.horizontal,24).padding(.vertical,12)
            }
        }
        .task {
            do { items=try await ws.api.list("recents") } catch { problem=message(error) }
            loading=false
        }
        .onChange(of:term) { remove=nil }
    }
    private func record(_ row:Recent)->some View {
        let current=row.id==ws.result?.id
        let over=hovered==row.id
        return HStack(spacing:8) {
            Button {
                guard active==nil else { return }
                active=row.id
                Task {
                    defer { active=nil }
                    do { try await ws.recall(row.id) } catch { problem=message(error) }
                }
            } label: {
                HStack(spacing:13) {
                    Image(systemName:current ? "checkmark.circle.fill" : row.analysis==true ? "text.magnifyingglass" : "clock")
                        .frame(width:19).font(.system(size:15))
                        .foregroundStyle(current ? Color.focusInk : Color.toolSupportingInk)
                    VStack(alignment:.leading,spacing:4) {
                        Text(row.title).font(.system(size:15,weight:.medium))
                        Text(row.query).font(.system(size:13)).foregroundStyle(Color.toolSupportingInk)
                    }.lineLimit(1).frame(maxWidth:.infinity,alignment:.leading)
                    if remove != row.id {
                        VStack(alignment:.trailing,spacing:4) {
                            Text(dateText(row.stamp)).font(.system(size:12.5))
                            Text("\(row.count) 篇").font(.system(size:12))
                        }.foregroundStyle(Color.toolSupportingInk).monospacedDigit().fixedSize()
                    }
                }.frame(height:63).contentShape(Rectangle())
            }.buttonStyle(.plain).help("打开当时的结果").disabled(remove != nil)
            if remove==row.id {
                Button("取消") { remove=nil }.buttonStyle(CapsuleAction(subtle:true))
                Button("删除记录",role:.destructive) {
                    active=row.id
                    Task {
                        defer { active=nil;remove=nil }
                        do { try await ws.forget(row.id);items.removeAll { $0.id==row.id } }
                        catch { problem=message(error) }
                    }
                }.buttonStyle(CapsuleAction()).help("保留已存规划和草稿")
            } else {
                HStack(spacing:2) {
                    IconButton("按当前设置重新搜索","arrow.clockwise",dimension:32,size:14) {
                        ws.focusSearch(row.query)
                        ws.start()
                    }
                    IconButton("删除这次搜索","trash",dimension:32,size:14) { remove=row.id }
                }.opacity(over || current ? 1 : 0.64)
            }
        }
        .padding(.leading,14).padding(.trailing,9)
        .background(.white.opacity(over ? 0.11 : current ? 0.08 : 0),in:RoundedRectangle(cornerRadius:14))
        .contentShape(Rectangle())
        .onHover { value in hovered=value ? row.id : nil }
        .disabled(ws.busy || active != nil)
        .animation(WorkspaceMotion.selection(reduced),value:remove)
    }
}
