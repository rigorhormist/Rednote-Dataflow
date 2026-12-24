import SwiftUI

extension Color {
    init(rgb:Int) {
        self.init(.sRGB,red:Double(rgb>>16 & 255)/255,green:Double(rgb>>8 & 255)/255,blue:Double(rgb & 255)/255)
    }
    static let sessionGround=Color(rgb:0x121212)
    static let navigationGround=Color(rgb:0x0d0d0d)
    static let readingGround=Color(rgb:0x1b1c1e)
    static let dockGround=Color(rgb:0x232426)
    static let readingInk=Color(rgb:0xc5cbd4)
    static let timeInk=Color(rgb:0xe7c698)
    // The roadbook separates the reading hierarchy from the itinerary.
    static let clockInk=Color(rgb:0xd1c0f3)
    static let transferInk=Color(rgb:0xa6cdc4)
    static let disclosureInk=Color(rgb:0xb4b9c2)
    static let solarInk=Color(rgb:0xffbc72)
}

/// Anchors describe the panes, never the scrolling rows inside them.
enum WorkspaceRegion:Hashable { case notes, left, right, top }

private struct RegionBounds:PreferenceKey {
    static let defaultValue=[WorkspaceRegion:Anchor<CGRect>]()
    static func reduce(value:inout [WorkspaceRegion:Anchor<CGRect>],
                       nextValue:()->[WorkspaceRegion:Anchor<CGRect>]) {
        value.merge(nextValue(),uniquingKeysWith:{ _,next in next })
    }
}

extension View {
    func ground(_ region:WorkspaceRegion) -> some View {
        transformAnchorPreference(key:RegionBounds.self,value:.bounds) { regions,anchor in
            regions[region]=anchor
        }
    }

    /// Only the flat fills enter this layer. Text, map labels and artwork are
    /// always rendered above it. Extend fills past the window to avoid a vignette.
    func workspaceBackground() -> some View {
        backgroundPreferenceValue(RegionBounds.self) { anchors in
            GeometryReader { proxy in
                let frames=anchors.mapValues { proxy[$0] }
                Canvas { context,size in
                    let width=size.width+320
                    let height=size.height+320
                    if let body=frames[.notes] {
                        let y=body.minY-9
                        var base=context
                        base.addFilter(.blur(radius:32))
                        base.fill(Path(CGRect(x:-160,y:y,width:width,height:height)),with:.color(.graphite))
                    }
                    for edge in [WorkspaceRegion.left,.right,.top] {
                        guard let bounds=frames[edge] else { continue }
                        var block=CGRect(x:-160,y:bounds.minY-10,width:width,height:height)
                        switch edge {
                        case .left: block.size.width=bounds.maxX+176
                        case .right: block.origin.x=bounds.minX-18
                        case .top: block.size.height=bounds.height+18
                        case .notes: break
                        }
                        var reader=context
                        reader.addFilter(.blur(radius:edge == .top ? 27 : 38))
                        reader.fill(Path(block),with:.color(.readingGround))
                    }
                }.accessibilityHidden(true)
            }.padding(.horizontal,-100).padding(.vertical,-92)
                .allowsHitTesting(false)
        }
    }
}
