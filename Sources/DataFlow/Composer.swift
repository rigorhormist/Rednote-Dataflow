import SwiftUI
import CoreImage.CIFilterBuiltins

struct WritingBox:View {
    let prompt:String
    @Binding var value:String
    let height:CGFloat
    init(_ prompt:String,value:Binding<String>,height:CGFloat) { self.prompt=prompt;_value=value;self.height=height }
    var body:some View {
        TextEditor(text:$value).scrollContentBackground(.hidden).font(.system(size:14.5)).lineSpacing(4)
            .padding(9).frame(height:height)
            .overlay(alignment:.topLeading) {
                if value.isEmpty { Text(prompt).foregroundStyle(Color.quiet).padding(.horizontal,14).padding(.vertical,10).allowsHitTesting(false) }
            }
            .background(.white.opacity(0.05),in:RoundedRectangle(cornerRadius:12))
            .overlay { RoundedRectangle(cornerRadius:12).strokeBorder(Color.separatorLine) }
            .accessibilityLabel(prompt)
    }
}

struct IncomingPanel:View {
    @EnvironmentObject private var ws:Workspace
    @State private var name=""
    @State private var incoming=""
    @State private var issue=""
    @State private var saving=false
    var body:some View {
        VStack(alignment:.leading,spacing:15) {
            PanelHeading("录入手机私信")
            TextField("联系人备注",text:$name).textFieldStyle(.plain).padding(11)
                .background(.white.opacity(0.06),in:RoundedRectangle(cornerRadius:11))
            WritingBox("粘贴收到的私信，请先去除敏感信息。",value:$incoming,height:152)
            if !issue.isEmpty { Text(issue).foregroundStyle(.orange) }
            HStack {
                Text("只在本机保存。").foregroundStyle(Color.quiet)
                Spacer()
                Text("\(incoming.count) / 1200").foregroundStyle(Color.quiet)
                Button("开始起草") {
                    saving=true
                    Task {
                        defer { saving=false }
                        do {
                            let d:Draft=try await ws.api.call("conversation",["name":name,"incoming":incoming])
                            ws.revision+=1
                            ws.panel = .composer(Recipient(d))
                        } catch { issue=message(error) }
                    }
                }.buttonStyle(CapsuleAction(primary:true))
                    .disabled(name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || name.count>50 ||
                              incoming.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || incoming.count>1200 || saving)
            }
        }.panelStyle(488)
    }
}

struct Composer:View {
    enum Step { case write, prompt, suggested, phone, confirm }
    let recipient:Recipient
    @EnvironmentObject private var ws:Workspace
    @State private var step:Step = .write
    @State private var text:String
    @State private var incoming:String
    @State private var instructions=""
    @State private var suggested=""
    @State private var preview:Preview?
    @State private var working=false
    @State private var feedback=""
    @State private var textQR=false
    @State private var showIncoming=false
    @State private var savedText:String
    @State private var savedIncoming:String
    @State private var discard=false
    init(recipient:Recipient) {
        self.recipient=recipient
        let body=recipient.draft?.body ?? "",quote=recipient.draft?.incoming ?? ""
        _text=State(initialValue:body)
        _incoming=State(initialValue:quote)
        _savedText=State(initialValue:body)
        _savedIncoming=State(initialValue:quote)
        _showIncoming=State(initialValue:!quote.isEmpty)
    }
    private var bodyText:String { text.trimmingCharacters(in:.whitespacesAndNewlines) }
    private var valid:Bool { !bodyText.isEmpty && text.count<=300 && incoming.count<=1200 }
    private var modified:Bool { text != savedText || incoming != savedIncoming }
    private var payload:[String:Any] {
        ["ref":recipient.ref,"dm":recipient.dm,"body":bodyText,"incoming":incoming]
    }
    private var title:String {
        switch step {
        case .write: recipient.label
        case .prompt: "用 Codex 起草"
        case .suggested: "Codex 建议"
        case .phone: "手机接续"
        case .confirm: "确认公开发送"
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:15) {
            HStack {
                if step != .write { IconButton("返回修改","chevron.left") { reset() } }
                Text(title).font(.system(size:20,weight:.semibold))
                Spacer()
                if working { ProgressView().controlSize(.small) }
                IconButton("关闭","xmark") { close() }.keyboardShortcut(.cancelAction)
            }
            HStack(spacing:9) {
                Avatar(person:recipient.author,size:31)
                Text(recipient.author.name).font(.system(size:14,weight:.semibold)).lineLimit(1)
                Text(recipient.title).lineLimit(1).foregroundStyle(Color.quiet)
                Spacer()
            }
            if !recipient.quote.isEmpty && step != .phone {
                Text(recipient.quote).foregroundStyle(Color.quiet).lineLimit(3).textSelection(.enabled)
            }
            switch step {
            case .write: writing
            case .prompt: prompt
            case .suggested: suggestion
            case .confirm: if let preview { confirmation(preview) }
            case .phone: phone
            }
            if !feedback.isEmpty { Text(feedback).foregroundStyle(Color.focusInk).lineSpacing(4) }
        }.disabled(working).panelStyle(564)
        .interactiveDismissDisabled(working || modified)
        .alert("保留这份草稿？",isPresented:$discard) {
            if valid {
                Button("存草稿") { perform { try await save();ws.panel=nil } }
            }
            Button("放弃本次修改",role:.destructive) { ws.panel=nil }
            Button("继续编辑",role:.cancel) {}
        }
    }

