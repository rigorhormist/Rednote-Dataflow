import Foundation
import Combine

/// Saved itineraries are independent from the search history and the current
/// result. A candidate revision lives in memory until the user accepts it.
@MainActor
final class PlanLibrary:ObservableObject {
    enum Order:String,CaseIterable {
        case updated="最近修改",day="出行日期",name="行程名称"
    }
    struct Archive:Codable {
        var plans:[SavedPlan]=[]
        var selected:UUID?
        var trips:[PlanTrip]?
    }
    typealias Reviewer = @MainActor (String,[String:Any]) async throws -> PlanSuggestion
    typealias TripReviewer = @MainActor (String,[String:Any]) async throws -> [PlanSuggestion]
    typealias SceneFactory = @MainActor (Insight) -> MapScene
    @Published private(set) var archive=Archive()
    @Published private(set) var listing=true
    @Published var query=""
    @Published var order=Order.updated
    @Published var layout=PlanPresentation()
    @Published private(set) var scene:MapScene?
    @Published private(set) var previous:SavedPlan?
    @Published private(set) var reviewing=false
    @Published private(set) var proposal:PlanSuggestion?
    @Published private(set) var reviewPages=[TripReviewPage]()
    @Published private(set) var preparingDay:Int?
    @Published private(set) var expanded=false
    @Published private(set) var failure:String?
    @Published private(set) var storageError:String?
    private(set) var readOnly=false
    private var dayScenes=[UUID:MapScene]()
    private var previousDays:[SavedPlan]=[]
    private var job:String?
    private var task:Task<Void,Never>?
    private let file:URL?
    private let api:Service
    private let makeScene:SceneFactory?
    private let reviewer:Reviewer
    private let tripReviewer:TripReviewer
    private let stopRemote:Bool
    var current:SavedPlan? { archive.plans.first { $0.id==archive.selected } }
    var showing:Bool { reviewing || proposal != nil || failure != nil }
    var pending:Bool { reviewing || proposal != nil }

    var trip:PlanTrip? { current.flatMap { archive.trip($0.id) } }
    var days:[SavedPlan] { current.map { archive.members($0.id) } ?? [] }
    var dayIndex:Int { days.firstIndex(where:{ $0.id==archive.selected }) ?? 0 }

    /// Group rows have the identity of their first day. The original names
    /// and settings in the archive are never replaced by the list projection.
    var rows:[SavedPlan] {
        archive.plans.compactMap { plan in
            guard let group=archive.trip(plan.id) else { return plan }
            guard plan.id==group.days.first else { return nil }
            var row=plan
            row.title=group.title
            row.updated=archive.members(plan.id).map(\.updated).max() ?? plan.updated
            return row
        }
    }
    private func fields(_ plan:SavedPlan)->[String] {
        var values=[plan.title,plan.route.label]
        for i in plan.active {
            let stop=plan.stops[i]
            values+=[stop.label,stop.locality ?? ""]
            values+=plan.selected(i).map(\.label)
        }
        return values
    }
    private var terms:[String] { query.split(whereSeparator:\.isWhitespace).map(String.init) }
    var visiblePlans:[SavedPlan] {
        let words=terms
        let matches=rows.filter { row in
            if words.isEmpty { return true }
            var values=[row.title]+archive.members(row.id).flatMap(fields)
            if let trip=archive.trip(row.id) { values+=trip.nights.values }
            return words.allSatisfy { term in values.contains { $0.localizedStandardContains(term) } }
        }
        return matches.sorted { a,b in
            switch order {
            case .day: return a.settings.day<b.settings.day
            case .name: return a.title.localizedStandardCompare(b.title) == .orderedAscending
            case .updated: return a.updated>b.updated
            }
        }
    }
    func openRow(_ id:UUID) {
        guard let group=archive.trip(id) else { select(id);return }
        let relevant=terms.filter { !group.title.localizedStandardContains($0) }
        if !relevant.isEmpty,let hit=archive.members(id).first(where:{ day in
            let values=fields(day)+[group.nights[day.id.uuidString] ?? ""]
            return relevant.allSatisfy { word in values.contains { $0.localizedStandardContains(word) } }
        }) { select(hit.id) }
        else { select(group.lastOpened ?? id) }
    }
    func night(after index:Int)->Overnight? {
        let days=days
        guard days.indices.contains(index),days.indices.contains(index+1),let trip else { return nil }
        return Overnight(days[index],days[index+1],overrides:trip.nights)
    }
    func setNight(after id:UUID,name:String?) {
        guard !pending,let group=trip,group.days.dropLast().contains(id),
              let index=archive.trips?.firstIndex(where:{ $0.id==group.id }) else { return }
        var next=archive
        let value=name.map { String($0.trimmingCharacters(in:.whitespacesAndNewlines).prefix(60)) }
        guard value != group.nights[id.uuidString] else { return }
        next.trips?[index].nights[id.uuidString]=value
        if let day=next.plans.firstIndex(where:{ $0.id==id }) {
            next.plans[day].updated=Date()
            next.plans[day].applied?.overnight=nil
        }
        if commit(next) { clearUndo() }
    }

