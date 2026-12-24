import XCTest
@testable import DataFlow

final class UnifiedAccountTests:XCTestCase {
    func testLocalNotesStateDistinguishesUnverifiedAndSignedOutAccounts() throws {
        let cases:[(String,Bool,ConnectionState)]=[
            ("saved",false,.pending),("unknown",false,.pending),
            ("missing",false,.signedOut),("checked",false,.signedOut),("checked",true,.connected)
        ]
        for (state,logged,expected) in cases {
            let fields:[String:Any]=["state":state,"logged":logged,"name":""]
            let data=try JSONSerialization.data(withJSONObject:fields)
            let account=try JSONDecoder().decode(Account.self,from:data)
            XCTAssertEqual(account.state?.rawValue,state)
            XCTAssertEqual(ConnectionState(notes:account),expected,state)
        }
        XCTAssertEqual(ConnectionState(notes:nil),.pending)
    }

    func testLiveNotesChecksStillAcceptResponsesWithoutLocalHints() throws {
        for logged in [true,false] {
            let fields:[String:Any]=["logged":logged,"name":""]
            let data=try JSONSerialization.data(withJSONObject:fields)
            let account=try JSONDecoder().decode(Account.self,from:data)
            XCTAssertNil(account.state)
            XCTAssertEqual(ConnectionState(notes:account),logged ? .connected : .signedOut)
        }
    }

    private let signedOut=CodexStatus(available:true,logged:false,embedded:true,method:"none",personal:false)

    func testCodexSignOutCanRevealAnExistingLocalLogin() {
        let personal=CodexStatus(available:true,logged:true,embedded:true,method:"chatgpt",personal:true)
        let unavailable=CodexStatus(available:false,logged:false,embedded:false,method:"none",personal:false)
        XCTAssertEqual(ConnectionState(codex:nil),.pending)
        XCTAssertEqual(ConnectionState(codex:unavailable),.unavailable)
        XCTAssertEqual(ConnectionState(codex:signedOut),.signedOut)
        XCTAssertFalse(signedOut.canSignOut)
        XCTAssertEqual(ConnectionState(codex:personal),.connected)
        XCTAssertTrue(personal.canSignOut)
        for method in ["chatgpt","apiKey"] {
            let local=CodexStatus(available:true,logged:true,embedded:false,method:method,personal:false)
            XCTAssertEqual(ConnectionState(codex:local),.connected)
            XCTAssertFalse(local.canSignOut)
        }
    }

    @MainActor private func workspace(mode:String) throws -> Workspace {
        // Even a regression that starts a request cannot reach the installed service.
        let endpoint=try XCTUnwrap(URL(string:"offline://account-tests"))
        let ws=Workspace(api:Service(endpoint:endpoint))
        ws.ready=true
        ws.account=Account(logged:true,name:"测试用户",state:.checked)
        ws.codex=signedOut
        ws.query="  对比便携咖啡机的使用反馈  "
        ws.settings.mode=mode
        ws.settings.limit=20
        return ws
    }

    @MainActor func testStartingWithoutCodexOpensAccountsAndPreservesInput() throws {
        let ws=try workspace(mode:"codex")
        let query=ws.query,settings=ws.settings
        ws.start()
        XCTAssertEqual(ws.panel?.id,Panel.account.id)
        XCTAssertFalse(ws.busy)
        XCTAssertEqual(ws.query,query)
        XCTAssertEqual(ws.settings,settings)
        XCTAssertEqual(ws.account?.logged,true)
    }

    @MainActor func testSwitchingToCodexWithoutAuthorizationPreservesKeywordMode() throws {
        let ws=try workspace(mode:"keyword")
        let query=ws.query,settings=ws.settings
        ws.changeMode("codex")
        XCTAssertEqual(ws.panel?.id,Panel.account.id)
        XCTAssertFalse(ws.busy)
        XCTAssertEqual(ws.query,query)
        XCTAssertEqual(ws.settings,settings)
        XCTAssertEqual(ws.account?.logged,true)
    }
}
