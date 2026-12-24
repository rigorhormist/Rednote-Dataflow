// macOS 26+ | SwiftUI
// Copy this file into a new target. The number of navigation items and tools
// belongs to that product. No project assets, account data or dependencies.
import SwiftUI

struct WindowChromeMetrics: Equatable {
    let scale: CGFloat
    let sideInset: CGFloat

    init(width: CGFloat, displayScale: CGFloat = 2) {
        let compactProgress = min(1, max(0, (width - 820) / (1170 - 820)))
        let wideProgress = min(1, max(0, (width - 1170) / (1560 - 1170)))
        let targetHeight = 40 + 2 * compactProgress + 4 * wideProgress
        let pixelScale = max(1, displayScale)
        scale = (targetHeight * pixelScale).rounded() / (pixelScale * 50.0)
        sideInset = 20 + 12 * compactProgress + 16 * wideProgress
    }

    var symbolPointSize: CGFloat { 19 * scale }
    var controlHeight: CGFloat { 50.0 * scale }
    var toolButtonWidth: CGFloat { max(36, 43 * scale) }
    func toolsWidth(count:Int) -> CGFloat {
        CGFloat(max(0,count))*toolButtonWidth + 2*groupPadding + CGFloat(max(0,count-1))*buttonSpacing
    }
    var groupPadding: CGFloat { 3 * scale }
    var buttonSpacing: CGFloat { 2 * scale }
    func navigationWidth(count:Int) -> CGFloat { (80 * CGFloat(max(0,count)) + 16) * scale }
}

enum WorkspaceMotion {
    // Arcspot's forward pager, focused desktop detail and overview selection.
    static func navigation(_ reduced: Bool) -> Animation {
        reduced ? .easeOut(duration: 0.12) : .spring(response: 0.42, dampingFraction: 0.88)
    }
    static func expand(_ reduced: Bool) -> Animation {
        reduced ? .easeOut(duration: 0.12) : .timingCurve(0.22, 0.76, 0.22, 1, duration: 0.44)
    }
    static func close(_ reduced: Bool) -> Animation {
        reduced ? .easeOut(duration: 0.12) : .timingCurve(0.32, 0.04, 0.24, 1, duration: 0.34)
    }
    static func selection(_ reduced: Bool) -> Animation {
        reduced ? .easeOut(duration: 0.1) : .smooth(duration: 0.18)
    }
}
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

/// Anchor to the top trailing edge of a canvas large enough for the expanded
/// body. Keep your toolbar above the body in the content's own ZStack.
struct AnchoredToolGlass<Content:View>: View {
    let strip: CGSize
    let panel: CGSize?
    let textHeavy: Bool
    @ViewBuilder var content: () -> Content

    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.colorSchemeContrast) private var contrast
    @Namespace private var glass

    private var backing: Double {
        if solid { return 1 }
        guard panel != nil else { return 0 }
        if contrast == .increased { return 0.84 }
        return textHeavy ? 0.65 : 0.44
    }
    var body: some View {
        let boundary = ToolOutline(strip:strip)
        let height = strip.height + (panel.map { 8 + $0.height } ?? 0)
        let width = max(strip.width,panel?.width ?? 0)
        GlassEffectContainer(spacing:8) {
            ZStack(alignment:.topTrailing) {
                Color(.sRGB,red:35/255,green:36/255,blue:38/255,opacity:backing)
                content()
            }
            .frame(width:width,height:height,alignment:.topTrailing)
            .clipShape(boundary)
            .glassEffect(solid ? .identity : .regular.tint(.black.opacity(panel == nil ? 0.06 : 0.36)),in:boundary)
            .glassEffectID("toolStrip",in:glass)
            .contentShape(boundary)
        }
        .animation(reduced ? nil : .smooth(duration:panel == nil ? 0.23 : 0.32),value:panel)
        .environment(\.colorScheme,.dark)
        .foregroundStyle(.white)
    }
}
