import SwiftUI

/// Selection, order and dates stay local to the sheet until the user commits.
struct TripPicker:View {
    @ObservedObject var store:PlanLibrary
    @State var choice:TripSelection
    let done:()->Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var calendar=false
    @State private var error:String?

    var body:some View {
        let selected=choice.days
        let options=selected+choice.options.filter { !choice.chosen.contains($0.id) }
        VStack(alignment:.leading,spacing:16) {
            HStack {
                Text("合并行程").font(.system(size:24,weight:.medium)).accessibilityAddTraits(.isHeader)
                Spacer()
                Button { calendar.toggle() } label:{
                    HStack(spacing:8) {
                        Image(systemName:"calendar")
                        Text(choice.first,format:.dateTime.month().day())
                        Text("出发").foregroundStyle(Color.readingInk)
                        Image(systemName:"chevron.down").font(.system(size:10))
                    }.padding(.horizontal,15).frame(height:35).contentShape(Capsule())
                }.buttonStyle(.plain).glassEffect(.regular.interactive(),in:.capsule)
                    .accessibilityLabel("出发日期").popover(isPresented:$calendar) {
                        MonthPanel(selection:choice.first,place:nil,choose:{ choice.first=$0;choice.pickedDate=true;calendar=false },
                                   close:{ calendar=false })
                    }
            }
            TextField("规划名称",text:$choice.title)
                .textFieldStyle(.plain).font(.system(size:17,weight:.medium))
                .padding(.horizontal,14).frame(height:41)
                .background(.white.opacity(0.075),in:RoundedRectangle(cornerRadius:12))
                .accessibilityLabel("规划名称")
                .onChange(of:choice.title) { if choice.title.count>28 { choice.title=String(choice.title.prefix(28)) } }
            ScrollView {
                LazyVStack(alignment:.leading,spacing:0) {
                    ForEach(options) { day in
                        let index=choice.chosen.firstIndex(of:day.id)
                        if day.id==options.dropFirst(selected.count).first?.id {
                            Text("可选行程").font(.system(size:13,weight:.medium)).foregroundStyle(Color.quiet)
                                .padding(.top,selected.isEmpty ? 2 : 12).padding(.bottom,3)
                        }
                        row(day,index:index)
                        Line()
                    }
                }.padding(.trailing,8)
            }.scrollBounceBehavior(.basedOnSize)
                .animation(WorkspaceMotion.selection(reduced),value:choice.chosen)
            HStack(spacing:12) {
                if let notice=error ?? store.mergeProblem(choice) {
                    Text(notice).font(.system(size:13)).foregroundStyle(error==nil ? Color.quiet : Color.timeInk)
                } else {
                    Label("\(selected.count) 天，按顺序连续安排",systemImage:"calendar")
                        .font(.system(size:13)).foregroundStyle(Color.clockInk)
                }
                Spacer()
                Button("取消") { dismiss() }.buttonStyle(CapsuleAction(subtle:true)).keyboardShortcut(.cancelAction)
                Button("保存规划") {
                    if store.combine(choice) {
                        dismiss()
                        done()
                    } else { error=store.storageError ?? "未能保存，请检查行程。" }
                }.buttonStyle(CapsuleAction(primary:true,height:36)).fixedSize()
                    .disabled(store.mergeProblem(choice) != nil || store.pending)
                    .keyboardShortcut(.defaultAction).accessibilityIdentifier("trip.commit")
            }
        }.padding(25).frame(width:610,height:488).background(Color.dockGround)
            .environment(\.locale,Locale(identifier:"zh_CN"))
            .onChange(of:choice.chosen) { error=nil }
    }

    private func row(_ day:SavedPlan,index:Int?)->some View {
        HStack(spacing:10) {
            Button { choice.toggle(day) } label:{
                HStack(spacing:13) {
                    Image(systemName:index==nil ? "circle" : "checkmark.circle.fill")
                        .font(.system(size:19)).foregroundStyle(index==nil ? Color.quiet : Color.focusInk)
                    if let index {
                        VStack(alignment:.leading,spacing:4) {
                            Text("第 \(index+1) 天").font(.system(size:14,weight:.medium))
                            if let date=TripMonth.calendar.date(byAdding:.day,value:index,to:choice.first) {
                                Text(date,format:.dateTime.month().day()).font(.system(size:12))
                            }
                        }.foregroundStyle(Color.clockInk).frame(width:74,alignment:.leading)
                    }
                    VStack(alignment:.leading,spacing:5) {
                        Text(index.map { day.titleForDay($0) } ?? day.title)
                            .font(.system(size:16,weight:.medium)).lineLimit(1)
                        if let start=day.active.first,let end=day.active.last {
                            HStack(spacing:7) {
                                Text(day.stops[start].label)
                                Image(systemName:"chevron.right").font(.system(size:10))
                                Text(day.stops[end].label)
                                Text("\(day.active.count) 站").foregroundStyle(Color.quiet)
                            }.lineLimit(1).font(.system(size:13)).foregroundStyle(Color.readingInk)
                        }
                    }
                    Spacer(minLength:0)
                }.frame(minHeight:index==nil ? 54 : 61).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityValue(index==nil ? "未选择" : "已选择")
            if let index {
                IconButton("提前一天","chevron.up",dimension:30,size:13) { choice.move(index,-1) }
                    .disabled(index==0)
                IconButton("推迟一天","chevron.down",dimension:30,size:13) { choice.move(index,1) }
                    .disabled(index+1==choice.chosen.count)
            }
        }
    }
}