    @ViewBuilder private var writing:some View {
        if recipient.dm {
            DisclosureGroup("手机收到的消息",isExpanded:$showIncoming) {
                WritingBox("可选，请先去除敏感信息。",value:$incoming,height:78).padding(.top,6)
            }
        }
        if recipient.localOnly {
            WritingBox("编辑本机草稿",value:$text,height:132)
            HStack {
                Text("这份旧草稿可以编辑和复制。").foregroundStyle(Color.quiet)
                Spacer()
                Text("\(text.count) / 300").monospacedDigit().font(.caption).foregroundStyle(text.count>300 ? Color.orange : .quiet)
            }
            HStack(spacing:10) {
                Button(action:copy) { Text("复制内容").frame(width:94) }
                    .buttonStyle(CapsuleAction()).disabled(bodyText.isEmpty)
                Button { perform { try await save();feedback="草稿已保存到本机。" } } label: {
                    Text("存草稿").frame(width:94)
                }.buttonStyle(CapsuleAction(primary:true)).disabled(!valid)
            }.frame(maxWidth:.infinity)
        } else {
            WritingBox(recipient.dm ? "写私信，稍后用手机发送" : "写下公开回复，预览后再发送",value:$text,height:132)
            actions
        }
        if incoming.count>1200 { Text("来信最多 1200 字。").foregroundStyle(.orange) }
    }
    private var actions:some View {
        HStack(spacing:8) {
            Button { feedback="";step = .prompt } label: {
                Text("Codex 起草")
            }.buttonStyle(CapsuleAction()).disabled(text.count>300 || incoming.count>1200)
            if text.isEmpty,let opener=recipient.opener,!opener.isEmpty {
                Button("开场白") { text=opener }.buttonStyle(CapsuleAction(subtle:true))
            }
            Button("存草稿") { perform { try await save();feedback="草稿已保存到本机。" } }
                .buttonStyle(CapsuleAction(subtle:true)).disabled(!valid)
            IconButton("复制内容","doc.on.doc",size:14) { copy() }.disabled(bodyText.isEmpty)
            Spacer()
            Text("\(text.count) / 300").monospacedDigit().font(.caption).foregroundStyle(text.count>300 ? Color.orange : .quiet)
            Button(recipient.dm ? "手机接续" : "预览发送") {
                perform {
                    if recipient.dm {
                        try await save()
                        textQR=recipient.author.profile==nil
                        step = .phone
                    } else {
                        preview=try await ws.api.call("preview",["ref":recipient.ref,"body":bodyText])
                        step = .confirm
                    }
                }
            }.buttonStyle(CapsuleAction(primary:true)).disabled(!valid)
        }
    }
    @ViewBuilder private var prompt:some View {
        WritingBox("补充要求，例如先给一条排查建议。",value:$instructions,height:110)
        Text(recipient.dm ? "笔记、粘贴的私信和草稿会交给 Codex。请先去除敏感信息。" :
             "笔记、相关评论和草稿会交给 Codex。生成的建议可以继续修改。")
            .foregroundStyle(Color.quiet).lineSpacing(4)
        HStack {
            Button("取消") { reset() }.buttonStyle(CapsuleAction())
            Spacer()
            Button("生成建议") {
                perform {
                    var values=payload
                    values["instruction"]=instructions
                    let response:Suggestion=try await ws.api.call("suggest",values)
                    suggested=response.body; step = .suggested
                }
            }.buttonStyle(CapsuleAction(primary:true)).disabled(instructions.count>600)
        }
    }
    @ViewBuilder private var suggestion:some View {
        Text(suggested).textSelection(.enabled).font(.system(size:15)).lineSpacing(5)
        HStack {
            Button("保留原稿") { reset() }.buttonStyle(CapsuleAction())
            Spacer()
            Button("采用建议") { text=suggested;reset() }.buttonStyle(CapsuleAction(primary:true))
        }
    }
    @ViewBuilder private func confirmation(_ review:Preview) -> some View {
        Line()
        Text("小红书账号  "+review.account).foregroundStyle(Color.quiet)
        Text(modeLabel(review.mode)+"给 "+review.author).fontWeight(.medium)
        Text(review.title).lineLimit(3)
        if !review.quote.isEmpty {
            ScrollView { Text(review.quote).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading) }
                .frame(maxHeight:60).foregroundStyle(Color.quiet)
        }
        Text(review.body).font(.system(size:15)).lineSpacing(4).textSelection(.enabled)
        Text("这条内容将公开显示。请核对账号、对象和正文。").foregroundStyle(Color.quiet)
        HStack {
            Button("返回修改") { reset() }.buttonStyle(CapsuleAction())
            Spacer()
            Button("确认公开发送") {
                guard !recipient.dm,preview?.ticket==review.ticket else { return }
                perform {
                    do {
                        let sent:Submission=try await ws.api.call("send",["ticket":review.ticket])
                        guard sent.status=="submitted" else { throw FlowError("请到原帖核实提交结果。") }
                        ws.revision+=1;ws.panel=nil;ws.notify("已提交，请在原帖核对。")
                    } catch {
                        reset()
                        throw error
                    }
                }
            }.buttonStyle(CapsuleAction(primary:true))
        }
    }
    @ViewBuilder private var phone:some View {
        if let url=recipient.author.profile {
            Picker("二维码",selection:$textQR) {
                Text("作者主页").tag(false)
                Text("私信文字").tag(true)
            }.pickerStyle(.segmented).labelsHidden()
            code(textQR ? bodyText : url.absoluteString)
        } else { code(bodyText) }
        Text(textQR ? "用手机相机扫码复制文字，在小红书核对收件人后发送。二维码含有私信内容，请勿分享。" :
             "用手机相机扫码打开作者主页，在小红书里点「私信」。")
            .lineSpacing(4).foregroundStyle(Color.quiet)
        HStack {
            Button("复制文案") { copy() }.buttonStyle(CapsuleAction())
            Spacer()
            Button("完成") { ws.panel=nil }.buttonStyle(CapsuleAction(primary:true))
        }
    }
    @ViewBuilder private func code(_ value:String) -> some View {
        if let cg=Self.qr(value) {
            Image(decorative:cg,scale:1).resizable().interpolation(.none).frame(width:242,height:242)
                .padding(17).background(.white,in:RoundedRectangle(cornerRadius:12))
                .frame(maxWidth:.infinity).accessibilityLabel("接续二维码")
        } else { Text("暂时无法生成二维码，请复制文案。") }
    }
    static func qr(_ value:String) -> CGImage? {
        let filter=CIFilter.qrCodeGenerator()
        filter.message=Data(value.utf8)
        filter.correctionLevel="M"
        guard let image=filter.outputImage else { return nil }
        return CIContext().createCGImage(image,from:image.extent)
    }
    private func reset() { feedback="";preview=nil;step = .write }
    private func close() {
        if modified { discard=true } else { ws.panel=nil }
    }
    private func perform(_ operation:@escaping @MainActor () async throws -> Void) {
        guard !working else { return }
        feedback="";working=true
        Task {
            defer { working=false }
            do { try await operation() } catch { feedback=message(error) }
        }
    }
    private func save() async throws {
        try await ws.api.ok("draft",payload)
        savedText=text;savedIncoming=incoming;ws.revision+=1
    }
    private func copy() {
        let board=NSPasteboard.general
        board.clearContents()
        feedback=board.setString(bodyText,forType:.string) ? "已复制。" : "请手动选择文字复制。"
    }
}
