import SwiftUI
import MapKit

struct CalendarAnchor:PreferenceKey {
    static let defaultValue:Anchor<CGRect>?=nil
    static func reduce(value:inout Anchor<CGRect>?,nextValue:()->Anchor<CGRect>?) {
        value=nextValue() ?? value
    }
}

/// All selections are civil days. Keep the local noon through month changes
/// so a short or long daylight-saving day cannot skip a date.
struct TripMonth {
    static var calendar:Calendar {
        var cal=Calendar(identifier:.gregorian)
        cal.locale=Locale(identifier:"zh_CN")
        cal.firstWeekday=2
        return cal
    }
    let first:Date
    let days:[Date]
    let title:String

    init(containing value:Date) {
        let cal=Self.calendar
        let month=cal.dateInterval(of:.month,for:value)?.start ?? value
        first=cal.date(bySettingHour:12,minute:0,second:0,of:month) ?? month
        let start=first
        let lead=(cal.component(.weekday,from:start)-cal.firstWeekday+7)%7
        let count=cal.range(of:.day,in:.month,for:start)?.count ?? 31
        let cells=((lead+count+6)/7)*7
        days=(0..<cells).compactMap { cal.date(byAdding:.day,value:$0-lead,to:start) }
        title="\(cal.component(.year,from:start))年\(cal.component(.month,from:start))月"
    }
    func includes(_ date:Date)->Bool { Self.calendar.isDate(date,equalTo:first,toGranularity:.month) }
    func change(_ amount:Int)->Date {
        Self.calendar.date(byAdding:.month,value:amount,to:first) ?? first
    }
}

struct PlanningCalendarOverlay:View {
    @ObservedObject var store:PlanLibrary
    @ObservedObject var scene:MapScene
    let plan:SavedPlan
    let anchor:Anchor<CGRect>
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var shown=false
    private var place:MKMapItem? {
        let stops=scene.itinerary?.stops ?? []
        let marked=stops.first { scene.info.rows[$0-1].sunset==true }
        return (marked ?? stops.first).flatMap { scene.places[$0] }
    }
    private func hide() { store.layout.showingCalendar=false }
    var body:some View {
        GeometryReader { box in
            let date=box[anchor]
            let x=max(5,min(box.size.width-321,date.midX-158))
            ZStack(alignment:.topLeading) {
                Rectangle().fill(Color.black.opacity(0.07))
                    .contentShape(Rectangle()).onTapGesture { hide() }.accessibilityHidden(true)
                MonthPanel(selection:plan.settings.day,place:place,choose:{ day in
                    hide()
                    if !TripMonth.calendar.isDate(day,inSameDayAs:plan.settings.day) {
                        store.edit { $0.settings.day=day }
                    }
                },close:hide)
                .glassEffect(.regular.tint(.black.opacity(0.15)),in:.rect(cornerRadius:27))
                .shadow(color:.black.opacity(0.25),radius:18,y:8)
                .scaleEffect(shown || reduced ? 1 : 0.90,anchor:.top)
                .offset(x:x,y:date.maxY+9)
                .onAppear { withAnimation(reduced ? nil : .smooth(duration:0.22)) { shown=true } }
            }
        }
    }
}

struct MonthPanel:View {
    let selection:Date
    let place:MKMapItem?
    let choose:(Date)->Void
    let close:()->Void
    @State private var cursor:Date
    @State private var hover:Date?
    @FocusState private var focused:Bool
    @Environment(\.accessibilityReduceMotion) private var reduced
    private let calendar=TripMonth.calendar
    private let weekdays=["一","二","三","四","五","六","日"]

    init(selection:Date,place:MKMapItem?,choose:@escaping(Date)->Void,close:@escaping()->Void) {
        self.selection=selection
        self.place=place
        self.choose=choose
        self.close=close
        _cursor=State(initialValue:selection)
    }
    private func move(_ amount:Int,unit:Calendar.Component) {
        if let next=calendar.date(byAdding:unit,value:amount,to:cursor) {
            hover=nil
            cursor=next
        }
    }