    func showList() {
        guard !pending,!listing else { return }
        if failure != nil { dismiss() }
        layout=PlanPresentation()
        scene?.cancel()
        listing=true
    }

    static var storage:URL? {
        guard Bundle.main.bundleIdentifier=="studio.dataflow.desktop" else { return nil }
        return FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask).first?
            .appending(path:"DataFlow/plans.json")
    }

    init(api:Service,file:URL?,tripReviewer:TripReviewer?=nil,makeScene:SceneFactory?=nil,reviewer:Reviewer?=nil) {
        self.api=api
        self.file=file
        self.makeScene=makeScene
        self.stopRemote=reviewer==nil && tripReviewer==nil
        self.tripReviewer=tripReviewer ?? { id,material in
            struct Response:Decodable { let days:[PlanSuggestion] }
            let response:Response=try await api.call("reviewTrip",["id":id,"plan":material])
            return response.days
        }
        self.reviewer=reviewer ?? { id,material in
            try await api.call("reviewPlan",["id":id,"plan":material])
        }
        guard let file,FileManager.default.fileExists(atPath:file.path) else { return }
        do {
            var saved=try JSONDecoder().decode(Archive.self,from:Data(contentsOf:file))
            guard saved.valid
                else { throw FlowError("规划内容异常") }
            if !saved.plans.contains(where:{ $0.id==saved.selected }) { saved.selected=saved.plans.first?.id }
            archive=saved
            resetScene()
        } catch {
            readOnly=true
            storageError="无法读取本地规划，已保留原文件。请检查 plans.json。"
        }
    }

    @discardableResult
    private func commit(_ next:Archive) -> Bool {
        guard !readOnly,next.valid else { return false }
        if let file {
            do {
                let dir=file.deletingLastPathComponent()
                try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
                let bytes=try JSONEncoder().encode(next)
                let temp=dir.appending(path:".plans-"+UUID().uuidString)
                guard FileManager.default.createFile(atPath:temp.path,contents:bytes,attributes:[.posixPermissions:0o600]) else {
                    throw FlowError("无法写入规划")
                }
                defer { try? FileManager.default.removeItem(at:temp) }
                guard rename(temp.path,file.path)==0 else { throw FlowError("无法更新规划") }
            } catch {
                storageError="无法保存规划，请检查本机存储空间和文件权限。"
                return false
            }
        }
        storageError=nil
        archive=next
        return true
    }

    private func clearUndo() {
        previous=nil
        previousDays=[]
    }
    private func resetScene(reuse source:MapScene?=nil,old:SavedPlan?=nil) {
        let kept=Set(days.map(\.id))
        for (key,value) in dayScenes where !kept.contains(key) {
            value.cancel()
            dayScenes.removeValue(forKey:key)
        }
        scene?.cancel()
        guard let plan=current else { scene=nil;return }
        if old != nil { dayScenes[plan.id]=nil }
        scene=sceneForDay(plan,reuse:source,old:old)
    }
    private func sceneForDay(_ plan:SavedPlan,reuse source:MapScene?=nil,old:SavedPlan?=nil)->MapScene {
        if let ready=dayScenes[plan.id] {
            ready.day=plan.settings.day
            return ready
        }
        let searchID=plan.source.components(separatedBy:"/").first ?? ""
        let next=makeScene?(plan.map) ?? MapScene(plan.map,selector:api.placeSelector(searchID:searchID),
                                                 world:api.worldLookup(searchID:searchID))
        if let source,let route=next.itinerary {
            var originals=[Int:Int]()
            for (pos,index) in plan.active.enumerated() {
                if let old {
                    if let p=old.active.firstIndex(of:index),let mapped=source.itinerary {
                        originals[route.stops[pos]]=mapped.stops[p]
                    }
                } else { originals[route.stops[pos]]=plan.route.stops[index] }
            }
            next.reuse(source,originals:originals)
        }
        next.day=plan.settings.day
        if let mode=plan.settings.mode { next.setTravel(mode) }
        dayScenes[plan.id]=next
        return next
    }

    func switchDay(_ id:UUID) {
        guard !pending,id != archive.selected,trip?.days.contains(id)==true else { return }
        var presentation=layout
        presentation.showingCalendar=false
        select(id)
        if archive.selected==id { layout=presentation }
    }
    func select(_ id:UUID) {
        guard archive.plans.contains(where:{ $0.id==id }) else { return }
        if id==archive.selected {
            // Reopening from the roadbook can bypass showList(). Keep the
            // existing scene and any live review, but start a fresh visit horizontally.
            if !pending { layout=PlanPresentation() }
            listing=false
            return
        }
        let sameTrip=trip?.days.contains(id)==true
        if pending && sameTrip { return }
        var next=archive
        next.selected=id
        if let i=next.trips?.firstIndex(where:{ $0.days.contains(id) }) {
            next.trips?[i].lastOpened=id
        }
        guard commit(next) else { return }
        dismiss()
        listing=false
        layout=PlanPresentation()
        if !sameTrip { clearUndo() }
        resetScene()
    }
    @discardableResult func add(_ source:MapScene,key:String)->Bool {
        guard let route=source.itinerary else { return false }
        if let saved=archive.plans.first(where:{ $0.source==key }) {
            select(saved.id)
            return current?.id==saved.id
        }
        let settings=ScheduleSettings(day:source.day,start:source.departure,mode:source.travel)
        let entry=SavedPlan(source:key,route:route,map:source.info,settings:settings)
        guard entry.isValid else { return false }
        var next=archive
        next.plans.insert(entry,at:0)
        next.selected=entry.id
        guard commit(next) else { return false }
        dismiss()
        listing=false
        query=""
        layout=PlanPresentation()
        clearUndo()
        resetScene(reuse:source)
        return true
    }
    func renamePlan(_ id:UUID,to name:String) {
        let title=String(name.trimmingCharacters(in:.whitespacesAndNewlines).prefix(28))
        guard !pending,!title.isEmpty,let i=archive.plans.firstIndex(where:{ $0.id==id }) else { return }
        var next=archive
        if let index=next.trips?.firstIndex(where:{ $0.days.contains(id) }) {
            next.trips?[index].title=title
            next.plans[i].updated=Date()
            commit(next)
            return
        }
        guard archive.plans[i].title != title else { return }
        next.plans[i].title=title
        next.plans[i].updated=Date()
        if commit(next),previous?.id==id { previous?.title=title }
    }
    func remove(_ id:UUID) {
        guard !pending,archive.plans.contains(where:{ $0.id==id }) else { return }
        var next=archive
        let removed=archive.trip(id)?.days ?? [id]
        next.trips?.removeAll { $0.days.contains(id) }
        next.plans.removeAll { removed.contains($0.id) }
        let replacing=archive.selected.map(removed.contains) ?? false
        if replacing { next.selected=next.plans.first?.id }
        guard commit(next) else { return }
        if next.plans.isEmpty { query="" }
        guard replacing else { return }
        listing=true
        dismiss()
        layout=PlanPresentation()
        clearUndo()
        resetScene()
    }
    @discardableResult
    private func replace(_ plan:SavedPlan)->Bool {
        guard let old=current,plan.id==old.id,plan.isValid,
              let index=archive.plans.firstIndex(where:{ $0.id==plan.id }) else { return false }
        var next=archive
        next.plans[index]=plan
        next.plans[index].updated=Date()
        if let group=trip,let offset=group.days.firstIndex(of:plan.id) {
            if plan.settings.day != old.settings.day {
                next.date(group.days,starting:plan.settings.day,offset:offset)
            }
            if offset>0,let i=next.plans.firstIndex(where:{ $0.id==group.days[offset-1] }) {
                next.plans[i].applied?.overnight=nil
            }
        }
        guard commit(next) else { return false }
        if plan.active != old.active {
            resetScene(reuse:scene,old:old)
        } else {
            if plan.settings.day != old.settings.day { scene?.day=plan.settings.day }
            if plan.settings.mode != old.settings.mode { scene?.setTravel(plan.settings.mode ?? "auto") }
        }
        return true
    }
    func edit(_ change:(inout SavedPlan)->Void) {
        guard !pending,var plan=current else { return }
        change(&plan)
        if current?.settings.start != plan.settings.start { plan.applied?.departure=nil }
        if replace(plan) {
            clearUndo()
            failure=nil
        }
    }
    func review() {
        guard !pending,let plan=current,let scene else { return }
        guard !scene.resolving && !scene.routing else {
            failure="正在查询行程用时，请稍后重试。"
            return
        }
        let group=trip
        layout.showingStops=false
        let id=UUID().uuidString
        job=id
        failure=nil
        expanded=false
        reviewing=true
        task=Task { [weak self,reviewer] in
            do {
                guard !Task.isCancelled else { return }
                guard let self else { return }
                if let group {
                    let pages=try await self.reviewTrip(id,group:group)
                    guard self.job==id,self.trip?.id==group.id,!Task.isCancelled,
                          let page=pages.first(where:{ $0.id==plan.id }) else { return }
                    self.reviewPages=pages
                    self.proposal=page.advice
                } else {
                    let times=TripSchedule(scene:scene,settings:plan.adjusted())
                    let candidate=try await reviewer(id,plan.material(times))
                    guard self.job==id,self.current?.id==plan.id,!Task.isCancelled else { return }
                    guard plan.accepts(candidate) else { throw FlowError("建议与当前行程不符，已保留原安排。") }
                    self.proposal=candidate
                }
                self.expanded=true
            } catch {
                guard let self,self.job==id,!Task.isCancelled else { return }
                self.failure=message(error)
            }
            self?.preparingDay=nil
            self?.reviewing=false
            self?.job=nil
            self?.task=nil
        }
    }
    private func reviewTrip(_ id:String,group:PlanTrip) async throws -> [TripReviewPage] {
        let members=days
        var maps=[MapScene]()
        var times=[TripSchedule]()
        var input=[[String:Any]]()
        var nights=[[String:Any]]()
        for (i,day) in members.enumerated() {
            try Task.checkCancellation()
            let map=sceneForDay(day)
            maps.append(map)
            preparingDay=i+1
            map.start()
            let begin=ContinuousClock.now
            while map.resolving || map.routing {
                if begin.duration(to:.now) > .seconds(135) { throw FlowError("路线核对超时，请重试。") }
                try await Task.sleep(for:.milliseconds(140))
            }
            try Task.checkCancellation()
            let schedule=TripSchedule(scene:map,settings:day.adjusted())
            guard let end=schedule.end,let start=schedule.start else { throw FlowError("无法确认行程时间。") }
            input.append(["title":day.titleForDay(i),"city":day.stops[day.active[0]].locality ?? "",
                          "fixedStart":day.settings.start != nil,"end":end,"plan":day.material(schedule)])
            if let before=times.last,let last=before.end,let night=night(after:i-1) {
                var row=night.material(end:last,nextStart:start,uncertain:before.reservedMinutes+schedule.reservedMinutes>0)
                let zone=before.visits.last?.daylight?.zone
                let nextZone=schedule.visits.first?.daylight?.zone
                row["interval"]=Overnight.interval(day:members[i-1].settings.day,end:last,zone:zone,
                                                   nextDay:day.settings.day,start:start,nextZone:nextZone)
                nights.append(row)
            }
            times.append(schedule)
        }
        preparingDay=nil
        let material:[String:Any]=["title":group.title,"days":input,"nights":nights]
        let suggestions=try await tripReviewer(id,material)
        try Task.checkCancellation()
        guard suggestions.count==members.count else { throw FlowError("建议天数不符，已保留原安排。") }
        return try members.indices.map { i in
            let item=suggestions[i]
            guard members[i].accepts(item),let start=item.departure,let original=times[i].start,
                  abs(start-original)<=180,
                  i==members.count-1 ? (item.overnight ?? "").isEmpty :
                    !(item.overnight ?? "").trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {
                throw FlowError("第 \(i+1) 天的建议与行程不符，已保留原安排。")
            }
            return TripReviewPage(plan:members[i],scene:maps[i],advice:item)
        }
    }
    func togglePreview() {
        if proposal != nil { expanded.toggle() }
    }
    func dismiss() {
        if let job {
            self.job=nil
            task?.cancel()
            if stopRemote { Task { [api] in try? await api.ok("stopReview",["id":job]) } }
        }
        task=nil
        preparingDay=nil
        reviewing=false
        proposal=nil
        reviewPages=[]
        for (key,map) in dayScenes where key != archive.selected {
            if map.resolving || map.routing { map.cancel() }
        }
        expanded=false
        failure=nil
    }
    func apply() {
        guard let proposal,let original=current,original.accepts(proposal) else { return }
        if !reviewPages.isEmpty {
            let prior=days
            guard reviewPages.map(\.id)==prior.map(\.id) else { return }
            var next=archive
            for page in reviewPages {
                guard let i=next.plans.firstIndex(where:{ $0.id==page.id }),
                      next.plans[i].accepts(page.advice) else { return }
                next.plans[i].apply(page.advice)
                next.plans[i].updated=Date()
            }
            guard commit(next) else { return }
            previousDays=prior
            previous=original
            layout.orient(true)
            dismiss()
            return
        }
        var plan=original
        plan.apply(proposal)
        guard replace(plan) else { return }
        previous=original
        layout.orient(true)
        dismiss()
    }
    func undo() {
        guard !pending,let previous else { return }
        if !previousDays.isEmpty {
            guard previousDays.map(\.id)==days.map(\.id) else { return }
            var next=archive
            for old in previousDays {
                guard let i=next.plans.firstIndex(where:{ $0.id==old.id }) else { return }
                next.plans[i]=old
            }
            if commit(next) { clearUndo() }
        } else if replace(previous) { clearUndo() }
    }
}


