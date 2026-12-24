import AppKit
import XCTest
@testable import DataFlow

final class AccountLoginTests:XCTestCase {
    private func decode(_ image:String,expires:Int=30) throws -> LoginCode {
        let data=try JSONSerialization.data(withJSONObject:["image":image,"expires":expires])
        return try JSONDecoder().decode(LoginCode.self,from:data)
    }

    private func inlineImage(jpeg:Bool=false) throws -> String {
        let bitmap=try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:80,pixelsHigh:80,bitsPerSample:8,
                                                 samplesPerPixel:1,hasAlpha:false,isPlanar:false,colorSpaceName:.deviceWhite,
                                                 bytesPerRow:0,bitsPerPixel:0))
        let bytes=try XCTUnwrap(bitmap.representation(using:jpeg ? .jpeg : .png,properties:[:]))
        return (jpeg ? "data:image/jpeg;base64," : "data:image/png;base64,")+bytes.base64EncodedString()
    }

    func testLoginCodeAcceptsOnlyShortLivedInlinePNGOrJPEG() throws {
        let png=try inlineImage()
        guard case let .scan(bitmap,deadline)=try decode(png) else { return XCTFail("Expected login image") }
        XCTAssertEqual(bitmap.width,80)
        XCTAssertGreaterThan(deadline,ContinuousClock.now)
        XCTAssertNoThrow(try decode(inlineImage(jpeg:true)))
        XCTAssertThrowsError(try decode(png.replacingOccurrences(of:"image/png",with:"image/jpeg")))
        for value in ["","https://example.org/poster.png","data:image/png;base64,ZGF0YQ==",
                      "file:///tmp/qr.png",png+String(repeating:"a",count:1_048_576)] {
            XCTAssertThrowsError(try decode(value))
        }
        for invalid in [-1,0,601] { XCTAssertThrowsError(try decode(png,expires:invalid)) }
    }

    @MainActor func testAlreadyLoggedChecksStatusOnceWithoutPolling() async throws {
        let code=try JSONDecoder().decode(LoginCode.self,from:Data(#"{"logged":true}"#.utf8))
        var checks=[Bool]()
        let account=try await code.confirm { polling in
            checks.append(polling)
            return Account(logged:true,name:"测试账号")
        }
        XCTAssertTrue(account.logged)
        XCTAssertEqual(checks,[false])
    }

    @MainActor func testPollingIsSerialAndStopsAfterFirstSuccess() async throws {
        let code=try decode(inlineImage())
        var count=0,active=0
        let account=try await code.confirm(every:.milliseconds(1)) { polling in
            XCTAssertTrue(polling)
            XCTAssertEqual(active,0)
            active+=1
            try await Task.sleep(for:.milliseconds(3))
            count+=1
            active-=1
            return Account(logged:count==2,name:"")
        }
        XCTAssertTrue(account.logged)
        XCTAssertEqual(count,2)
    }

    @MainActor func testOneInterruptedStatusCheckKeepsTheSameCode() async throws {
        let code=try decode(inlineImage())
        var checks=0,offline=[Bool]()
        let account=try await code.confirm(every:.milliseconds(1), reconnecting:{ offline.append($0) }) { polling in
            XCTAssertTrue(polling)
            checks+=1
            if checks==1 { throw URLError(.networkConnectionLost) }
            return Account(logged:checks==3,name:"测试")
        }
        XCTAssertTrue(account.logged)
        XCTAssertEqual(checks,3)
        XCTAssertEqual(offline,[true,false])
    }

    @MainActor func testPersistentDisconnectIsBoundedAndCancellationIsImmediate() async throws {
        let code=try decode(inlineImage())
        for error in [URLError(.notConnectedToInternet),URLError(.cancelled)] {
            var checks=0
            do {
                _=try await code.confirm(every:.milliseconds(1)) { _ in
                    checks+=1
                    throw error
                }
                XCTFail("Expected error")
            } catch let received as URLError {
                XCTAssertEqual(received.code,error.code)
            }
            XCTAssertEqual(checks,error.code == .cancelled ? 1 : 3)
        }
    }

    @MainActor func testAResponseAfterExpiryDoesNotRestoreTheCode() async throws {
        guard case let .scan(bitmap,_)=try decode(inlineImage()) else { return XCTFail("Expected login image") }
        let code=LoginCode.scan(bitmap,expires:.now.advanced(by:.milliseconds(12)))
        do {
            _=try await code.confirm(every:.milliseconds(1)) { _ in
                try await Task.sleep(for:.milliseconds(25))
                return Account(logged:true,name:"测试")
            }
            XCTFail("Expected expiry")
        } catch let error as FlowError {
            XCTAssertEqual(error.error,LoginCode.expired)
        }
    }

    @MainActor func testExpiredOrDismissedCodeStopsBeforeNextCheck() async throws {
        guard case let .scan(image,_)=try decode(inlineImage()) else { return XCTFail("Expected login image") }
        let expired=LoginCode.scan(image,expires:.now)
        do {
            _=try await expired.confirm { _ in XCTFail("Expired code queried"); return Account(logged:false,name:"") }
            XCTFail("Expected expiry")
        } catch let error as FlowError {
            XCTAssertEqual(error.error,LoginCode.expired)
        }
        let challenge=LoginCode.scan(image,expires:.now.advanced(by:.seconds(20)))
        let task=Task {
            try await challenge.confirm { _ in XCTFail("Dismissed panel queried"); return Account(logged:false,name:"") }
        }
        task.cancel()
        do { _=try await task.value; XCTFail("Expected cancellation") }
        catch is CancellationError {}
    }
}
