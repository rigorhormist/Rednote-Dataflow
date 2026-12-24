import AppKit
import SwiftUI

extension Color {
    // The titlebar can sit on top of white photographs or bright maps.
    static let toolSupportingInk=Color.white.opacity(0.88)
}

enum WorkspaceTool:CaseIterable,Identifiable {
    case recent, layout, settings, more
    var id:Self { self }
    var name:String {
        switch self {
        case .recent:"搜索记录"
        case .layout:"布局"
        case .settings:"搜索设置"
        case .more:"更多"
        }
    }
    func symbol(_ placement:Placement)->String {
        switch self {
        case .recent:"clock.arrow.circlepath"
        case .layout:placement.symbol
        case .settings:"slider.horizontal.3"
        case .more:"ellipsis"
        }
    }
}

struct ToolMetrics:Equatable {
    let chrome:WindowChromeMetrics
    let available:CGFloat
    static let bleed:CGFloat=16
    var strip:CGSize { CGSize(width:chrome.toolsWidth,height:chrome.controlHeight) }
    var top:CGFloat { strip.height+8 }
    func size(_ tool:WorkspaceTool?)->CGSize {
        let body:CGSize
        switch tool {
        case .recent:body=CGSize(width:638,height:548)
        case .layout:body=CGSize(width:342,height:106)
        case .settings:body=CGSize(width:718,height:648)
        case .more:body=CGSize(width:222,height:136)
        case nil:return strip
        }
        return CGSize(width:body.width,height:top+min(body.height,max(330,available-38)))
    }
    var canvas:CGSize {
        let largest=size(.settings)
        return CGSize(width:largest.width+2*Self.bleed,height:largest.height+2*Self.bleed)
    }
}

/// One perimeter throughout the transition. The upper right rail stays aligned
/// with the native toolbar. Its lower left edge rolls into the wider reading area.
struct ToolOutline:Shape {
    let strip:CGSize
    func path(in rect:CGRect)->Path {
        let r=strip.height/2, edge=rect.maxX-strip.width
        let gap=max(0,rect.height-strip.height)
        let reach=max(0,rect.width-strip.width)
        guard reach>0,gap>0 else { return Path(roundedRect:rect,cornerRadius:r,style:.circular) }
        let mid=rect.minY+r
        let x0=rect.minX, x1=rect.maxX, y0=rect.minY, y1=rect.maxY
        // Emerge from the left tangent of the capsule. Even in the first
        // animation frame each arc must have its own non-overlapping span.
        let drop=min(r+8,gap/2,reach*0.7)
        let y=mid+drop
        let radius=r+min(3,gap/10)
        let shoulder=min(radius,gap/3,reach/2)
        let bend=min(20,reach-shoulder,drop)
        var p=Path()
        p.move(to:CGPoint(x:edge+r,y:y0))
        p.addLine(to:CGPoint(x:x1-r,y:y0))
        p.addArc(tangent1End:CGPoint(x:x1,y:y0),tangent2End:CGPoint(x:x1,y:mid),radius:r)
        p.addLine(to:CGPoint(x:x1,y:y1-radius))
        p.addArc(tangent1End:CGPoint(x:x1,y:y1),tangent2End:CGPoint(x:x1-radius,y:y1),radius:radius)
        p.addLine(to:CGPoint(x:x0+radius,y:y1))
        p.addArc(tangent1End:CGPoint(x:x0,y:y1),tangent2End:CGPoint(x:x0,y:y1-radius),radius:radius)
        p.addLine(to:CGPoint(x:x0,y:y+shoulder))
        p.addArc(tangent1End:CGPoint(x:x0,y:y),tangent2End:CGPoint(x:x0+shoulder,y:y),radius:shoulder)
        p.addLine(to:CGPoint(x:edge-bend,y:y))
        p.addCurve(to:CGPoint(x:edge,y:mid),control1:CGPoint(x:edge,y:y),control2:CGPoint(x:edge,y:mid+drop*0.55))
        p.addArc(tangent1End:CGPoint(x:edge,y:y0),tangent2End:CGPoint(x:edge+r,y:y0),radius:r)
        p.closeSubpath()
        return p
    }
}

