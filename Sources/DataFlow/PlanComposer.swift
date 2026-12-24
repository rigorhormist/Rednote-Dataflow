import SwiftUI

struct PlanComposer:View {
    @ObservedObject var store:PlanLibrary
    @ObservedObject var scene:MapScene
    let plan:SavedPlan
    var compact=false
    var body:some View {
        HStack(spacing:12) {
            TextField(compact ? "写下行程偏好" : "写下偏好，例如多留半小时看海",text:Binding(get:{ plan.preference },set:{ value in
                store.edit { $0.preference=String(value.prefix(500)) }
            }),axis:.vertical)
                .textFieldStyle(.plain).font(.system(size:14.5))
                .lineLimit(1...3).accessibilityLabel("行程偏好")
            Button(store.trip==nil ? "Codex 审查" : "审查全程") { store.review() }.buttonStyle(CapsuleAction(primary:true,height:35))
                .fixedSize().keyboardShortcut(.return,modifiers:.command)
                .accessibilityIdentifier("plan.review")
                .disabled(scene.resolving || scene.routing)
                .help(scene.resolving || scene.routing ? "正在查询路线" :
                        store.trip==nil ? "交给 Codex 审查所选地点、时间和偏好" : "请 Codex 审查每天的时间、住宿和转场")
        }.padding(.leading,15).padding(.trailing,8).padding(.vertical,8)
            .background(.white.opacity(0.066),in:Capsule())
            .overlay { Capsule().strokeBorder(.white.opacity(0.29),lineWidth:0.8) }
    }
}