    var body:some View {
        let month=TripMonth(containing:cursor)
        VStack(spacing:11) {
            HStack(spacing:4) {
                Text(month.title).font(.system(size:18,weight:.medium))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                IconButton("上个月","chevron.left",dimension:30,size:12) { move(-1,unit:.month) }
                Button("今天") { choose(Date()) }
                    .buttonStyle(.plain).font(.system(size:13.5))
                    .foregroundStyle(Color.focusInk).frame(minHeight:30)
                IconButton("下个月","chevron.right",dimension:30,size:12) { move(1,unit:.month) }
            }.padding(.horizontal,3)
            HStack(spacing:0) {
                ForEach(weekdays,id:\.self) { value in
                    Text(value).font(.system(size:12.5,weight:.medium)).foregroundStyle(Color.disclosureInk)
                        .frame(width:40,height:18)
                }
            }.accessibilityHidden(true)
            Grid(horizontalSpacing:0,verticalSpacing:3) {
                ForEach(0..<(month.days.count/7),id:\.self) { week in
                    GridRow {
                        ForEach(0..<7,id:\.self) { weekday in
                            dayCell(month.days[7*week+weekday],month:month)
                        }
                    }
                }
            }.id(month.first)
                .transition(.opacity)
                .animation(reduced ? nil : .easeOut(duration:0.13),value:month.first)
            if let place {
                let sky=TripClock.daylight(day:hover ?? cursor,location:place.location.coordinate,
                                          zone:place.timeZone ?? .current)
                if let rise=sky?.sunrise,let set=sky?.sunset {
                    Line()
                    HStack(spacing:18) {
                        Label("日出 "+TripClock.label(rise),systemImage:"sunrise.fill")
                        Label("日落 "+TripClock.label(set),systemImage:"sunset.fill")
                    }.font(.system(size:13,weight:.medium)).monospacedDigit().foregroundStyle(Color(rgb:0xffd6a2))
                        .help((place.name ?? "")+" 当地预计时刻")
                        .accessibilityLabel((place.name ?? "")+"预计日出 "+TripClock.label(rise)+"，预计日落 "+TripClock.label(set))
                        .padding(.bottom,3)
                        .background {
                            LinearGradient(colors:[.clear,.black.opacity(0.30),.black.opacity(0.33)],
                                           startPoint:.top,endPoint:.bottom)
                                .frame(width:316,height:53,alignment:.bottom)
                                .clipShape(UnevenRoundedRectangle(bottomLeadingRadius:27,bottomTrailingRadius:27))
                                .offset(y:1)
                        }
                }
            }
        }.frame(width:280).padding(18)
            .contentShape(Rectangle()).onTapGesture { }
            .focusable().focusEffectDisabled().focused($focused)
            .onAppear { focused=true }
            .onMoveCommand { direction in
                let steps:Int=switch direction {
                case .left: -1
                case .right: 1
                case .up: -7
                case .down: 7
                @unknown default: 0
                }
                move(steps,unit:.day)
            }
            .onKeyPress(.return) { choose(cursor);return .handled }
            .onExitCommand { close() }
            .accessibilityElement(children:.contain)
            .accessibilityLabel("选择出行日期")
    }

    private func dayCell(_ date:Date,month:TripMonth)->some View {
        let selected=calendar.isDate(date,inSameDayAs:selection)
        let today=calendar.isDateInToday(date)
        let current=calendar.isDate(date,inSameDayAs:cursor)
        let over=hover==date
        return Button { choose(date) } label: {
            Text(String(calendar.component(.day,from:date)))
                .font(.system(size:14.5,weight:selected ? .semibold : .regular))
                .monospacedDigit()
                .foregroundStyle(selected ? Color.graphite : today ? Color.focusInk :
                                 month.includes(date) ? Color.white : Color.quiet)
                .frame(width:33,height:33)
                .background {
                    Circle().fill(selected ? Color.focusInk : .white.opacity(over ? 0.14 : 0))
                    if current && !selected { Circle().strokeBorder(.white.opacity(0.62),lineWidth:1) }
                    if today && !selected { Circle().fill(Color.focusInk).frame(width:3,height:3).offset(y:13) }
                }
                .frame(width:40,height:34).contentShape(Rectangle())
        }.buttonStyle(.plain)
            .onHover { inside in
                if inside { hover=date } else if hover==date { hover=nil }
            }
            .accessibilityLabel(TripClock.isoDate(date)+(today ? " 今天" : ""))
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
