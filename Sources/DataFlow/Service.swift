import Foundation

struct FlowError: LocalizedError, Decodable {
    let error: String
    var errorDescription: String? { error }
    init(_ message:String) { error=message }
}

/// The desktop process never receives the upstream authorization header or Codex credentials.
@MainActor
final class Service {
    private let endpoint: URL
    private let client: URLSession
    init(endpoint:URL=URL(string:"http://127.0.0.1:18082")!) {
        #if DEBUG
        if Bundle.main.bundleIdentifier=="studio.dataflow.review",
           let port=Int(ProcessInfo.processInfo.environment["DATAFLOW_REVIEW_PORT"] ?? ""),
           let local=URL(string:"http://127.0.0.1:\(port)") {
            self.endpoint=local
        } else {
            self.endpoint=endpoint
        }
        #else
        self.endpoint=endpoint
        #endif
        let configuration=URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies=false
        configuration.urlCache=nil
        configuration.connectionProxyDictionary=[:]
        configuration.timeoutIntervalForRequest=345
        client=URLSession(configuration:configuration)
    }

    func call<T: Decodable>(_ action:String, _ data:[String:Any]=[:], as type:T.Type=T.self) async throws -> T {
        var request=URLRequest(url:endpoint.appending(path:"api/"+action))
        request.httpMethod="POST"
        request.setValue("application/json",forHTTPHeaderField:"Content-Type")
        request.setValue(endpoint.absoluteString,forHTTPHeaderField:"Origin")
        request.setValue("1",forHTTPHeaderField:"X-DataFlow")
        request.httpBody=try JSONSerialization.data(withJSONObject:data)
        let (bytes,response)=try await client.data(for:request)
        guard (response as? HTTPURLResponse)?.statusCode==200 else {
            throw (try? JSONDecoder().decode(FlowError.self,from:bytes)) ?? FlowError("本机服务没有完成请求。")
        }
        do { return try JSONDecoder().decode(T.self,from:bytes) }
        catch { throw FlowError("无法读取本机服务返回的内容。") }
    }

    func ok(_ action:String, _ data:[String:Any]) async throws {
        let result:Acknowledgement=try await call(action,data)
        guard result.ok else { throw FlowError("未能确认操作结果。") }
    }

    func list<T: Decodable>(_ action:String, _ data:[String:Any]=[:]) async throws -> [T] {
        let result:ListResponse<T>=try await call(action,data)
        return result.items
    }

    func resume() async throws -> SearchState {
        do {
            let state:SearchState=try await call("resume")
            if endpoint.absoluteString == "http://127.0.0.1:18082" && state.localRuntime != 1 {
                throw FlowError("旧版后台仍在运行。请先等任务完成，退出旧版并运行「停止.command」，再打开新版。")
            }
            return state
        }
        catch let error as URLError where error.code == .cannotConnectToHost {
            guard endpoint.absoluteString == "http://127.0.0.1:18082" else { throw error }
            try await Self.launchHelper()
            return try await call("resume")
        }
    }

    private static func launchHelper() async throws {
        let process=Process()
        if let path=Bundle.main.object(forInfoDictionaryKey:"DataFlowServiceRoot") as? String {
            // Only a local Debug build has the path to a development interpreter.
            let root=URL(fileURLWithPath:path)
            process.executableURL=root.appending(path:".venv/bin/python")
            process.arguments=["-B",root.appending(path:"manage.py").path,"start"]
            process.currentDirectoryURL=root
        } else {
            let helper=Bundle.main.bundleURL.appending(path:"Contents/Helpers/DataFlowService.app/Contents/MacOS/DataFlowService")
            guard FileManager.default.isExecutableFile(atPath:helper.path) else {
                throw FlowError("缺少 DataFlow 搜索服务，请重新安装应用。")
            }
            process.executableURL=helper
            process.arguments=["--manage","start"]
            process.currentDirectoryURL=FileManager.default.homeDirectoryForCurrentUser
        }
        process.standardOutput=FileHandle.nullDevice
        process.standardError=FileHandle.nullDevice
        let status:Int32 = try await withCheckedThrowingContinuation { continuation in
            process.terminationHandler={ child in continuation.resume(returning:child.terminationStatus) }
            do { try process.run() } catch { continuation.resume(throwing:error) }
        }
        if status != 0 { throw FlowError("DataFlow 后台服务未启动。请检查本机服务目录。") }
    }
}

func message(_ error: Error) -> String {
    if let e=error as? FlowError { return e.error }
    if let urlError=error as? URLError, urlError.code == .timedOut { return "请求超时，请稍后重试。" }
    return "无法连接本机 DataFlow 服务。"
}
