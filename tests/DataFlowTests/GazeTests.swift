import AppKit
import XCTest
@testable import DataFlow

@MainActor
private final class SampleWindow:NSWindow {
    var pointer=NSPoint.zero
    var key=true
    var visibleForTest=true
    override var mouseLocationOutsideOfEventStream:NSPoint { pointer }
    override var isKeyWindow:Bool { key }
    override var occlusionState:NSWindow.OcclusionState { visibleForTest ? [.visible] : [] }
}

final class GazeTests:XCTestCase {
    @MainActor func testProgressCaptionAndBrowsingSurvivePhaseChanges() async throws {
        let workspace=Workspace(api:Service())
        let request=try JSONDecoder().decode(SearchRequest.self,from:Data(#"{"mode":"codex","query":"散步"}"#.utf8))
        func job(_ id:String,_ phase:String) -> SearchJob {
            SearchJob(id:id,phase:phase,count:15,request:request,extending:false,
                      analyzing:true,preview:nil,keywords:[])
        }
        workspace.job=job("a","正在并行阅读  4 / 30")
        XCTAssertEqual(BotProgress.caption,"正在阅读小红书")
        workspace.browsingWhileBusy=true
        workspace.job=job("a","正在分析笔记")
        XCTAssertTrue(workspace.browsingWhileBusy)
        XCTAssertEqual(BotProgress.caption,"正在阅读小红书")
        workspace.job=job("b","正在查找笔记")
        XCTAssertFalse(workspace.browsingWhileBusy)
        workspace.browsingWhileBusy=true
        workspace.job=nil
        XCTAssertFalse(workspace.browsingWhileBusy)
    }

    func testSearchGlowHasSoftEdgesAndTravelsClockwise() {
        XCTAssertEqual(HaloTrack.period,7.2)
        XCTAssertGreaterThan(HaloTrack.spread,40)
        XCTAssertGreaterThan(HaloTrack.extent,0.5)
        XCTAssertLessThan(HaloTrack.extent,0.75)
        XCTAssertEqual(HaloTrack.falloff(0),0)
        XCTAssertEqual(HaloTrack.falloff(1),0)
        XCTAssertEqual(HaloTrack.falloff(0.5),1)
        XCTAssertLessThan(HaloTrack.falloff(0.01),0.001)
        for i in 0...50 {
            let progress=CGFloat(i)/100
            XCTAssertEqual(HaloTrack.falloff(progress),HaloTrack.falloff(1-progress),accuracy:1e-6)
        }
        for box in [CGRect(x:0,y:0,width:858,height:48),CGRect(x:0,y:0,width:427,height:42),
                    CGRect(x:0,y:0,width:560,height:86)] {
            let track=HaloTrack(rect:box)
            XCTAssertGreaterThan(track.point(1/HaloTrack.period).x,track.point(0).x)
            XCTAssertLessThan(track.point(0.5+1/HaloTrack.period).x,track.point(0.5).x)
            XCTAssertEqual(track.point(0),track.point(1))
        }
    }

    func testArcspotRestPoseAndProjection() {
        let eyes=BloubGaze.rest.eyes
        XCTAssertEqual(eyes.count,2)
        // Values from face.ts eyePoses(REST_GAZE, 100), without idle drift.
        for (i,reference) in [(0,CGPoint(x:18.899315,y:-40.902908)),(1,CGPoint(x:61.815110,y:-51.430413))] {
            XCTAssertEqual(eyes[i].tx,reference.x,accuracy:0.00001)
            XCTAssertEqual(eyes[i].ty,reference.y,accuracy:0.00001)
        }
        let edge=BloubGaze(yaw:-60,pitch:35).eyes[0]
        XCTAssertEqual(edge.tx,-84.339076,accuracy:0.00001)
        XCTAssertEqual(edge.ty,-50.370280,accuracy:0.00001)
        XCTAssertEqual(edge.a,0.388151,accuracy:0.00001)
        XCTAssertEqual(edge.b,-0.330497,accuracy:0.00001)
        XCTAssertEqual(edge.c,-0.371525,accuracy:0.00001)
        XCTAssertEqual(edge.d,0.798157,accuracy:0.00001)
        XCTAssertEqual(BloubGaze.toward(.zero),BloubGaze(yaw:0,pitch:0))
        let right=BloubGaze.toward(CGSize(width:420,height:320))
        XCTAssertEqual(hypot(right.yaw,right.pitch),42,accuracy:0.1)
        XCTAssertTrue(right.eyes.allSatisfy { $0.tx>0 && $0.ty<0 })
        XCTAssertLessThan(right.eyes[1].a,right.eyes[0].a)
        let left=BloubGaze.toward(CGSize(width:-400,height:-350))
        XCTAssertEqual(left,BloubGaze(yaw:-right.yaw,pitch:-right.pitch))
        for gaze in [left,right,BloubGaze.toward(CGSize(width:-500,height:0))] {
            XCTAssertTrue(gaze.eyes.allSatisfy { hypot($0.tx,$0.ty)<86 })
        }
        XCTAssertTrue(left.eyes.allSatisfy { $0.tx<0 && $0.ty>0 })
        XCTAssertLessThan(left.eyes[0].a,left.eyes[1].a)
        for yaw in stride(from:-60.0,through:60,by:5) {
            for pitch in stride(from:-35.0,through:35,by:5) {
                let pair=BloubGaze(yaw:yaw,pitch:pitch).eyes
                XCTAssertLessThan(pair[0].tx,pair[1].tx)
                for e in pair {
                    XCTAssertLessThan(hypot(e.tx,e.ty),100)
                    XCTAssertGreaterThan(e.a*e.d-e.b*e.c,0)
                }
            }
        }
    }

    func testDirectionChangesAreTimeBasedAndEaseOutOnExit() {
        func trajectory(fps:Int) -> BloubGaze {
            var motion=GazeMotion()
            let target=BloubGaze(yaw:-60,pitch:0)
            _=motion.step(toward:.rest,at:0)
            for i in 1...fps/5 {
                let old=motion.pose
                let gaze=motion.step(toward:target,at:Double(i)/Double(fps))
                XCTAssertLessThan(gaze.yaw,old.yaw)
                XCTAssertGreaterThan(gaze.yaw,target.yaw)
            }
            return motion.pose
        }
        XCTAssertEqual(trajectory(fps:30).yaw,trajectory(fps:120).yaw,accuracy:0.001)
        XCTAssertLessThan(trajectory(fps:45).yaw,-56)
        var motion=GazeMotion()
        _=motion.step(toward:BloubGaze(yaw:-60,pitch:0),at:0)
        let release=motion.step(toward:nil,at:0.025)
        XCTAssertGreaterThan(release.yaw,-60)
        XCTAssertLessThan(release.yaw,0)
        XCTAssertEqual(motion.step(toward:nil,at:1),.rest)
    }

    @MainActor func testWindowPointerAffectsBothBotSizesAndStopsWhenInactive() async {
        let window=SampleWindow(contentRect:NSRect(x:50,y:50,width:1200,height:800),
                                styleMask:[.borderless],backing:.buffered,defer:true)
        window.isReleasedWhenClosed=false
        defer { window.close() }
        let anchor=NSView()
        window.contentView?.addSubview(anchor)
        let tracker=BloubTracker()
        tracker.anchor=anchor
        for frame in [NSRect(x:460,y:385,width:116,height:116),NSRect(x:300,y:34,width:37,height:37)] {
            anchor.frame=frame
            window.pointer=CGPoint(x:frame.midX,y:frame.midY)
            XCTAssertEqual(tracker.gaze(at:0,active:true),BloubGaze(yaw:0,pitch:0))
            window.pointer=CGPoint(x:frame.midX-120,y:frame.midY+160)
            XCTAssertEqual(tracker.gaze(at:1,active:true),BloubGaze(yaw:-20,pitch:20))
            window.pointer=CGPoint(x:frame.midX+60,y:frame.midY-32)
            XCTAssertEqual(tracker.gaze(at:2,active:true),BloubGaze(yaw:10,pitch:-4))
            window.key=false
            XCTAssertEqual(tracker.gaze(at:3,active:true),.rest)
            window.key=true
            window.visibleForTest=false
            XCTAssertEqual(tracker.gaze(at:4,active:true),.rest)
            window.visibleForTest=true
            XCTAssertEqual(tracker.gaze(at:5,active:false),.rest)
            window.pointer=CGPoint(x:-2,y:30)
            XCTAssertEqual(tracker.gaze(at:6,active:true),.rest)
        }
    }
}
