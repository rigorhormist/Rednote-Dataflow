import Foundation
import ImageIO
import Vision

/// A one-job helper. The service passes a selected note's public URL components over
/// stdin. It has no account access and receives no filesystem path or arbitrary URL.
struct ReadRequest: Decodable {
    let id: String
    let token: String?
    let image: String?

    var url: URL? {
        guard id.utf8.count == 24, id.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { return nil }
        if let image {
            guard token == nil, image.utf8.count <= 4096,
                  var parts = URLComponents(string: image.hasPrefix("//") ? "https:" + image : image),
                  let host = parts.host?.lowercased(), host.hasSuffix(".xhscdn.com"),
                  host.utf8.allSatisfy({ (48...57).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 46 }),
                  parts.user == nil, parts.password == nil, parts.port == nil, parts.fragment == nil,
                  parts.scheme == "http" || parts.scheme == "https", !parts.path.isEmpty else { return nil }
            parts.scheme = "https"
            return parts.url
        }
        guard let token, !token.isEmpty, token.utf8.count <= 1024, !token.contains(where: { $0.isWhitespace }) else { return nil }
        var parts = URLComponents()
        parts.scheme = "https"
        parts.host = "www.xiaohongshu.com"
        parts.path = "/explore/" + id
        parts.queryItems = [URLQueryItem(name: "xsec_token", value: token), URLQueryItem(name: "xsec_source", value: "pc_search")]
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return parts.url
    }
}

struct Reply: Encodable {
    let state: String
    var text: String = ""
}

/// URLSession calls the delegate on a serial queue. Limit bytes after decompression,
/// even when a server omits Content-Length. No login, tracking cookies, disk cache
/// or cross-host redirects. A new process owns one transfer and is cancelled as a unit.
private final class Transfer: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let url: URL
    private let image: Bool
    private let limit: Int64
    private var data = Data()
    private var state = "error"
    private var finished: CheckedContinuation<(String, Data), Never>?

    init(_ url: URL, image: Bool) {
        self.url = url
        self.image = image
        self.limit = image ? 6_291_456 : 1_048_576
    }
    func load() async -> (String, Data) {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        config.timeoutIntervalForRequest = 4
        config.timeoutIntervalForResource = image ? 8 : 6
        let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        var request = URLRequest(url: url)
        request.setValue(image ? "image/*" : "text/html", forHTTPHeaderField: "Accept")
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        return await withCheckedContinuation { continuation in
            finished = continuation
            session.dataTask(with: request).resume()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let http = response as? HTTPURLResponse, http.url == url else { completionHandler(.cancel); return }
        let type = http.mimeType ?? ""
        if [401, 403, 429].contains(http.statusCode) { state = "restricted" }
        guard http.statusCode == 200, http.expectedContentLength <= limit,
              image ? ["image/jpeg", "image/png", "image/webp", "image/avif", "image/heic"].contains(type) : type == "text/html"
        else { completionHandler(.cancel); return }
        state = "ok"
        completionHandler(.allow)
    }
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard state == "ok" else { return }
        if self.data.count + data.count > limit { state = "error"; dataTask.cancel(); return }
        self.data.append(data)
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        session.finishTasksAndInvalidate()
        if state != "restricted", let error {
            state = (error as? URLError)?.code == .networkConnectionLost ? "lost" : "error"
        }
        finished?.resume(returning: (state, state == "ok" ? data : Data()))
        finished = nil
    }
}

enum PictureText {
    static func read(_ data: Data) -> String {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString:Any],
              let width = info[kCGImagePropertyPixelWidth] as? Int, let height = info[kCGImagePropertyPixelHeight] as? Int,
              (64...16384).contains(width), (64...16384).contains(height), width * height <= 56_000_000
        else { return "" }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways:true,
                                         kCGImageSourceThumbnailMaxPixelSize:2048,
                                         kCGImageSourceCreateThumbnailWithTransform:true]
        guard let picture = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return "" }
        let request = VNRecognizeTextRequest()
        request.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"]
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        do {
            try VNImageRequestHandler(cgImage: picture).perform([request])
            let lines: [String] = (request.results ?? []).compactMap { observation in
                guard let candidate = observation.topCandidates(1).first, candidate.confidence >= 0.5 else { return nil }
                return candidate.string
            }
            return String(lines.joined(separator:"\n").prefix(3600))
        } catch { return "" }
    }
}

@main enum ContentReader {
    static func main() async {
        let reply = await run()
        if let bytes = try? JSONEncoder().encode(reply) { FileHandle.standardOutput.write(bytes) }
    }
    static func run() async -> Reply {
        guard let input = readLine(), input.utf8.count <= 16_384,
              let job = try? JSONDecoder().decode(ReadRequest.self, from: Data(input.utf8)),
              let url = job.url else { return Reply(state:"error") }
        let image = job.image != nil
        var (state, data) = await Transfer(url, image:image).load()
        // One retry only for a dropped connection. Never retry a server refusal.
        if state == "lost" && !image {
            (state, data) = await Transfer(url, image:false).load()
        }
        guard state == "ok" else { return Reply(state:state) }
        if image { return Reply(state:"image", text:PictureText.read(data)) }
        guard let html = String(data:data, encoding:.utf8) else { return Reply(state:"error") }
        return Reply(state:"page", text:html)
    }
}
