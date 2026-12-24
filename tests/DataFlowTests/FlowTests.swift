import AppKit
import XCTest
@testable import DataFlow

private let root=URL(fileURLWithPath:#filePath).deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()

final class LayoutTests: XCTestCase {
    func testWorkspacePagesAndArchivedDrafts() {
        XCTAssertEqual(Page.navigationPages,[.search,.drafts,.planning])
        XCTAssertEqual(Page.history.primary,.drafts)
        let author=Person(id:"fixture",name:"旧联系人",avatar:"https://example.invalid/avatar")
        for dm in [false,true] {
            let ref="notice/fixture"
            let draft=Draft(ref:ref,key:dm ? "dm/"+ref : ref,mode:dm ? "dm" : "notification",
                            title:"标题",quote:"原文",body:"本机内容",incoming:dm ? "来信" : "",author:author,dm:dm,stamp:1)
            let recipient=Recipient(draft)
            XCTAssertTrue(recipient.localOnly)
            XCTAssertEqual(recipient.dm,dm)
            XCTAssertEqual(recipient.author.name,author.name)
            XCTAssertTrue(recipient.author.avatar.isEmpty)
            XCTAssertNil(recipient.author.profile)
            XCTAssertEqual(recipient.draft?.body,draft.body)
            XCTAssertEqual(recipient.draft?.incoming,draft.incoming)
            XCTAssertEqual(recipient.ref,ref)
        }
    }
    func testSearchModeSymbolsAreAvailable() {
        for symbol in ["text.magnifyingglass","magnifyingglass"] {
            XCTAssertNotNil(NSImage(systemSymbolName:symbol,accessibilityDescription:nil),symbol)
        }
    }
    func testWorkbenchSidebarPreservesContentWidthAtExpansionThreshold() {
        typealias Metrics=WorkbenchMetrics
        XCTAssertEqual(Metrics.threshold,1124)
        XCTAssertEqual(Metrics.sidebar(Metrics.defaultWidth,in:Metrics.threshold),216)
        XCTAssertEqual(Metrics.sidebar(0,in:1400),190)
        XCTAssertEqual(Metrics.sidebar(Metrics.defaultWidth,in:1400),220)
        XCTAssertEqual(Metrics.sidebar(1000,in:1400),312)
        for window in stride(from:Metrics.threshold,through:1400,by:1) {
            let sidebar=Metrics.sidebar(1000,in:window)
            XCTAssertGreaterThanOrEqual(window-Metrics.rail-sidebar-5,855)
        }
    }
    func testFooterSharesCentreWithAccountAndWindowInset() {
        for height:CGFloat in [32,36] {
            XCTAssertEqual(WorkbenchMetrics.footerInset(height:height)+height/2+WorkbenchMetrics.edge,
                           WorkbenchMetrics.rail/2)
        }
    }
    func testTabWidthsReserveTheAddButtonAndClampAtBothEnds() {
        XCTAssertEqual(WorkbenchMetrics.tabWidth(count:0,track:0),72)
        XCTAssertEqual(WorkbenchMetrics.tabWidth(count:1,track:500),160)
        XCTAssertEqual(WorkbenchMetrics.tabWidth(count:4,track:500),115)
        XCTAssertEqual(WorkbenchMetrics.tabWidth(count:30,track:500),72)
    }
    func testClosingSearchPrefersRightNeighborThenLeft() {
        let tabs=["A","B","C"].map { SearchTab(id:$0,title:$0) }
        XCTAssertEqual(SearchTab.neighbor(in:tabs,closing:0),tabs[1])
        XCTAssertEqual(SearchTab.neighbor(in:tabs,closing:1),tabs[2])
        XCTAssertEqual(SearchTab.neighbor(in:tabs,closing:2),tabs[1])
        XCTAssertNil(SearchTab.neighbor(in:[tabs[0]],closing:0))
        XCTAssertNil(SearchTab.neighbor(in:tabs,closing:-1))
        XCTAssertNil(SearchTab.neighbor(in:tabs,closing:tabs.count))
    }
    func testRecordPeriodsUseLocalMidnightForSecondsAndMilliseconds() throws {
        var calendar=Calendar(identifier:.gregorian)
        calendar.timeZone=try XCTUnwrap(TimeZone(identifier:"America/Los_Angeles"))
        // The day before this midnight is only 23 hours long.
        let today=try XCTUnwrap(calendar.date(from:DateComponents(year:2026,month:3,day:9)))
        let boundaries:[(Int,RecordPeriod,RecordPeriod)]=[
            (0,.today,.yesterday),(-1,.yesterday,.week),(-6,.week,.earlier)
        ]
        for (offset,at,before) in boundaries {
            let midnight=try XCTUnwrap(calendar.date(byAdding:.day,value:offset,to:today))
            for scale in [1.0,1000.0] {
                let stamp=midnight.timeIntervalSince1970*scale
                XCTAssertEqual(RecordPeriod.section(stamp,now:today,calendar:calendar),at)
                XCTAssertEqual(RecordPeriod.section(stamp-1,now:today,calendar:calendar),before)
            }
        }
    }
    func testColumnCountIsMonotonicAndSafeForSwiftUILayoutProbes() {
        XCTAssertEqual(Waterfall.columns(for:.infinity),4)
        XCTAssertEqual(Waterfall.columns(for:.nan),4)
        XCTAssertEqual(Waterfall.columns(for:0),2)
        XCTAssertEqual(Waterfall.columns(for:975),4)
        var previous=0
        for width in 0...6000 {
            let count=Waterfall.columns(for:CGFloat(width))
            XCTAssertGreaterThanOrEqual(count,previous)
            XCTAssertLessThanOrEqual(count,12)
            previous=count
        }
    }
    func testShortestColumnUsesMeasuredTileHeight() {
        let (positions,height)=Waterfall.distribute([180,110,80,100],columns:2,vertical:10)
        XCTAssertEqual(positions,[.zero, CGPoint(x:1,y:0), CGPoint(x:1,y:120), CGPoint(x:0,y:190)])
        XCTAssertEqual(height,300)
        XCTAssertEqual(Waterfall.distribute([],columns:4,vertical:22).1,0)
    }
    func testSettingsAutoSerializesAsNullAndMetricsHandleBothWireTypes() throws {
        let data=try JSONSerialization.data(withJSONObject:SearchSettings().fields)
        let json=try XCTUnwrap(try JSONSerialization.jsonObject(with:data) as? [String:Any])
        XCTAssertTrue(json["limit"] is NSNull)
        XCTAssertTrue(json["scope"] is NSNull)
        XCTAssertTrue(json["readLimit"] is NSNull)
        XCTAssertEqual(try JSONDecoder().decode(SearchSettings.self,from:data),SearchSettings())
        let metrics=try JSONDecoder().decode([Metric].self,from:Data(#"["1.3万",700,"1,600"]"#.utf8))
        XCTAssertEqual(metrics.map(\.magnitude),[13000,700,1600])
        XCTAssertEqual(Placement.allCases,[.left,.top,.right])
    }
    func testHaloTracesEveryCapsuleClockwiseAndWraps() {
        for (width,height) in [(858.0,48.0),(421,42),(460,80)] {
            let box=CGRect(x:10,y:10,width:width,height:height)
            let track=HaloTrack(rect:box)
            let atRight=(track.straight+Double.pi*track.radius/2)/track.perimeter
            XCTAssertEqual(track.point(0).x,box.minX+track.radius,accuracy:0.01)
            XCTAssertEqual(track.point(0.01).y,box.minY,accuracy:0.01)
            XCTAssertGreaterThan(track.point(0.01).x,track.point(0).x)
            XCTAssertEqual(track.point(atRight).x,box.maxX,accuracy:0.01)
            XCTAssertEqual(track.point(atRight).y,box.midY,accuracy:0.01)
            XCTAssertEqual(track.point(0.60).y,box.maxY,accuracy:0.01)
            XCTAssertLessThan(track.point(0.61).x,track.point(0.6).x)
            XCTAssertEqual(track.point(atRight+0.5).x,box.minX,accuracy:0.01)
            XCTAssertEqual(track.point(-0.1),track.point(0.9))
            XCTAssertEqual(track.point(0),track.point(1))
        }
        XCTAssertEqual(Bloub.rings.count,3)
        XCTAssertEqual(Bloub.opacity(2,0.10),0)
        XCTAssertEqual(Bloub.opacity(0,0.46),1)
        XCTAssertEqual(Bloub.opacity(2,Bloub.cycle),0)
    }
}

/// The native client uses its normal API, while every upstream read, draft and
/// delivery goes to an ephemeral in-memory fixture with no account or CLI.
private final class Fixture {
    let process=Process()
    let url:URL
    init() throws {
        let pipe=Pipe()
        process.executableURL=root.appending(path:".venv/bin/python")
        process.arguments=["-B","tests/fixture.py"]
        process.currentDirectoryURL=root
        process.standardOutput=pipe
        try process.run()
        let bytes=pipe.fileHandleForReading.availableData
        let value=String(decoding:bytes,as:UTF8.self).trimmingCharacters(in:.whitespacesAndNewlines)
        guard let local=URL(string:value), local.host=="127.0.0.1",
              let port=local.port,port>0,port != 18082 else {
            if process.isRunning { process.terminate() }
            throw FlowError("测试服务未启动。")
        }
        url=local
    }
    func stop() {
        if process.isRunning { process.terminate(); process.waitUntilExit() }
    }
}

final class FlowTests:XCTestCase {
    @MainActor private func waitUntil(_ ok:()->Bool) async throws {
        let deadline=ContinuousClock.now.advanced(by:.seconds(8))
        while !ok() {
            if ContinuousClock.now>deadline { throw FlowError("客户端状态没有按期更新。") }
            try await Task.sleep(for:.milliseconds(50))
        }
    }

    @MainActor func testClosingSearchTabsPreservesHistoryUntilForgotten() async throws {
        let fixture=try Fixture()
        defer { fixture.stop() }
        let ws=Workspace(api:Service(endpoint:fixture.url))
        await ws.boot()
        XCTAssertTrue(ws.ready,ws.startupFailure ?? "")
        try await ws.save(SearchSettings(limit:5))
        ws.query="建筑摄影"
        ws.start()
        try await waitUntil { !ws.busy }
        let first=try XCTUnwrap(ws.result,ws.failure ?? "")
        ws.filter.text="摄影"
        ws.newSearch()
        XCTAssertNil(ws.result)
        XCTAssertTrue(ws.query.isEmpty)
        XCTAssertTrue(ws.filter.text.isEmpty)
        XCTAssertEqual(ws.openSearches.map(\.id),[first.id])

        ws.query="另一条路"
        ws.start()
        try await waitUntil { !ws.busy }
        let second=try XCTUnwrap(ws.result,ws.failure ?? "")
        XCTAssertNotEqual(first.id,second.id)
        XCTAssertNotEqual(first.items.map(\.id),second.items.map(\.id))
        XCTAssertEqual(ws.openSearches.map(\.id),[first.id,second.id])
        try await ws.recall(first.id)
        XCTAssertTrue(ws.historical)
        XCTAssertEqual(ws.query,first.request.query)
        XCTAssertEqual(ws.openSearches.map(\.id),[first.id,second.id])
        try await ws.closeSearch(first.id)
        XCTAssertEqual(ws.result?.id,second.id)
        XCTAssertEqual(ws.query,second.request.query)
        XCTAssertEqual(ws.openSearches.map(\.id),[second.id])
        try await ws.closeSearch(second.id)
        XCTAssertTrue(ws.openSearches.isEmpty)
        XCTAssertNil(ws.result)
        XCTAssertTrue(ws.query.isEmpty)
        XCTAssertFalse(ws.historical)
        let saved=try await ws.loadRecords()
        XCTAssertEqual(saved.map(\.id),[second.id,first.id])

        try await ws.recall(first.id)
        XCTAssertEqual(ws.openSearches.map(\.id),[first.id])
        XCTAssertEqual(ws.notes.map(\.id),first.items.map(\.id))
        try await ws.forget(first.id)
        XCTAssertEqual(ws.result?.id,second.id)
        XCTAssertEqual(ws.openSearches.map(\.id),[second.id])
        let remaining=try await ws.loadRecords()
        XCTAssertEqual(remaining.map(\.id),[second.id])

        // Simulate a search that has aged out of local history.
        ws.newSearch()
        let _:SearchState=try await ws.api.call("forget",["id":second.id])
        let expired=try await ws.loadRecords()
        XCTAssertTrue(expired.isEmpty)
        XCTAssertTrue(ws.openSearches.isEmpty)
    }

    @MainActor func testSearchLifecycleAndOptionalWindows() async throws {
        let fixture=try Fixture()
        defer { fixture.stop() }
        let ws=Workspace(api:Service(endpoint:fixture.url))
        await ws.boot()
        XCTAssertTrue(ws.ready,ws.startupFailure ?? "")
        XCTAssertTrue(ws.isFirstUse)
        try await ws.save(SearchSettings(limit:25,span:"一周内",scope:"未看过"))
        ws.query="散步路线"
        ws.start()
        try await waitUntil { !ws.busy }
        let original=try XCTUnwrap(ws.result,ws.failure ?? "")
        XCTAssertEqual(original.items.count,25)
        XCTAssertEqual(original.total,34)
        XCTAssertEqual(ws.insight?.kind,"groups")
        XCTAssertEqual(original.calls.first?.filters["search_scope"],"未看过")
        let row=try XCTUnwrap(ws.insight?.rows.first)
        ws.filter.focus(row)
        XCTAssertEqual(ws.filter.filtered(ws.notes).map(\.id),row.sources)
        ws.filter.focus(row)
        XCTAssertEqual(ws.filter.filtered(ws.notes).count,25)
        ws.show(original.items[0])
        ws.back()
        XCTAssertNil(ws.detail)
        ws.setPage(.drafts)
        ws.showTool(.settings)
        ws.back()
        XCTAssertEqual(ws.page,.drafts)
        ws.back()
        XCTAssertEqual(ws.page,.search)
        try await ws.save(SearchSettings(limit:5))
        ws.start(more:true)
        try await waitUntil { !ws.busy }
        let extra=try XCTUnwrap(ws.result)
        XCTAssertEqual(extra.request.limit,25)
        XCTAssertEqual(extra.added,17)
        XCTAssertEqual(extra.items.prefix(25).map(\.id),original.items.map(\.id))
        XCTAssertEqual(Set(extra.items.map(\.id)).count,42)
        ws.query="建筑摄影"
        ws.start()
        try await waitUntil { !ws.busy }
        XCTAssertNil(ws.insight)
        XCTAssertEqual(ws.notes.count,5)
        let resumed=Workspace(api:Service(endpoint:fixture.url))
        await resumed.boot()
        XCTAssertEqual(resumed.query,"建筑摄影")
        XCTAssertEqual(resumed.notes.count,5)
        XCTAssertEqual(resumed.settings.limit,5)
        try await resumed.recall(original.id)
        XCTAssertEqual(resumed.insight?.rows.count,2)
        XCTAssertEqual(resumed.notes.count,25)
        resumed.query="停止测试"
        resumed.start()
        try await waitUntil { resumed.job != nil && !resumed.starting }
        resumed.stop()
        try await waitUntil { !resumed.busy }
        XCTAssertEqual(resumed.result?.id,original.id)
        let recents:[Recent]=try await ws.api.list("recents")
        XCTAssertEqual(recents.map(\.count),[5,42,25])
        try await resumed.forget(original.id)
        XCTAssertEqual(resumed.result?.request.query,"建筑摄影")
    }

    @MainActor func testSearchDockFilteringSelectionAndSafeCopy() async throws {
        let fixture=try Fixture()
        defer { fixture.stop() }
        let ws=Workspace(api:Service(endpoint:fixture.url))
        await ws.boot()
        try await ws.save(SearchSettings(limit:18,readLimit:12))
        ws.query="散步路线"
        ws.start()
        try await waitUntil { !ws.busy }
        let result=try XCTUnwrap(ws.result)
        let expected=ws.notes.filter { $0.isVideo }
        XCTAssertGreaterThan(expected.count,1)
        ws.filter.kind="视频"
        ws.findInResults()
        XCTAssertEqual(ws.resultMode,.find)
        ws.filter.text="  离线用户 "
        XCTAssertEqual(ws.displayed.map(\.id),expected.map(\.id))
        ws.filter.text="找不到的名字"
        XCTAssertTrue(ws.displayed.isEmpty)
        ws.back()
        XCTAssertEqual(ws.resultMode,.browse)
        XCTAssertEqual(ws.filter.kind,"视频")
        let selected=Set(ws.displayed.map(\.id))
        ws.resultMode = .select([])
        for id in selected { ws.toggleSelection(id) }
        XCTAssertEqual(ws.resultMode.selection,selected)
        ws.back()
        XCTAssertEqual(ws.resultMode,.browse)
        XCTAssertEqual(Set(ws.displayed.map(\.id)),selected)
        ws.resultMode = .select(selected)
        ws.filter.kind="图文"
        XCTAssertNil(ws.resultMode.selection)
        ws.filter=NoteFilter()
        ws.resultMode = .select(selected)
        ws.expand()
        XCTAssertNil(ws.resultMode.selection)
        XCTAssertFalse(ws.canFind)
        ws.back()
        let restored=Workspace(api:ws.api)
        await restored.boot()
        XCTAssertEqual(restored.settings.readLimit,12)
        XCTAssertEqual(restored.notes.map(\.id),result.items.map(\.id))
        XCTAssertNil(restored.resultMode.selection)
        let exported=result.analysisText(checked:[])
        XCTAssertTrue(exported.contains("街区选择"))
        XCTAssertTrue(exported.contains("来源笔记"))
        XCTAssertTrue(exported.contains("河边 [1][2][3]"))
        XCTAssertFalse(exported.contains("xsec_token"))
        XCTAssertFalse(exported.contains(result.id))
        ws.start(analysis:true)
        try await waitUntil { !ws.busy }
        XCTAssertEqual(ws.result?.reading?.target,12)
        XCTAssertEqual(ws.result?.reviewed?.count,12)
        let text=try XCTUnwrap(ws.result?.analysisText(checked:["2/0"]))
        XCTAssertTrue(text.contains("[✓] 查看开放时间"))
        XCTAssertTrue(text.contains("上海科技馆 → 世纪广场 → 世纪公园"))
    }

    @MainActor func testNewCandidatesClosePreviousGuideAndCancelRestoresIt() async throws {
        let fixture=try Fixture()
        defer { fixture.stop() }
        let ws=Workspace(api:Service(endpoint:fixture.url))
        await ws.boot()
        ws.query="散步路线"
        ws.start()
        try await waitUntil { !ws.busy }
        let original=try XCTUnwrap(ws.result)
        ws.query="预览中途停止"
        ws.start()
        try await waitUntil { ws.job != nil && !ws.starting }
        ws.expand()
        XCTAssertTrue(ws.expanded)
        try await waitUntil { ws.previewing }
        XCTAssertFalse(ws.expanded)
        XCTAssertNil(ws.insight)
        XCTAssertFalse(ws.notes.isEmpty)
        ws.stop()
        try await waitUntil { !ws.busy }
        XCTAssertEqual(ws.result?.id,original.id)
        XCTAssertEqual(ws.insight?.kind,"groups")
        XCTAssertFalse(ws.previewing)
    }

    @MainActor func testExistingSearchBecomesASeparateInteractiveGuide() async throws {
        let fixture=try Fixture()
        defer { fixture.stop() }
        let ws=Workspace(api:Service(endpoint:fixture.url))
        await ws.boot()
        ws.query="上海游玩"
        ws.start()
        try await waitUntil { !ws.busy }
        let before=try XCTUnwrap(ws.result)
        XCTAssertTrue(ws.sections.isEmpty)
        ws.start(analysis:true)
        try await waitUntil { !ws.busy }
        let after=try XCTUnwrap(ws.result,ws.failure ?? "")
        XCTAssertNotEqual(before.id,after.id)
        XCTAssertEqual(before.id,after.basedOn)
        XCTAssertEqual(before.items.map(\.id),after.items.map(\.id))
        XCTAssertEqual(ws.sections.map(\.kind),["plan","map","checklist"])
        guard ws.sections.count==3 else { return XCTFail(ws.failure ?? "分析内容不全") }
        XCTAssertEqual(ws.sections[0].heading(at:0,hasMap:true),"行程安排")
        XCTAssertEqual(ws.sections[0].heading(at:0,hasMap:false),"步骤安排")
        XCTAssertEqual(ws.sections[1].heading(at:1,hasMap:true),ws.sections[1].title)
        XCTAssertEqual(after.citations,[before.items[0].id])
        XCTAssertEqual(after.reviewed?.count,20)
        XCTAssertEqual(after.reading?.target,20)
        XCTAssertEqual(after.channels?.details,20)
        XCTAssertEqual(after.reading?.unavailable,0)
        XCTAssertEqual(ws.currentMap?.areas.count,2)
        ws.expand(1)
        XCTAssertTrue(ws.expanded)
        ws.show(before.items[0])
        ws.back()
        XCTAssertTrue(ws.expanded)
        ws.back()
        XCTAssertFalse(ws.expanded)
        ws.toggleCheck("2/0")
        XCTAssertTrue(ws.checked.contains("2/0"))
        let copy=Workspace(api:ws.api)
        await copy.boot()
        XCTAssertEqual(copy.checked,ws.checked)
        try await copy.recall(before.id)
        XCTAssertTrue(copy.checked.isEmpty)
        XCTAssertNil(copy.currentMap)
        try await copy.forget(after.id)
        XCTAssertNil(UserDefaults.standard.object(forKey:"checks."+after.id))
    }

    @MainActor func testReadingAndDraftsWithoutSending() async throws {
        let fixture=try Fixture()
        defer { fixture.stop() }
        let api=Service(endpoint:fixture.url)
        let ws=Workspace(api:api)
        await ws.boot()
        let detail:Note=try await api.call("open",["id":String(repeating:"1",count:24)])
        let comment=try XCTUnwrap(detail.comments?.last)
        let target=Recipient(detail,comment:comment)
        XCTAssertEqual(target.mode,"reply")
        XCTAssertEqual(target.author.name,"乙")
        XCTAssertFalse(target.localOnly)
        let text="需要补充哪些信息？"
        try await api.ok("draft",["ref":target.ref,"body":text])
        let drafts:[Draft]=try await api.list("drafts")
        XCTAssertEqual(drafts.first?.body,text)
        let preview:DataFlow.Preview=try await api.call("preview",["ref":target.ref,"body":text])
        XCTAssertEqual(preview.body,text)
        XCTAssertEqual(preview.author,"乙")
        XCTAssertFalse(preview.ticket.isEmpty)
        let records:[Delivery]=try await api.list("history")
        XCTAssertEqual(records.map(\.state),["unknown"])
        let conversation:Draft=try await api.call("conversation",["name":"甲","incoming":"需要补充哪些信息？"])
        XCTAssertTrue(conversation.dm)
        XCTAssertFalse(Recipient(conversation).localOnly)
        try await api.ok("discard",["key":conversation.key])
        let remaining:[Draft]=try await api.list("drafts")
        XCTAssertEqual(remaining.count,1)
    }
}