extension PlanLibrary {
    /// The picker works on value copies. Nothing is saved before confirmation.
    func selection(for scene:MapScene,source:String)->TripSelection? {
        guard let index=scene.activeRoute,let divider=source.lastIndex(of:"/") else { return nil }
        let prefix=String(source[...divider])
        let options=scene.routes.enumerated().map { i,route -> SavedPlan in
            let key=prefix+String(i)
            if let saved=archive.plans.first(where:{ $0.source==key }) { return saved }
            let date=ScheduleSettings(day:scene.day,start:i==index ? scene.departure : nil,mode:i==index ? scene.travel : nil)
            return SavedPlan(source:key,route:route,map:scene.info,settings:date)
        }
        let indexes=DayLabel.companions(scene.routes.map(\.label),selected:index)
        if let saved=archive.trip(options[index].id) {
            let existing=archive.members(options[index].id)
            let extra=options.filter { !saved.days.contains($0.id) }
            return TripSelection(options:existing+extra,chosen:saved.days,title:saved.title,
                                 first:existing.first?.settings.day ?? scene.day,reuse:scene)
        }
        let chosen=indexes.map { options[$0] }
        return TripSelection(options:options,chosen:chosen.map(\.id),title:TripSelection.automaticTitle(chosen),
                             first:chosen.first?.settings.day ?? scene.day,reuse:scene)
    }
    func selection(existing id:UUID?=nil)->TripSelection {
        let chosen=id.map { archive.members($0) } ?? []
        let order=rows.sorted { $0.settings.day<$1.settings.day }
        return TripSelection(options:order.flatMap { archive.members($0.id) },chosen:chosen.map(\.id),
                             title:id.flatMap { archive.trip($0)?.title } ?? TripSelection.automaticTitle(chosen),
                             first:chosen.first?.settings.day ?? Date())
    }

