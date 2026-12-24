import SwiftUI
import ImageIO
import UniformTypeIdentifiers

/// Accept only a small inline image. A login challenge must never go through the
/// network image loader, thumbnail cache, pasteboard or saved workspace.
enum LoginCode:Decodable {
    case logged
    case scan(CGImage, expires:ContinuousClock.Instant)

    private enum Keys:String,CodingKey { case logged, image, expires }

    init(from decoder:Decoder) throws {
        let fields=try decoder.container(keyedBy:Keys.self)
        if try fields.decodeIfPresent(Bool.self,forKey:.logged)==true {
            self = .logged
            return
        }
        let seconds=try fields.decode(Int.self,forKey:.expires)
        let image=try fields.decode(String.self,forKey:.image)
        let formats=["data:image/png;base64,":UTType.png, "data:image/jpeg;base64,":UTType.jpeg]
        guard (1...600).contains(seconds), image.utf8.count<=1_048_576,
              let format=formats.first(where:{image.hasPrefix($0.key)}),
              let data=Data(base64Encoded:String(image.dropFirst(format.key.count))),
              let source=CGImageSourceCreateWithData(data as CFData,nil),CGImageSourceGetCount(source)==1,
              CGImageSourceGetType(source) as String? == format.value.identifier,
              let info=CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [CFString:Any],
              let width=info[kCGImagePropertyPixelWidth] as? Int,let height=info[kCGImagePropertyPixelHeight] as? Int,
              (32...2048).contains(width),(32...2048).contains(height),
              let bitmap=CGImageSourceCreateImageAtIndex(source,0,nil) else {
            throw FlowError("登录码不可用，请重新获取。")
        }
        self = .scan(bitmap,expires:.now.advanced(by:.seconds(seconds)))
    }

    static let expired="登录码已过期。已扫码可检查状态。"

    /// Keep the current image during a brief outage. Polls never issue a second code.
    @MainActor func confirm(every interval:Duration = .seconds(5), reconnecting:(Bool)->Void = { _ in },
                            status:(Bool) async throws -> Account) async throws -> Account {
        guard case let .scan(_,deadline)=self else { return try await status(false) }
        var failures=0
        while ContinuousClock.now<deadline {
            try await Task.sleep(until:min(deadline,.now.advanced(by:interval)),clock:.continuous)
            guard ContinuousClock.now<deadline else { break }
            do {
                let account=try await status(true)
                try Task.checkCancellation()
                guard ContinuousClock.now<deadline else { break }
                if account.logged { return account }
                if failures>0 { failures=0; reconnecting(false) }
            } catch {
                try Task.checkCancellation()
                failures+=1
                guard failures<3, !(error is CancellationError), (error as? URLError)?.code != .cancelled else { throw error }
                reconnecting(true)
            }
        }
        throw FlowError(Self.expired)
    }
}

// Native adaptation of Paradev's IntegrationRow. See Resources/Paradev-LICENSE.txt.
// The sheet owns the lifetime of both login flows. Only one can be in progress.
enum AccountOperation:Equatable {
    case checkNotes, scan, checkCodex, authorize, signOut
    var isNotes:Bool { self == .checkNotes || self == .scan }
}

enum ConnectionState:Equatable {
    case checking, pending, signedOut, connected, unavailable, scanning, authorizing, signingOut
    init(notes:Account?) {
        guard let notes else { self = .pending; return }
        if notes.logged { self = .connected }
        else if notes.state == .saved || notes.state == .unknown { self = .pending }
        else { self = .signedOut }
    }
    init(codex:CodexStatus?) {
        guard let codex else { self = .pending; return }
        self = !codex.available ? .unavailable : codex.logged ? .connected : .signedOut
    }
    var label:String {
        switch self {
        case .checking:"检查中"
        case .pending:"待确认"
        case .signedOut:"未登录"
        case .connected:"已登录"
        case .unavailable:"不可用"
        case .scanning:"待扫码"
        case .authorizing:"授权中"
        case .signingOut:"退出中"
        }
    }
    var color:Color {
        switch self {
        case .connected:Color(rgb:0x64cc99)
        case .pending,.unavailable:Color(rgb:0xe4b270)
        case .signedOut:.white.opacity(0.33)
        default:.focusInk
        }
    }
}

extension Service {
    func localAccounts() async -> (Account?,CodexStatus?) {
        async let notes:Account? = try? call("status",["localOnly":true,"includeState":true])
        async let codex:CodexStatus? = try? call("codexStatus")
        return await (notes,codex)
    }
}