@MainActor
struct WorkspaceTools:View {
    @ObservedObject var ws:Workspace
    let metrics:ToolMetrics
    let reduced:Bool
    let visible:Bool
    @Namespace private var glass
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var hover:WorkspaceTool?
    @State private var near=false
    @FocusState private var focus:WorkspaceTool?
    private var current:WorkspaceTool? { ws.tool }
    private var size:CGSize { metrics.size(current) }
    private var shell:ToolOutline { ToolOutline(strip:metrics.strip) }
    private var backing:Double {
        if solid { return 1 }
        guard let current else { return 0 }
        if contrast == .increased { return 0.84 }
        return current == .recent || current == .settings ? 0.65 : 0.44
    }
    private var motion:Animation? {
        reduced ? nil : .smooth(duration:current==nil ? 0.23 : 0.32)
    }
    var body:some View {
        GlassEffectContainer(spacing:8) {
            ZStack(alignment:.topTrailing) {
                // Tint and controls are both above the glass. A glass effect
                // placed on a separate, clear background can blur the labels
                // in a window-level hosting view on macOS.
                Color.dockGround.opacity(backing)
                if let current {
                    sheet(current)
                        .environmentObject(ws)
                        .frame(width:size.width,height:size.height-metrics.top,alignment:.topLeading)
                        .padding(.top,metrics.top)
                        .transition(.opacity.animation(.easeOut(duration:reduced ? 0.1 : 0.15)))
                }
                strip
            }
            .frame(width:size.width,height:size.height,alignment:.topTrailing)
            .clipShape(shell)
            .glassEffect(solid ? .identity : .regular.tint(.black.opacity(current==nil ? 0.06 : 0.36)),in:shell)
            .glassEffectID("titlebar.tools",in:glass)
            .overlay {
                shell.stroke(LinearGradient(colors:[Color.cyan.opacity(0.44),.white.opacity(0.12),Color.purple.opacity(0.37)],
                                        startPoint:.topLeading,endPoint:.bottomTrailing),lineWidth:1)
                    .opacity(near && !solid && current==nil ? 0.8 : 0)
                    .allowsHitTesting(false)
            }
            .contentShape(shell)
        }
        .frame(width:metrics.canvas.width,height:metrics.canvas.height,alignment:.topTrailing)
        .offset(x:-ToolMetrics.bleed,y:ToolMetrics.bleed)
        .animation(motion,value:current)
        .environment(\.colorScheme,.dark)
        .foregroundStyle(.white)
        .buttonStyle(.plain)
        .opacity(visible ? 1 : 0)
        .disabled(!visible || !ws.ready)
        .allowsHitTesting(visible)
        .accessibilityHidden(!visible)
        .onChange(of:current) { previous,next in
            if next==nil { hover=nil; if focus != nil { focus=previous } }
        }
    }
    private var strip:some View {
        let chrome=metrics.chrome
        return HStack(spacing:chrome.buttonSpacing) {
            ForEach(WorkspaceTool.allCases) { tool in
                let active=current==tool
                let label=active ? "收起"+tool.name : tool.name
                Button {
                    if active { ws.tool=nil } else { ws.showTool(tool) }
                } label: {
                    Image(systemName:active ? "xmark" : tool.symbol(ws.placement))
                        .font(.system(size:chrome.symbolPointSize-(active ? 2 : 0.5),weight:tool == .more && !active ? .bold : .medium))
                        .foregroundStyle(.white.opacity(active || hover==tool ? 1 : 0.86))
                        .frame(width:chrome.toolButtonWidth-4,height:chrome.controlHeight-8)
                        .background(.white.opacity(active ? 0.17 : hover==tool ? 0.11 : 0),in:Capsule())
                        .frame(width:chrome.toolButtonWidth,height:chrome.controlHeight).contentShape(Rectangle())
                }
                .buttonStyle(.plain).focused($focus,equals:tool)
                .onHover { entering in hover=entering ? tool : nil }
                .help(label).accessibilityLabel(label)
                .accessibilityValue(active ? "已展开" : "已收起")
                .accessibilityIdentifier("workspace."+String(describing:tool))
            }
        }
        .padding(.horizontal,chrome.groupPadding)
        .frame(width:metrics.strip.width,height:metrics.strip.height)
        .onHover { value in withAnimation(.easeOut(duration:0.14)) { near=value } }
    }
    @ViewBuilder private func sheet(_ tool:WorkspaceTool)->some View {
        switch tool {
        case .layout:PlacementPicker()
        case .recent:RecentPanel()
        case .settings:SearchPreferences(initial:ws.settings)
        case .more:MoreTools()
        }
    }
}

