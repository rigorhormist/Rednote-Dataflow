import XCTest
import CoreGraphics
import CoreText
import ImageIO
import UniformTypeIdentifiers
@testable import DataFlowContent

final class ContentTests: XCTestCase {
    private let id = String(repeating:"a", count:24)

    func testNoExternalLocationOrMixedJob() throws {
        let page = try XCTUnwrap(ReadRequest(id:id,token:"foo+/?&bar",image:nil).url)
        XCTAssertEqual(page.host, "www.xiaohongshu.com")
        XCTAssertEqual(page.path, "/explore/" + id)
        XCTAssertTrue(page.absoluteString.contains("foo%2B/?%26bar"))
        XCTAssertNil(ReadRequest(id:id+"/other",token:"a",image:nil).url)
        XCTAssertNil(ReadRequest(id:id,token:"bad token",image:nil).url)
        XCTAssertNil(ReadRequest(id:id,token:"aa",image:"https://a.xhscdn.com/img").url)
        XCTAssertEqual(ReadRequest(id:id,token:nil,image:"//a.xhscdn.com/p").url?.absoluteString,"https://a.xhscdn.com/p")
        for image in ["https://bad.com/", "http://a.xhscdn.com.attacker.net/x", "https://a.xhscdn.com@invalid.com/p",
                      "https://foo@a.xhscdn.com/p", "https://a.xhscdn.com:99/p", "file:///local", "http://localhost/p"] {
            XCTAssertNil(ReadRequest(id:id,token:nil,image:image).url)
        }
        XCTAssertEqual(PictureText.read(Data("text".utf8)), "")
    }

    func testLocalRecognition() throws {
        let ctx = try XCTUnwrap(CGContext(data:nil,width:1152,height:250,bitsPerComponent:8,bytesPerRow:0,
                                          space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue))
        ctx.setFillColor(gray:1,alpha:1)
        ctx.fill(CGRect(x:0,y:0,width:1152,height:250))
        ctx.textPosition = CGPoint(x:44,y:80)
        let text = NSAttributedString(string:"WUKANG ROAD  15:30", attributes:[
            NSAttributedString.Key(kCTFontAttributeName as String):CTFontCreateWithName("Helvetica" as CFString,80,nil),
            NSAttributedString.Key(kCTForegroundColorAttributeName as String):CGColor(gray:0,alpha:1)])
        CTLineDraw(CTLineCreateWithAttributedString(text),ctx)
        let png = NSMutableData()
        let dest = try XCTUnwrap(CGImageDestinationCreateWithData(png,UTType.png.identifier as CFString,1,nil))
        CGImageDestinationAddImage(dest,try XCTUnwrap(ctx.makeImage()),nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        let lines = PictureText.read(png as Data)
        XCTAssertTrue(lines.uppercased().contains("ROAD"))
        XCTAssertTrue(lines.replacingOccurrences(of:" ",with:"").contains("15:30"))
    }
}
