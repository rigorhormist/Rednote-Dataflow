import SwiftUI

/// Both states are the same bottom-anchored surface. Results expand it without
/// committing the revision, and it can be folded away to compare the old times.
struct PlanReviewLayer:View {
    @ObservedObject var store:PlanLibrary
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.accessibilityReduceTransparency) private var opaque
    var body:some View {
        GeometryReader { box in
            if store.showing {
                let expanded=store.expanded
                let height:CGFloat=store.failure==nil ? 62 : 76
                let shape=UnevenRoundedRectangle(topLeadingRadius:expanded ? 0 : 22,
                                                 topTrailingRadius:expanded ? 0 : 22)
                VStack(spacing:0) {
                    ReviewBar(store:store).frame(height:height)
                    if let proposal=store.proposal,let plan=store.current,let scene=store.scene {
                        Line()
                        Group {
                            if store.reviewPages.isEmpty {
                                ReviewDocument(store:store,plan:plan,scene:scene,proposal:proposal)
                            } else {
                                TripReviewDocument(store:store)
                            }
                        }
                            .frame(height:max(0,box.size.height-height-1))
                            .accessibilityHidden(!expanded)
                    }
                }.frame(width:box.size.width,height:expanded ? box.size.height : height,alignment:.top)
                    .background(Color.dockGround.opacity(expanded || opaque ? 1 : 0.63))
                    .background(.regularMaterial)
                    .clipShape(shape)
                    .overlay { shape.strokeBorder(.white.opacity(expanded ? 0 : 0.16),lineWidth:0.8).allowsHitTesting(false) }
                    .shadow(color:.black.opacity(0.21),radius:18,y:-5)
                    .frame(maxHeight:.infinity,alignment:.bottom)
                    .transition(reduced ? .opacity : .move(edge:.bottom))
                    .animation(reduced ? nil : WorkspaceMotion.expand(false),value:expanded)
            }
        }.animation(WorkspaceMotion.expand(reduced),value:store.showing)
    }
}

private struct ReviewBar:View {
    @ObservedObject var store:PlanLibrary
    @State private var began=Date()
    var body:some View {
        Group {
            if let failure=store.failure {
                HStack(spacing:14) {
                    Image(systemName:"exclamationmark.circle").foregroundStyle(Color.timeInk)
                    Text(failure).font(.system(size:14)).lineLimit(3).help(failure)
                    Spacer()
                    Button("重试") { store.review() }.buttonStyle(CapsuleAction(selected:true)).fixedSize()
                    IconButton("关闭","xmark") { store.dismiss() }
                }
            } else {
                ZStack {
                    HStack {
                        if store.reviewing {
                            Text(began,style:.timer).monospacedDigit().foregroundStyle(Color.quiet)
                                .accessibilityLabel("已用时间")
                        } else if store.expanded {
                            Button("保留原安排") { store.dismiss() }.buttonStyle(CapsuleAction(subtle:true))
                        }
                        Spacer()
                        if store.reviewing {
                            Button { store.dismiss() } label:{
                                Label("停止",systemImage:"stop.fill")
                            }.buttonStyle(CapsuleAction(selected:true))
                        } else if store.expanded {
                            Button(store.reviewPages.isEmpty ? "应用" : "应用全程") { store.apply() }.buttonStyle(CapsuleAction(primary:true,height:36))
                                .accessibilityIdentifier("plan.apply").help("将建议写入本地规划")
                        } else {
                            IconButton("放弃建议","xmark") { store.dismiss() }
                        }
                    }
                    if store.reviewing {
                        HStack(spacing:12) {
                            ProgressView().controlSize(.small)
                            if let day=store.preparingDay {
                                Text("正在核对第 \(day) 天的路线")
                            } else {
                                Text(store.trip==nil ? "Codex 正在审查" : "Codex 正在审查全程")
                            }
                        }.accessibilityElement(children:.combine)
                    } else {
                        Button { store.togglePreview() } label: {
                            HStack(spacing:10) {
                                Image(systemName:store.expanded ? "chevron.down" : "chevron.up").font(.system(size:13))
                                Text(store.expanded ? "Codex 建议" : "审查完成，查看建议")
                            }.frame(height:46).contentShape(Rectangle())
                        }.buttonStyle(.plain).help(store.expanded ? "收起，查看原安排" : "查看审查建议")
                    }
                }.font(.system(size:16,weight:.medium))
            }
        }.padding(.horizontal,24)
            .onChange(of:store.reviewing) { _,running in if running { began=Date() } }
    }
}

