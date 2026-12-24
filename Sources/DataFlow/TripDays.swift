import SwiftUI

/// Shared by the editor and the read-only proposal. A tab in the proposal
/// changes only which revision is being inspected.
struct TripDayTabs:View {
    let days:[SavedPlan]
    let index:Int
    let select:(Int)->Void

    var body:some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing:5) {
                    ForEach(days.indices,id:\.self) { i in
                        let day=days[i]
                        Button { select(i) } label:{
                            HStack(spacing:8) {
                                Text("第 \(i+1) 天").font(.system(size:14,weight:.medium))
                                Text(day.settings.day,format:.dateTime.month().day())
                                    .monospacedDigit().font(.system(size:13))
                                    .foregroundStyle(index==i ? Color.clockInk : Color.quiet)
                            }.padding(.horizontal,13).frame(height:32).contentShape(Capsule())
                                .background(.white.opacity(index==i ? 0.125 : 0),in:Capsule())
                        }.buttonStyle(.plain).foregroundStyle(i==index ? Color.white : Color.disclosureInk)
                            .help(day.titleForDay(i)).accessibilityIdentifier("trip.day.\(i+1)")
                            .accessibilityAddTraits(index==i ? .isSelected : [])
                            .id(i)
                    }
                }
            }.scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize,axes:.horizontal)
                .onAppear { proxy.scrollTo(index) }
                .onChange(of:index) { proxy.scrollTo(index) }
        }.frame(height:34)
    }
}

struct TripDays:View {
    @ObservedObject var store:PlanLibrary
    let plan:SavedPlan
    let width:CGFloat
    @State private var editing=false
    @State private var draft=""
    @EnvironmentObject private var ws:Workspace

    var body:some View {
        let days=store.days
        let i=store.dayIndex
        let nightIndex=min(i,days.count-2)
        HStack(spacing:12) {
            TripDayTabs(days:days,index:i) { next in
                if days.indices.contains(next) { store.switchDay(days[next].id) }
            }.frame(maxWidth:min(CGFloat(days.count)*143,width*0.55))
            let label=DayLabel(plan.title).name
            if width>950,!label.isEmpty,label != store.trip?.title {
                Text(label).font(.system(size:14)).foregroundStyle(Color.readingInk).lineLimit(1)
            }
            Spacer(minLength:0)
            if let night=store.night(after:nightIndex) {
                Button {
                    draft=night.stay
                    editing=true
                } label:{
                    HStack(spacing:8) {
                        Image(systemName:"bed.double").foregroundStyle(Color.clockInk)
                        Text(night.stay.isEmpty ? "安排住宿" : (i==nightIndex ? "今晚 " : "昨晚 ")+night.stay)
                            .lineLimit(1).truncationMode(.middle)
                        Image(systemName:"chevron.down").font(.system(size:10))
                    }.font(.system(size:14)).frame(minHeight:32).contentShape(Rectangle())
                }.buttonStyle(.plain).help("第 \(nightIndex+1) 晚住宿与次日衔接")
                    .accessibilityIdentifier("trip.lodging").popover(isPresented:$editing) {
                        nightEditor(night,at:nightIndex)
                    }
            }
            IconButton("编辑行程顺序","list.number",dimension:30,size:15) {
                ws.combining=store.selection(existing:plan.id)
            }.accessibilityIdentifier("trip.arrange")
        }.disabled(store.pending)
    }

    private func nightEditor(_ night:Overnight,at i:Int)->some View {
        VStack(alignment:.leading,spacing:12) {
            Text("第 \(i+1) 晚住宿").font(.system(size:18,weight:.medium))
            Label("当天结束于"+night.from,systemImage:"moon").foregroundStyle(Color.readingInk)
            Label("次日从"+night.to+"出发",systemImage:"sunrise").foregroundStyle(Color.readingInk)
            TextField("酒店名称或住宿区域",text:$draft)
                .textFieldStyle(.roundedBorder).font(.system(size:15))
                .onChange(of:draft) { if draft.count>60 { draft=String(draft.prefix(60)) } }
            if !night.isUserSet && !night.inferred.isEmpty && draft==night.inferred {
                Text("按行程推测，可修改").foregroundStyle(Color.quiet)
            }
            if let note=store.days.first(where:{ $0.id==night.after })?.applied?.overnight {
                Text(note).lineSpacing(4).fixedSize(horizontal:false,vertical:true).foregroundStyle(Color.readingInk)
            }
            HStack {
                if night.isUserSet {
                    Button("恢复默认") { store.setNight(after:night.after,name:nil);editing=false }
                        .buttonStyle(.plain).foregroundStyle(Color.disclosureInk)
                }
                Spacer()
                Button("取消") { editing=false }.buttonStyle(CapsuleAction(subtle:true)).keyboardShortcut(.cancelAction)
                Button("保存") { store.setNight(after:night.after,name:draft);editing=false }
                    .buttonStyle(CapsuleAction(primary:true)).keyboardShortcut(.defaultAction)
            }
        }.font(.system(size:14)).frame(width:292,alignment:.leading).padding(18)
    }
}
