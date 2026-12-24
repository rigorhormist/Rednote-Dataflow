import Foundation

/// A read-only preview of the public share metadata of the single note the user opened.
/// It cannot supply a recipient, a comment, or evidence for a Codex window.
struct NotePreview: Sendable {
    let text:String
    let photos:[String]
    let video:String?

    static func accepts(_ url:URL, id:String) -> Bool {
        id.count==24 && id.allSatisfy { $0.isASCII && $0.isHexDigit } &&
        url.scheme=="https" && url.host=="www.xiaohongshu.com" &&
        url.user==nil && url.password==nil && url.port==nil &&
        url.path=="/explore/"+id
    }
    private static func media(_ raw:String) -> String? {
        let raw=raw.hasPrefix("//") ? "https:"+raw : raw
        guard var url=URLComponents(string:raw),
              url.scheme=="http" || url.scheme=="https",
              url.host?.hasSuffix(".xhscdn.com")==true,
              url.user==nil,url.password==nil,url.port==nil else { return nil }
        url.scheme="https"
        return url.url?.absoluteString
    }

    private static let tags=try! NSRegularExpression(pattern:#"<meta\s+[^<>]{1,16384}>"#,options:.caseInsensitive)
    private static let attributes=try! NSRegularExpression(pattern:#"\s(property|content)\s*=\s*(?:"([^"]*)"|'([^']*)')"#,options:.caseInsensitive)
    private static let entities=try! NSRegularExpression(pattern:#"&(amp|lt|gt|quot|apos|nbsp|#\d{1,7}|#[xX][0-9A-Fa-f]{1,6});"#)
    private static func plain(_ source:String) -> String {
        let s=source as NSString
        let text=NSMutableString(string:source)
        let known=["amp":"&","quot":"\"","lt":"<","gt":">","apos":"'","nbsp":" "]
        for m in entities.matches(in:source,range:NSRange(location:0,length:s.length)).reversed() {
            let key=s.substring(with:m.range(at:1))
            if let value=known[key] { text.replaceCharacters(in:m.range,with:value) }
            else {
                let hex=key.lowercased().hasPrefix("#x")
                if let code=UInt32(key.dropFirst(hex ? 2 : 1),radix:hex ? 16 : 10),let scalar=Unicode.Scalar(code) {
                    text.replaceCharacters(in:m.range,with:String(scalar))
                }
            }
        }
        return text as String
    }

    init?(html:String,id:String) {
        // No page script, body text or private state is parsed or executed.
        guard let end=html.range(of:"</head>",options:.caseInsensitive) else { return nil }
        let head=String(html[..<end.lowerBound])
        let ns=head as NSString
        var fields=[String:[String]]()
        for tag in Self.tags.matches(in:head,range:NSRange(location:0,length:ns.length)) {
            var values=[String:String]()
            for attr in Self.attributes.matches(in:head,range:tag.range) {
                let key=ns.substring(with:attr.range(at:1)).lowercased()
                let range=attr.range(at:2).location != NSNotFound ? attr.range(at:2) : attr.range(at:3)
                values[key]=ns.substring(with:range)
            }
            if let name=values["property"],let content=values["content"],
               ["og:url","og:description","og:image","og:video","og:video:url"].contains(name) {
                fields[name,default:[]].append(Self.plain(content))
            }
        }
        guard let links=fields["og:url"],links.count==1,let url=URL(string:links[0]),
              Self.accepts(url,id:id) else { return nil }
        text=String((fields["og:description"]?.first ?? "").prefix(5000))
            .replacingOccurrences(of:"[话题]#",with:" ").trimmingCharacters(in:.whitespacesAndNewlines)
        var seen=Set<String>()
        photos=Array((fields["og:image"] ?? []).compactMap(Self.media).filter { seen.insert($0).inserted }.prefix(32))
        video=(fields["og:video"] ?? fields["og:video:url"] ?? []).compactMap(Self.media).first
        if text.isEmpty && photos.isEmpty && video==nil { return nil }
    }
}

private final class PreviewDelegate:NSObject,URLSessionTaskDelegate {
    func urlSession(_ session:URLSession,task:URLSessionTask,
                    willPerformHTTPRedirection response:HTTPURLResponse,newRequest request:URLRequest,
                    completionHandler:@escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

actor LinkPreviews {
    static let shared=LinkPreviews()
    private let client:URLSession
    private var pending=[String:Task<NotePreview?,Never>]()
    private init() {
        let config=URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies=false
        config.httpCookieStorage=nil
        config.urlCredentialStorage=nil
        config.urlCache=nil
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        config.timeoutIntervalForRequest=3
        config.timeoutIntervalForResource=4
        config.httpMaximumConnectionsPerHost=2
        client=URLSession(configuration:config,delegate:PreviewDelegate(),delegateQueue:nil)
    }
    func load(_ link:String,id:String) async -> NotePreview? {
        guard let url=URL(string:link), NotePreview.accepts(url,id:id) else { return nil }
        if let work=pending[id] { return await work.value }
        let task=Task<NotePreview?,Never> { [client] in
            var request=URLRequest(url:url)
            request.setValue("text/html",forHTTPHeaderField:"Accept")
            do {
                let (stream,response)=try await client.bytes(for:request)
                guard let http=response as? HTTPURLResponse,http.statusCode==200,http.mimeType=="text/html",
                      http.url==url else { return nil }
                var head=[UInt8]()
                head.reserveCapacity(32768)
                let end=Array("</head>".utf8)
                for try await byte in stream {
                    if head.count>=262144 { return nil }
                    head.append(byte)
                    if byte==62 && head.suffix(end.count).elementsEqual(end) { break }
                }
                return NotePreview(html:String(decoding:head,as:UTF8.self),id:id)
            } catch { return nil }
        }
        pending[id]=task
        let item=await task.value
        pending[id]=nil
        return item
    }
}