private struct TripReviewDocument:View {
    @ObservedObject var store:PlanLibrary
    @State private var preview:Int?
    var body:some View {
        let pages=store.reviewPages
        let index=preview ?? store.dayIndex
        if pages.indices.contains(index) {
            let entry=pages[index]
            VStack(spacing:0) {
                TripDayTabs(days:pages.map(\.plan),index:index) { preview=$0 }
                    .frame(maxWidth:828).padding(.horizontal,32).padding(.top,15)
                ReviewDocument(store:store,plan:entry.plan,scene:entry.scene,proposal:entry.advice,
                               dayIndex:index).id(entry.id)
            }
        }
    }
}

struct NightAdvice:View {
    let title:String
    let text:String
    var body:some View {
        HStack(alignment:.firstTextBaseline,spacing:10) {
            Image(systemName:"bed.double").foregroundStyle(Color.clockInk)
            VStack(alignment:.leading,spacing:5) {
                Text(title).font(.system(size:14,weight:.medium)).foregroundStyle(Color.clockInk)
                Text(text).font(.system(size:14)).lineSpacing(4).foregroundStyle(Color.readingInk)
                    .fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
            }
        }
    }
}

private struct ReviewDocument:View {
    @ObservedObject var store:PlanLibrary
    let plan:SavedPlan
    @ObservedObject var scene:MapScene
    let proposal:PlanSuggestion
    var dayIndex:Int?
    var body:some View {
        let revised=TripSchedule(scene:scene,settings:plan.adjusted(for:proposal))
        let original=TripSchedule(scene:scene,settings:plan.adjusted())
        ScrollView {
            VStack(alignment:.leading,spacing:15) {
                HStack(alignment:.firstTextBaseline) {
                    Text(dayIndex.map { plan.titleForDay($0) } ?? plan.title).font(.system(size:25,weight:.medium))
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    Text(TripClock.isoDate(plan.settings.day)).font(.system(size:14)).foregroundStyle(Color.quiet)
                }
                HStack(spacing:16) {
                    if original.range != revised.range {
                        Text("原定 "+original.range).foregroundStyle(Color.quiet)
                        Image(systemName:"arrow.right").foregroundStyle(Color.quiet)
                    }
                    Text("建议 "+revised.range).foregroundStyle(Color.clockInk)
                }.monospacedDigit().font(.system(size:16))
                if !plan.preference.isEmpty {
                    Text("你的偏好　"+plan.preference).lineSpacing(4).font(.system(size:14))
                        .foregroundStyle(Color.readingInk).textSelection(.enabled)
                }
                Text(proposal.summary).font(.system(size:16)).lineSpacing(5).textSelection(.enabled)
                if let dayIndex {
                    if dayIndex>0,store.reviewPages.indices.contains(dayIndex-1),
                       let incoming=store.reviewPages[dayIndex-1].advice.overnight {
                        NightAdvice(title:"前一晚住宿与今天出发",text:incoming)
                    }
                    if let night=store.night(after:dayIndex),let advice=proposal.overnight,
                       store.reviewPages.indices.contains(dayIndex+1) {
                        let next=store.reviewPages[dayIndex+1]
                        let name=night.stay.isEmpty ? "住宿建议" : (night.isUserSet ? "住宿 " : "建议住 ")+night.stay
                        let origin=night.sameStop && night.stay==night.to ? "" : "从"+night.to
                        NightAdvice(title:name+"，次日 "+TripClock.label(next.advice.departure)+" "+origin+"出发",text:advice)
                        if let end=revised.end,let start=next.advice.departure {
                            let nextTimes=TripSchedule(scene:next.scene,settings:next.plan.adjusted(for:next.advice))
                            let gap=Overnight.interval(day:plan.settings.day,end:end,zone:revised.visits.last?.daylight?.zone,
                                                       nextDay:next.plan.settings.day,start:start,nextZone:nextTimes.visits.first?.daylight?.zone)
                            if gap<480 {
                                EventTag(symbol:"moon.zzz",label:gap<=0 ? "与次日行程重叠，请调整时间" :
                                    "距次日出发只剩 "+MapScene.duration(gap)+"，请留出转场和休息时间")
                            }
                        }
                    }
                }
                if let error=store.storageError { EventTag(symbol:"exclamationmark.circle",label:error) }
                if revised.reservedMinutes>0 {
                    EventTag(symbol:"clock.badge.questionmark",label:"未查到完整路线的部分已预留 "+MapScene.duration(revised.reservedMinutes),color:Color.disclosureInk)
                }
                ForEach(revised.warnings,id:\.self) { text in
                    EventTag(symbol:"clock.badge.exclamationmark",label:text)
                }
                Line().padding(.vertical,3)
                ScheduleTable(plan:plan,times:revised,suggestion:proposal,preview:true)
            }.frame(maxWidth:828,alignment:.leading)
                .padding(.horizontal,32).padding(.top,27).padding(.bottom,45)
                .frame(maxWidth:.infinity)
        }.scrollBounceBehavior(.basedOnSize)
    }
}