private enum AccountBrand:String {
    case notes="Xiaohongshu", codex="Codex"
    var name:String { self == .notes ? "小红书" : "Codex" }
    private static let marks=Dictionary(uniqueKeysWithValues:[Self.notes,.codex].compactMap { brand -> (Self,NSImage)? in
        guard let url=Bundle.main.url(forResource:brand.rawValue,withExtension:"svg"),
              let image=NSImage(contentsOf:url) else { return nil }
        return (brand,image)
    })
    @ViewBuilder var mark:some View {
        if let image=Self.marks[self] {
            Image(nsImage:image).renderingMode(.template).resizable().scaledToFit()
            .foregroundStyle(self == .notes ? Color(rgb:0xff2442) : .white)
            .frame(width:self == .notes ? 42 : 28,height:self == .notes ? 42 : 28)
            .frame(width:42,height:34)
            .accessibilityHidden(true)
        }
    }
}

private struct ConnectionRow<Actions:View>:View {
    let brand:AccountBrand
    let subtitle:String
    let state:ConnectionState
    @ViewBuilder let actions:()->Actions

    var body:some View {
        HStack(spacing:12) {
            brand.mark
            VStack(alignment:.leading,spacing:4) {
                Text(brand.name).font(.system(size:14.5,weight:.semibold))
                Text(subtitle).font(.system(size:12.5)).foregroundStyle(Color.quiet)
                    .lineLimit(1).truncationMode(.tail).help(subtitle)
            }.frame(maxWidth:.infinity,alignment:.leading)
            HStack(spacing:7) {
                if state == .checking || state == .signingOut {
                    ProgressView().controlSize(.mini).accessibilityHidden(true)
                } else {
                    Circle().fill(state.color).frame(width:7,height:7)
                }
                Text(state.label).font(.system(size:12.5)).foregroundStyle(.white.opacity(0.78))
            }.fixedSize().frame(width:66,alignment:.leading)
            actions()
        }.padding(.vertical,15).accessibilityElement(children:.contain)
    }
}

/// Keep login, cancellation and menu controls on the same trailing axis.
private struct AccountActionLabel:View {
    let title:String
    var menu=false
    @Environment(\.isEnabled) private var enabled
    @State private var hover=false
    var body:some View {
        HStack(spacing:6) {
            Text(title).lineLimit(1).font(.system(size:13,weight:.medium))
            if menu { Image(systemName:"chevron.down").font(.system(size:10,weight:.medium)) }
        }
        .frame(width:110,height:32)
        .foregroundStyle(.white.opacity(enabled ? 0.96 : 0.42))
        .background(.white.opacity(hover && enabled ? 0.12 : 0.045),in:RoundedRectangle(cornerRadius:8))
        .overlay { RoundedRectangle(cornerRadius:8).strokeBorder(.white.opacity(enabled ? 0.15 : 0.08)) }
        .contentShape(Rectangle())
        .onHover { hover=$0 }
    }
}

private struct AccountAction:View {
    let title:String
    let action:()->Void
    init(_ title:String,action:@escaping ()->Void) { self.title=title;self.action=action }
    var body:some View {
        Button(action:action) { AccountActionLabel(title:title) }.buttonStyle(.plain)
    }
}

struct AccountPanel:View {
    @EnvironmentObject private var ws:Workspace
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var operation:AccountOperation?
    @State private var challenge:LoginCode?
    @State private var authorization:URL?
    @State private var reconnecting=false
    @State private var confirmLogout=false
    @State private var noteMessage=""
    @State private var codexMessage=""
    @State private var started=ContinuousClock.now

    var body:some View {
        VStack(alignment:.leading,spacing:0) {
            PanelHeading("账号管理").padding(.bottom,8)
            notes
            Line()
            codex
            Line()
            footer
        }
        .padding(.horizontal,24).padding(.top,16).padding(.bottom,18)
        .frame(width:520)
        .background(Color(rgb:0x1d1d1f))
        .overlay {
            ConcentricRectangle(corners:.concentric(minimum:.fixed(12)))
                .stroke(.white.opacity(0.105),lineWidth:1).padding(0.5)
                .allowsHitTesting(false)
        }
        .animation(WorkspaceMotion.selection(reduced),value:operation)
        .animation(WorkspaceMotion.selection(reduced),value:challenge != nil)
        .alert("退出 DataFlow 中的 ChatGPT 账号？",isPresented:$confirmLogout) {
            Button("取消",role:.cancel) {}
            Button("退出登录",role:.destructive) { begin(.signOut) }
        } message: {
            Text("仅退出 DataFlow 的独立登录。若本机 Codex 已登录，之后将沿用本机账号。")
        }
        .task {
            let initialLoad=started
            let accounts=await ws.api.localAccounts()
            guard !Task.isCancelled,operation==nil,started==initialLoad else { return }
            ws.account=accounts.0
            ws.codex=accounts.1
        }
        .task(id:operation) {
            if let operation { await run(operation) }
        }
        .onDisappear { challenge=nil; authorization=nil }
    }