    func mergeProblem(_ choice:TripSelection)->String? {
        let ids=Set(choice.chosen)
        if ids.count<2 { return "请至少选择两条行程。" }
        if ids.count != choice.chosen.count || choice.days.count != ids.count { return "行程有重复，请重新选择。" }
        for trip in archive.trips ?? [] where !ids.isDisjoint(with:trip.days) {
            if !ids.isSuperset(of:trip.days) { return "「"+trip.title+"」请整组选择，或先拆为单日。" }
        }
        if choice.title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty { return "请填写规划名称。" }
        return nil
    }

    @discardableResult
    func combine(_ choice:TripSelection)->Bool {
        guard !pending,mergeProblem(choice)==nil else { return false }
        let chosen=choice.days
        let ids=choice.chosen
        let title=String(choice.title.trimmingCharacters(in:.whitespacesAndNewlines).prefix(28))
        var next=archive
        for day in chosen where !next.plans.contains(where:{ $0.id==day.id }) {
            guard day.isValid,!next.plans.contains(where:{ $0.source==day.source }) else { return false }
            next.plans.append(day)
        }
        var trips=archive.trips ?? []
        let matching=trips.first { Set($0.days)==Set(ids) }
        var group=PlanTrip(id:matching?.id ?? UUID(),title:title,days:ids,lastOpened:ids.first)
        for prior in trips where prior.days.contains(where:ids.contains) {
            // Reordering a single trip keeps the accommodation on the same
            // night. Appending trips carries their night settings with them.
            for (offset,id) in prior.days.dropLast().enumerated() {
                let after=prior.id==matching?.id ? ids[offset] : id
                if ids.dropLast().contains(after) {
                    group.nights[after.uuidString]=prior.nights[id.uuidString]
                }
            }
        }
        trips.removeAll { $0.days.contains(where:ids.contains) }
        trips.append(group)
        next.trips=trips
        next.date(ids,starting:choice.first)
        let sameDates=matching?.days==ids && chosen.first.map {
            TripMonth.calendar.isDate($0.settings.day,inSameDayAs:choice.first)
        }==true
        for i in next.plans.indices where ids.contains(next.plans[i].id) {
            next.plans[i].updated=Date()
            if !sameDates { next.plans[i].applied?.overnight=nil }
        }
        next.selected=ids.first
        guard commit(next) else { return false }
        dismiss()
        listing=false
        query=""
        clearUndo()
        layout=PlanPresentation()
        resetScene(reuse:choice.reuse)
        if let source=choice.reuse {
            for plan in days.dropFirst() { _=sceneForDay(plan,reuse:source) }
        }
        return true
    }

    func separate(_ id:UUID) {
        guard !pending,let group=archive.trip(id) else { return }
        var next=archive
        next.trips?.removeAll { $0.id==group.id }
        for i in next.plans.indices where group.days.contains(next.plans[i].id) {
            next.plans[i].applied?.overnight=nil
        }
        guard commit(next) else { return }
        clearUndo()
        query=""
        showList()
        resetScene()
    }
}