private struct PlacementPicker:View {
    @EnvironmentObject private var ws:Workspace
    @Environment(\.accessibilityReduceMotion) private var reduced
    @FocusState private var focused:Placement?
    @State private var hover:Placement?
    @Namespace private var lens

    var body:some View {
        HStack(spacing:5) {
            ForEach(Placement.allCases) { place in
                let selected=ws.placement==place
                Button {
                    ws.placement=place
                    ws.setPage(.search)
                } label: {
                    VStack(spacing:9) {
                        LayoutSymbol(placement:place).frame(width:44,height:30)
                        Text(place.label).font(.system(size:13,weight:selected ? .medium : .regular))
                    }
                    .foregroundStyle(.white.opacity(selected || hover==place ? 1 : 0.78))
                    .frame(maxWidth:.infinity,maxHeight:.infinity)
                    .background {
                        if selected {
                            RoundedRectangle(cornerRadius:17,style:.continuous)
                                .fill(.white.opacity(0.14)).matchedGeometryEffect(id:"selected",in:lens)
                        } else if hover==place {
                            RoundedRectangle(cornerRadius:17).fill(.white.opacity(0.07))
                        }
                    }
                    .contentShape(Rectangle())
                }.buttonStyle(.plain)
                .focused($focused,equals:place)
                .onHover { value in hover=value ? place : nil }
                .accessibilityLabel(place.label).accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("layout."+place.rawValue)
            }
        }.padding(10).frame(maxWidth:.infinity,maxHeight:.infinity)
        .animation(WorkspaceMotion.selection(reduced),value:ws.placement)
        .onAppear { focused=ws.placement }
        .onMoveCommand { direction in
            guard direction == .left || direction == .right,
                  let i=Placement.allCases.firstIndex(of:focused ?? ws.placement) else { return }
            focused=Placement.allCases[(i+(direction == .left ? 2 : 1))%3]
        }
    }
}

/// The thumbnail shows the actual location of the analysis pane, with clear
/// visual weight even when its title has not yet been read.
private struct LayoutSymbol:View {
    let placement:Placement
    var body:some View {
        Canvas { context,size in
            let frame=CGRect(origin:.zero,size:size)
            context.stroke(Path(roundedRect:frame.insetBy(dx:0.7,dy:0.7),cornerRadius:5),with:.foreground,lineWidth:1.4)
            var area=frame.insetBy(dx:3.5,dy:3.5)
            let pane:CGRect
            if placement == .top {
                pane=area.divided(atDistance:7,from:.minYEdge).slice
                area=area.divided(atDistance:9.5,from:.minYEdge).remainder
            } else {
                let edge:CGRectEdge=placement == .left ? .minXEdge : .maxXEdge
                pane=area.divided(atDistance:11,from:edge).slice
                area=area.divided(atDistance:13.5,from:edge).remainder
            }
            context.fill(Path(roundedRect:pane,cornerRadius:2),with:.foreground)
            let count=placement == .top ? 3 : 2
            let w=(area.width-CGFloat(count-1)*2)/CGFloat(count)
            for i in 0..<count {
                let rect=CGRect(x:area.minX+CGFloat(i)*(w+2),y:area.minY,width:w,height:area.height)
                context.fill(Path(roundedRect:rect,cornerRadius:1.5),with:.color(.white.opacity(0.23)))
            }
        }.accessibilityHidden(true)
    }
}

private struct MoreTools:View {
    @EnvironmentObject private var ws:Workspace
    @State private var hover=""
    var body:some View {
        VStack(spacing:0) {
            row("账号管理","person.crop.circle") { ws.panel = .account }
            row("发送记录","paperplane") { ws.setPage(.history) }
            row("搜索说明","questionmark.circle") { ws.panel = .help }
        }.padding(11)
    }
    private func row(_ title:String,_ symbol:String,perform:@escaping ()->Void)->some View {
        Button {
            ws.tool=nil
            perform()
        } label:{
            HStack(spacing:11) {
                Image(systemName:symbol).font(.system(size:16)).frame(width:21)
                Text(title)
                Spacer()
            }.font(.system(size:14)).padding(.horizontal,12).frame(height:38)
            .background(.white.opacity(hover==title ? 0.1 : 0),in:RoundedRectangle(cornerRadius:11))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { inside in hover=inside ? title : "" }
    }
}