    private var noteState:ConnectionState {
        if operation == .checkNotes { return .checking }
        if operation == .scan { return challenge == nil ? .checking : .scanning }
        return ConnectionState(notes:ws.account)
    }

    private var noteDescription:String {
        if operation == .scan { return challenge == nil ? "正在准备登录码" : "在手机上确认后自动更新" }
        if operation == .checkNotes { return "正在确认本机登录状态" }
        if let account=ws.account,account.logged,!account.name.isEmpty { return account.name }
        if ws.account?.state == .saved { return "本机有登录记录，请检查状态" }
        return "搜索、阅读和回复笔记"
    }

    @ViewBuilder private var notes:some View {
        ConnectionRow(brand:.notes,
                      subtitle:noteDescription,state:noteState) {
            if operation?.isNotes==true {
                AccountAction(challenge==nil ? "取消" : "收起二维码") { stop() }
                    .keyboardShortcut(".",modifiers:.command)
            } else {
                let check=(noteState == .connected || noteState == .pending) && noteMessage.isEmpty
                AccountAction(check ? "检查状态" : "扫码登录") { begin(check ? .checkNotes : .scan) }
                    .disabled(operation != nil)
                    .accessibilityIdentifier("accounts.notes")
            }
        }
        if case let .scan(image,deadline)=challenge {
            scan(image,until:deadline)
        } else if operation?.isNotes==true {
            progress(operation == .scan ? "正在获取登录码" : "正在检查状态")
        } else if !noteMessage.isEmpty {
            HStack(spacing:8) {
                Text(noteMessage).font(.system(size:12.5)).foregroundStyle(.orange)
                    .fixedSize(horizontal:false,vertical:true)
                Spacer()
                Button("检查状态") { begin(.checkNotes) }
                    .buttonStyle(CapsuleAction(subtle:true,height:28)).disabled(operation != nil)
            }.padding(.bottom,10)
        }
    }

    private func scan(_ image:CGImage,until deadline:ContinuousClock.Instant)->some View {
        HStack(spacing:20) {
            Image(decorative:image,scale:1).resizable().interpolation(.none).scaledToFit()
                .frame(width:160,height:160).padding(9)
                .background(.white,in:RoundedRectangle(cornerRadius:10))
                .accessibilityLabel("小红书登录二维码").privacySensitive()
            VStack(alignment:.leading,spacing:9) {
                Text("用小红书 App 扫码").font(.system(size:15,weight:.semibold))
                Text(reconnecting ? "连接中断，正在重试" : "打开手机上的扫一扫，扫码后确认登录。")
                    .font(.system(size:13)).lineSpacing(4).foregroundStyle(Color.quiet)
                    .fixedSize(horizontal:false,vertical:true)
                TimelineView(.periodic(from:.now,by:1)) { _ in
                    Text("剩余 \(max(0,ContinuousClock.now.duration(to:deadline).components.seconds)) 秒")
                        .font(.system(size:12.5)).monospacedDigit().foregroundStyle(Color.quiet)
                }
            }.frame(maxWidth:.infinity,alignment:.leading)
        }
        .padding(14).background(.white.opacity(0.04),in:RoundedRectangle(cornerRadius:14))
        .overlay { RoundedRectangle(cornerRadius:14).strokeBorder(.white.opacity(0.08)) }
        .padding(.bottom,14)
        .task(id:deadline) {
            do { try await Task.sleep(until:deadline,clock:.continuous) }
            catch { return }
            guard !Task.isCancelled else { return }
            stop()
            noteMessage=LoginCode.expired
        }
    }

    private var codexState:ConnectionState {
        switch operation {
        case .checkCodex:return .checking
        case .authorize:return .authorizing
        case .signOut:return .signingOut
        default:return ConnectionState(codex:ws.codex)
        }
    }

