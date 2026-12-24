import XCTest
import SwiftUI
@testable import DataFlow

final class ToolTests:XCTestCase {
    func testGlassKeepsFourButtonCentersAndExpandsInsideEachWindow() {
        for w in [855.0,1170,1440,1560,2000] {
            let chrome=WindowChromeMetrics(width:w)
            let metrics=ToolMetrics(chrome:chrome,available:CGFloat(w<900 ? 552 : 810))
            let outline=ToolOutline(strip:metrics.strip)
            for tool in WorkspaceTool.allCases {
                let end=metrics.size(tool)
                XCTAssertLessThan(end.width+chrome.sideInset,w)
                XCTAssertLessThanOrEqual(end.height-metrics.top,metrics.available-38)
                for step in 0...60 {
                    let t=CGFloat(step)/60
                    let width=metrics.strip.width+(end.width-metrics.strip.width)*t
                    let height=metrics.strip.height+(end.height-metrics.strip.height)*t
                    let box=CGRect(x:18,y:23,width:width,height:height)
                    let path=outline.path(in:box)
                    XCTAssertEqual(path.boundingRect.minX,box.minX,accuracy:0.01)
                    XCTAssertEqual(path.boundingRect.maxX,box.maxX,accuracy:0.01)
                    XCTAssertEqual(path.boundingRect.minY,box.minY,accuracy:0.01)
                    XCTAssertEqual(path.boundingRect.maxY,box.maxY,accuracy:0.01)
                    for i in 0..<4 {
                        let dx=chrome.groupPadding+CGFloat(i)*(chrome.toolButtonWidth+chrome.buttonSpacing)
                        let p=CGPoint(x:box.maxX-dx-chrome.toolButtonWidth/2,y:box.minY+metrics.strip.height/2)
                        XCTAssertTrue(path.contains(p))
                    }
                    if step==60 {
                        XCTAssertFalse(path.contains(CGPoint(x:box.minX+8,y:box.minY+12)))
                        XCTAssertTrue(path.contains(CGPoint(x:box.midX,y:box.minY+metrics.top+30)))
                    }
                }
            }
        }
    }

    func testOnlySettingsAreSubmittedAndExpandedMaterialIsOptional() {
        let settings=SearchSettings()
        XCTAssertEqual(settings.fields["readComments"] as? Bool,false)
        XCTAssertEqual(settings.fields["readImages"] as? Bool,false)
        XCTAssertNil(settings.fields["memo"])
        XCTAssertNil(settings.fields["query"])
    }
}