struct ScheduleTable:View {
    let plan:SavedPlan
    let times:TripSchedule
    let suggestion:PlanSuggestion
    var preview=false
    private func transfer(_ visit:TripSchedule.Visit,key:MapLeg,road:RoadSection)->String {
        var text=key.title+" "+MapScene.distance(road.distance)
        if let start=visit.travelStart {
            text=TripClock.label(start)+" – "+TripClock.label(start+road.minutes+visit.buffer)+"  "+text
        }
        if visit.buffer>0 { text+="，含上下车 \(visit.buffer) 分钟" }
        return text
    }
    var body:some View {
        VStack(alignment:.leading,spacing:0) {
            ForEach(times.visits) { visit in
                if plan.active.indices.contains(visit.id),suggestion.visits.indices.contains(visit.id) {
                    let base=plan.active[visit.id]
                    let item=suggestion.visits[visit.id]
                    HStack(alignment:.firstTextBaseline,spacing:preview ? 21 : 10) {
                        Text(visit.timeRange).monospacedDigit().foregroundStyle(Color.clockInk)
                            .font(.system(size:preview ? 15 : 13.5,weight:.medium))
                            .minimumScaleFactor(0.88)
                            .frame(width:preview ? 138 : 103,alignment:.leading)
                        VStack(alignment:.leading,spacing:7) {
                            HStack(alignment:.firstTextBaseline,spacing:7) {
                                Text(visit.name).font(.system(size:preview ? 18 : 16,weight:.medium))
                                    .foregroundStyle(preview ? Color.focusInk : .white)
                                    .fixedSize(horizontal:false,vertical:true)
                                Spacer(minLength:0)
                                if preview {
                                    let was=plan.duration(base)
                                    Text((was==item.stay ? "" : "\(was) → ")+"\(item.stay) 分钟")
                                        .font(.system(size:13)).monospacedDigit()
                                        .foregroundStyle(was==item.stay ? Color.quiet : Color.clockInk)
                                }
                            }
                            VisitSignals(visit:visit,locked:plan.settings.locks.contains(base))
                            Text(item.advice).font(.system(size:preview ? 15 : 14)).foregroundStyle(Color.readingInk)
                                .lineSpacing(4).fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
                            if visit.start != nil {
                                ForEach(plan.intervals(for:visit)) { part in
                                    HStack(alignment:.firstTextBaseline,spacing:9) {
                                        Text(part.range).monospacedDigit().foregroundStyle(Color.clockInk)
                                        Text(part.title).foregroundStyle(.white.opacity(0.91))
                                    }.font(.system(size:13)).fixedSize(horizontal:false,vertical:true)
                                }
                            } else if !plan.selected(base).isEmpty {
                                Text(plan.selected(base).map(\.label).joined(separator:"、"))
                                    .font(.system(size:13)).foregroundStyle(Color.quiet)
                            }
                            ForEach(visit.breaks) { PauseLine(segment:$0) }
                            if let key=visit.leg,let road=visit.road {
                                EventTag(symbol:key.symbol,label:transfer(visit,key:key,road:road),color:Color.transferInk)
                            }
                            if let part=visit.reserveInterval,let reserve=visit.reserve {
                                EventTag(symbol:"clock.badge.questionmark",label:part.range+"  "+part.title,color:Color.clockInk)
                                    .help(reserve.explanation)
                            }
                            ForEach(visit.afterTravel) { PauseLine(segment:$0) }
                        }.frame(maxWidth:.infinity,alignment:.leading)
                    }
                    if visit.leg != nil { Line().padding(.vertical,preview ? 18 : 14) }
                }
            }
        }
    }
}
