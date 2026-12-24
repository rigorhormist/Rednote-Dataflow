import SwiftUI

struct CodexStatus:Decodable,Equatable {
    let available,logged,embedded:Bool
    let method:String
    let personal:Bool

    var canSignOut:Bool { available && logged && personal }
    var description:String {
        guard available else { return "请检查 Codex 路径或重新安装应用" }
        guard logged else { return "分析笔记、起草回复和审查行程" }
        switch method {
        case "chatgpt":return personal ? "ChatGPT，仅用于 DataFlow" : "沿用本机的 ChatGPT 登录"
        case "apiKey":return "沿用本机的 API 密钥"
        default:return "使用本机的 Codex 账号"
        }
    }
    static let searchHint="关键词搜索只需登录小红书，分析笔记会使用 Codex 额度。"
    var detail:String {
        guard logged else { return Self.searchHint }
        if method=="apiKey" { return "分析、起草和审查按 API 用量计费。" }
        return "分析、起草和审查使用当前账号的 Codex 额度。"
    }
}

/// Keep the one-time authorization URL in this sheet only. Never render it,
/// persist it, or send it back to the service as a user-supplied URL.
struct CodexAuthorization:Decodable {
    let url:URL
    private enum Keys:String,CodingKey { case url }

    init(from decoder:Decoder) throws {
        let text=try decoder.container(keyedBy:Keys.self).decode(String.self,forKey:.url)
        guard text.utf8.count<=8192,text.utf8.allSatisfy({ (33...126).contains($0) }),
              let page=URLComponents(string:text,encodingInvalidCharacters:false),
              page.scheme=="https",page.user==nil,page.password==nil,page.fragment==nil,
              page.port==nil || page.port==443,
              page.percentEncodedHost=="auth.openai.com",page.percentEncodedPath=="/oauth/authorize",
              let redirects=page.queryItems?.filter({ $0.name=="redirect_uri" }),redirects.count==1,
              let raw=redirects.first?.value,let callback=URLComponents(string:raw,encodingInvalidCharacters:false),
              callback.scheme=="http",let local=callback.percentEncodedHost,["localhost","127.0.0.1"].contains(local),
              let port=callback.port,(1...65535).contains(port),raw=="http://\(local):\(port)/auth/callback",
              let valid=page.url else { throw FlowError("登录链接不可用，请重新登录。") }
        url=valid
    }

    @MainActor static func signIn(
        start:(String) async throws -> Self,
        open:(URL)->Bool,
        wait:(String) async throws -> CodexStatus,
        cancel:@escaping @MainActor (String) async -> Void
    ) async throws -> CodexStatus {
        let id=UUID().uuidString
        do {
            try Task.checkCancellation()
            let challenge=try await start(id)
            try Task.checkCancellation()
            guard open(challenge.url) else { throw FlowError("浏览器未能打开，请检查默认浏览器后重试。") }
            let status=try await wait(id)
            try Task.checkCancellation()
            guard status.canSignOut,status.method=="chatgpt" else {
                throw FlowError("尚未确认 ChatGPT 登录，请重新登录。")
            }
            return status
        } catch {
            // Closing the sheet cancels its URLSession task. Cleanup needs a
            // fresh task so that this specific login can still be cancelled.
            await Task { await cancel(id) }.value
            throw error
        }
    }
}
