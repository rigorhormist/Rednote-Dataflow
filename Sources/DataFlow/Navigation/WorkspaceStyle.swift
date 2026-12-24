import SwiftUI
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
struct FloatingSurface: ViewModifier {
    var overArtwork = false

    func body(content: Content) -> some View {
        if #available(macOS 26, *) {
            content.glassEffect(overArtwork ? .regular.tint(.black.opacity(0.25)) : .regular, in: .capsule)
        } else {
            content.background(.regularMaterial, in: Capsule())
                .background(.black.opacity(overArtwork ? 0.25 : 0), in: Capsule())
        }
    }
}
