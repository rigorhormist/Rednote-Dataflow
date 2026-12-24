import XCTest
@testable import DataFlow

final class CodexAccountTests:XCTestCase {
    private let callback="http://127.0.0.1:1455/auth/callback"
    private let personal=CodexStatus(available:true,logged:true,embedded:true,method:"chatgpt",personal:true)

    private func challenge(_ page:String="https://auth.openai.com/oauth/authorize",
                           redirect:String?=nil,extra:String="") throws -> CodexAuthorization {
        let target=try XCTUnwrap((redirect ?? callback).addingPercentEncoding(withAllowedCharacters:.alphanumerics))
        let data=try JSONSerialization.data(withJSONObject:["url":page+"?state=sample&redirect_uri="+target+extra])
        return try JSONDecoder().decode(CodexAuthorization.self,from:data)
    }

    func testOnlyOfficialPageWithOneLocalCallbackCanOpen() throws {
        XCTAssertEqual(try challenge().url.host,"auth.openai.com")
        XCTAssertEqual(try challenge("https://auth.openai.com:443/oauth/authorize",
                                     redirect:"http://localhost:65535/auth/callback").url.host,"auth.openai.com")
        for site in ["http://auth.openai.com","https://auth.openai.com.evil.invalid","https://chatgpt.com",
                     "https://auth.openai.com@evil.invalid","https://x:y@auth.openai.com","https://auth.openai.com:8443",
                     "https://%61uth.openai.com","file:///tmp/auth","data:text/html,foo"] {
            XCTAssertThrowsError(try challenge(site+"/oauth/authorize"))
        }
        XCTAssertThrowsError(try challenge("https://auth.openai.com/"))
        XCTAssertThrowsError(try challenge("https://auth.openai.com/oauth/authorize/redirect"))
        for target in ["","http://localhost/auth/callback","http://127.0.0.1:0/auth/callback",
                       "http://localhost:65536/auth/callback","https://localhost:1455/auth/callback",
                       "http://localhost.evil.invalid:1455/auth/callback","http://user@localhost:1455/auth/callback",
                       "http://localhost:1455/other","http://localhost:1455/auth/callback?x",
                       "http://localhost:1455/auth/callback#x"] {
            XCTAssertThrowsError(try challenge(redirect:target))
        }
        XCTAssertThrowsError(try challenge(extra:"#fragment"))
        XCTAssertThrowsError(try challenge(extra:"&redirect_uri=http://localhost:1455/auth/callback"))
        XCTAssertThrowsError(try challenge(extra:String(repeating:"x",count:8192)))
    }

    func testOnlyAnIndependentLoginCanBeSignedOut() throws {
        XCTAssertTrue(personal.canSignOut)
        let status=try JSONDecoder().decode(CodexStatus.self,from:Data(
            #"{"logged":true,"available":true,"method":"apiKey","personal":false,"embedded":true}"#.utf8))
        XCTAssertFalse(status.canSignOut)
        XCTAssertTrue(status.detail.contains("API"))
        XCTAssertFalse(CodexStatus(available:true,logged:false,embedded:true,method:"none",personal:true).canSignOut)
    }

    @MainActor func testLoginWaitsForMatchingAttemptAndNeverAuthenticatesImplicitly() async throws {
        var id="",calls=[String]()
        let status=try await CodexAuthorization.signIn(
            start:{ id=$0; calls.append("start"); return try self.challenge() },
            open:{ _ in calls.append("open"); return true },
            wait:{ XCTAssertEqual(id,$0); calls.append("wait"); return self.personal },
            cancel:{ _ in XCTFail("Successful authorization was cancelled") }
        )
        XCTAssertNotNil(UUID(uuidString:id))
        XCTAssertEqual(status,personal)
        XCTAssertEqual(calls,["start","open","wait"])
    }

    @MainActor func testBrowserFailureOrSharedLoginCancelsOnlyThisAttempt() async {
        for opened in [false,true] {
            var started="",cancelled=[String]()
            do {
                _=try await CodexAuthorization.signIn(
                    start:{ started=$0; return try self.challenge() },
                    open:{ _ in opened },
                    wait:{ _ in
                        XCTAssertTrue(opened)
                        return CodexStatus(available:true,logged:true,embedded:true,method:"chatgpt",personal:false)
                    },
                    cancel:{ cancelled.append($0) }
                )
                XCTFail("Unexpected login")
            } catch {
                XCTAssertTrue(error is FlowError)
            }
            XCTAssertEqual(cancelled,[started])
        }
    }

    @MainActor func testDismissalBeforeLinkDeliveryNeverOpensBrowser() async {
        var started="",cancelled=[String]()
        let task=Task { @MainActor in
            try await CodexAuthorization.signIn(
                start:{ id in
                    started=id
                    withUnsafeCurrentTask { $0?.cancel() }
                    return try self.challenge()
                },
                open:{ _ in XCTFail("Dismissed"); return false },
                wait:{ _ in XCTFail("Dismissed"); return self.personal },
                cancel:{ id in
                    XCTAssertFalse(Task.isCancelled)
                    cancelled.append(id)
                }
            )
        }
        do { _=try await task.value; XCTFail("Cancelled task completed") }
        catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertEqual(cancelled,[started])
    }

    @MainActor func testLateSuccessAfterSheetDismissalIsIgnored() async {
        var events=[String]()
        let task=Task { @MainActor in
            try await CodexAuthorization.signIn(
                start:{ _ in try self.challenge() },
                open:{ _ in events.append("open"); return true },
                wait:{ _ in
                    events.append("wait")
                    withUnsafeCurrentTask { $0?.cancel() }
                    return self.personal
                },
                cancel:{ _ in events.append("cancel") }
            )
        }
        do { _=try await task.value; XCTFail("Accepted a late response") }
        catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertEqual(events,["open","wait","cancel"])
    }
}