    @ViewBuilder private var codex:some View {
        ConnectionRow(brand:.codex,
                      subtitle:ws.codex?.description ?? "分析笔记、起草回复和审查行程",state:codexState) {
            if operation == .authorize {
                AccountAction("取消登录") { stop() }.keyboardShortcut(".",modifiers:.command)
            } else if let status=ws.codex,status.logged {
                Menu {
                    Button("检查状态") { begin(.checkCodex) }
                    Divider()
                    if status.canSignOut {
                        Button("退出登录…",role:.destructive) { confirmLogout=true }.disabled(ws.busy)
                    } else {
                        Button("单独登录 ChatGPT…") { begin(.authorize) }.disabled(ws.busy)
                    }
                } label: {
                    AccountActionLabel(title:"管理",menu:true)
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).frame(width:110,height:32)
                .disabled(operation != nil).accessibilityLabel("管理 Codex 账号")
            } else {
                let canLogin=ws.codex?.available==true
                AccountAction(canLogin ? "登录 ChatGPT" : "检查状态") {
                    begin(canLogin ? .authorize : .checkCodex)
                }.disabled(operation != nil || (canLogin && ws.busy))
                    .accessibilityIdentifier("accounts.codex")
            }
        }
        if operation == .authorize {
            HStack(spacing:12) {
                ProgressView().controlSize(.small)
                Text(authorization==nil ? "正在准备登录" : "请在浏览器完成授权，随后会自动确认。")
                    .font(.system(size:13)).fixedSize(horizontal:false,vertical:true)
                Spacer(minLength:0)
                if let authorization {
                    AccountAction("重新打开") {
                        if !NSWorkspace.shared.open(authorization) {
                            stop()
                            codexMessage="无法打开浏览器，请检查默认浏览器后重试。"
                        }
                    }
                }
            }.padding(12).background(.white.opacity(0.05),in:RoundedRectangle(cornerRadius:12))
                .padding(.bottom,14)
        } else if !codexMessage.isEmpty {
            Text(codexMessage).foregroundStyle(.orange).font(.system(size:12.5))
                .fixedSize(horizontal:false,vertical:true).padding(.bottom,12)
        }
    }

    private var footer:some View {
        HStack(spacing:10) {
            Image(systemName:"info.circle").accessibilityHidden(true)
            Text(ws.busy ? "搜索结束后可切换 Codex 账号。" :
                    ws.codex?.detail ?? CodexStatus.searchHint)
                .lineSpacing(3).fixedSize(horizontal:false,vertical:true)
            Spacer(minLength:0)
            if ws.codex?.logged==true && (ws.tool == .settings || ws.settings.direct) {
                Button(ws.tool == .settings ? "选用 Codex 并返回" : "使用 Codex 搜索") {
                    ws.panel=nil
                    if ws.tool == .settings { ws.codexSelection+=1 }
                    else { ws.changeMode("codex") }
                }.buttonStyle(CapsuleAction(primary:true,height:32))
                    .disabled(operation != nil || ws.busy)
            }
        }.font(.system(size:12.5)).foregroundStyle(Color.quiet).padding(.top,15)
    }

    private func progress(_ text:String)->some View {
        HStack(spacing:7) {
            Text(text)
            TimelineView(.periodic(from:.now,by:1)) { _ in
                Text("\(started.duration(to:.now).components.seconds) 秒").monospacedDigit()
            }
        }.font(.system(size:12.5)).foregroundStyle(Color.quiet).padding(.bottom,12)
    }

    private func begin(_ next:AccountOperation) {
        guard operation==nil else { return }
        if next.isNotes { noteMessage="" } else { codexMessage="" }
        started = .now
        operation=next
    }

    private func stop() {
        challenge=nil
        authorization=nil
        reconnecting=false
        operation=nil
    }

    private func checkStatus(polling:Bool) async throws -> Account {
        try await ws.api.call("status",["refresh":true,"polling":polling])
    }

    private func run(_ action:AccountOperation) async {
        let api=ws.api
        do {
            if action.isNotes {
                let account:Account
                if action == .scan {
                    let code:LoginCode=try await api.call("loginCode")
                    try Task.checkCancellation()
                    challenge=code
                    account=try await code.confirm(reconnecting:{ reconnecting=$0 },status:checkStatus)
                } else {
                    account=try await checkStatus(polling:false)
                }
                try Task.checkCancellation()
                ws.account=account
            } else {
                let status:CodexStatus
                if action == .authorize {
                    status=try await CodexAuthorization.signIn(
                        start:{ try await api.call("codexLogin",["id":$0]) },
                        open:{ authorization=$0; return NSWorkspace.shared.open($0) },
                        wait:{ try await api.call("codexWait",["id":$0]) },
                        cancel:{ try? await api.ok("codexCancel",["id":$0]) }
                    )
                } else {
                    status=try await api.call(action == .signOut ? "codexLogout" : "codexStatus")
                }
                try Task.checkCancellation()
                ws.codex=status
            }
        } catch {
            guard !Task.isCancelled else { return }
            if action.isNotes {
                ws.account=nil
                noteMessage=message(error)
            } else {
                if action == .checkCodex { ws.codex=nil }
                codexMessage=message(error)
            }
        }
        stop()
    }
}
