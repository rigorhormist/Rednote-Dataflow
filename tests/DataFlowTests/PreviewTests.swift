import Foundation
import XCTest
@testable import DataFlow

final class PreviewTests:XCTestCase {
    let id=String(repeating:"a",count:24)
    var origin:String { "https://www.xiaohongshu.com/explore/"+id }
    var canonical:String { "<meta property='og:url' content='\(origin)'>" }
    func testSharePreviewMatchesOnlyTheSelectedNote() throws {
        let html="""
        <head><meta property="og:description" content="散步 &amp; 公园&#x3002;&#10;新一行">
        <meta content='http://sns-webpic.xhscdn.com/one' property='og:image'>
        <meta property="og:image" content="//sns-webpic.xhscdn.com/one">
        <meta property="og:image" content="https://unsafe.example/invalid">
        <meta property="og:image" content="https://cdn.xhscdn.com@unsafe.example/x">
        <meta property="og:image" content="https://example@img.xhscdn.com/test">
        <meta property="og:video" content="https://media.xhscdn.com/movie?a=2&amp;b=3">
        \(canonical)
        </head><body><meta property="og:description" content="ignore me"></body>
        """
        let data=try XCTUnwrap(NotePreview(html:html,id:id))
        XCTAssertEqual(data.text,"散步 & 公园。\n新一行")
        XCTAssertEqual(data.photos,["https://sns-webpic.xhscdn.com/one"])
        XCTAssertEqual(data.video,"https://media.xhscdn.com/movie?a=2&b=3")
        XCTAssertNil(NotePreview(html:html,id:String(repeating:"b",count:24)))
        XCTAssertNil(NotePreview(html:html.replacingOccurrences(of:canonical,with:""),id:id))
        XCTAssertNil(NotePreview(html:html.replacingOccurrences(of:canonical,with:canonical+canonical),id:id))
    }
    func testInvalidOrUnavailablePageAlwaysFallsBack() {
        XCTAssertNil(NotePreview(html:"<head>\(canonical)</head><body>请先登录</body>",id:id))
        XCTAssertNil(NotePreview(html:"<head><meta property='og:description' content='wrong'>",id:id))
        for invalid in [origin+"/other","http://www.xiaohongshu.com/explore/"+id,
                        "https://www.xiaohongshu.com.example/explore/"+id,
                        "https://www.xiaohongshu.com:9000/explore/"+id,
                        "https://user@www.xiaohongshu.com/explore/"+id] {
            XCTAssertFalse(NotePreview.accepts(URL(string:invalid)!,id:id))
        }
        XCTAssertTrue(NotePreview.accepts(URL(string:origin+"?xsec_token=fake")!,id:id))
    }
}
