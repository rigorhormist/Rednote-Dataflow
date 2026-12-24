"""Export only the reusable macOS guide, parameters, brief and native primitives."""
import argparse
import json
from pathlib import Path
import re
import subprocess
import tempfile
import zipfile

ROOT=Path(__file__).resolve().parents[1]
KIT=ROOT/"Design"
SRC=ROOT/"Sources"/"DataFlow"
NAMES=("macOS-App-Guide.md","New-App.md","macOS-Tokens.json","WorkspaceFoundation.swift")


def swift_source(tokens):
    # Extract the same geometry shipped in the native app. Only strip the app's
    # DockLayout dependency and parameterize the number of toolbar symbols.
    chrome=(SRC/"Navigation/WindowChromeMetrics.swift").read_text().split("struct WindowChromeMetrics",1)[1]
    chrome=chrome.replace("DockLayout.height","50.0")
    chrome=chrome.split("    // NSToolbar",1)[0] + "    var symbolPointSize:" + chrome.split("    var symbolPointSize:",1)[1]
    chrome=chrome.split("    var toolsWidth:",1)[0]+"""    func toolsWidth(count:Int) -> CGFloat {
        CGFloat(max(0,count))*toolButtonWidth + 2*groupPadding + CGFloat(max(0,count-1))*buttonSpacing
    }
    var groupPadding: CGFloat { 3 * scale }
    var buttonSpacing: CGFloat { 2 * scale }
    func navigationWidth(count:Int) -> CGFloat { (80 * CGFloat(max(0,count)) + 16) * scale }
}
"""
    motion=(SRC/"Navigation/WorkspaceStyle.swift").read_text().split("enum WorkspaceMotion",1)[1].split("struct FloatingSurface",1)[0]
    outline=(SRC/"Navigation/WorkspaceTools.swift").read_text().split("struct ToolOutline:Shape",1)[1].split("@MainActor",1)[0]
    red,green,blue=bytes.fromhex(tokens["color"]["background"]["tools"][1:])
    backing=f"Color(.sRGB,red:{red}/255,green:{green}/255,blue:{blue}/255,opacity:backing)"
    return """// macOS 26+ | SwiftUI
// Copy this file into a new target. The number of navigation items and tools
// belongs to that product. No project assets, account data or dependencies.
import SwiftUI

struct WindowChromeMetrics"""+chrome+"\nenum WorkspaceMotion"+motion+"""struct ToolOutline:Shape"""+outline+"""/// Anchor to the top trailing edge of a canvas large enough for the expanded
/// body. Keep your toolbar above the body in the content's own ZStack.
struct AnchoredToolGlass<Content:View>: View {
    let strip: CGSize
    let panel: CGSize?
    let textHeavy: Bool
    @ViewBuilder var content: () -> Content

    @Environment(\\.accessibilityReduceTransparency) private var solid
    @Environment(\\.accessibilityReduceMotion) private var reduced
    @Environment(\\.colorSchemeContrast) private var contrast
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
                """+backing+"""
                content()
            }
            .frame(width:width,height:height,alignment:.topTrailing)
            .clipShape(boundary)
            .glassEffect(solid ? .identity : .regular.tint(.black.opacity(panel == nil ? 0.06 : 0.36)),in:boundary)
            .glassEffectID("toolStrip",in:glass)
            .contentShape(boundary)
        }
        .animation(reduced ? nil : .smooth(duration:panel == nil ? 0.23 : 0.32),value:panel)
        .environment(\\.colorScheme,.dark)
        .foregroundStyle(.white)
    }
}
"""


def validate(tokens):
    chrome=tokens["window"]["chrome"]
    assert [row["height"] for row in chrome]==[40,42,46]
    assert [row["sideInset"] for row in chrome]==[20,32,48]
    ui=(SRC/"Navigation/WorkspaceTools.swift").read_text()
    profiles=tokens['profiles']['DataFlow']
    models=(SRC/"Models.swift").read_text()
    pages=re.search(r'navigationPages:\s*\[Page\]\s*=\s*\[([^]]+)\]',models)
    assert pages and len(re.findall(r'\.\w+',pages[1]))==profiles["navigationCount"]
    workspace=(SRC/"Navigation/SearchWorkspace.swift").read_text()
    metrics=profiles["workspace"]
    app=re.sub(r'\s+','',(SRC/"DataFlowApp.swift").read_text())
    assert metrics["titlebar"]=="systemUnified" and '.windowToolbarStyle(.unified(showsTitle:false))' in app
    for name in ("threshold","rail","defaultWidth","minTab","maxTab","addSlot"):
        assert re.search(rf'\b{name}\s*:\s*CGFloat\s*=\s*{metrics[name]}\b',workspace),name
    assert f'max({metrics["sidebarMin"]},min({metrics["sidebarMax"]},' in re.sub(r'\s+','',workspace)
    search=re.sub(r'\s+','',(SRC/"SearchView.swift").read_text())
    assert metrics["searchShape"]=="capsule" and 'fieldShape=Capsule(style:.circular)' in search
    assert 'in:fieldShape)' in search and 'fieldShape.strokeBorder(' in search
    for name,(w,h) in profiles["toolBodyMaxSize"].items():
        assert f"case .{name}:body=CGSize(width:{w},height:{h})" in ui,name
    for name,value in profiles["tools"].items():
        if value!=1:assert str(value) in ui,name
    road=profiles["journey"]
    assert road["height"]+road["bottom"]+road["top"]==road["reserved"]
    pair=2*road["maxButtonWidth"]+road["gap"]
    buttons=(SRC/"RoadbookView.swift").read_text()
    assert f'canCombine ? {pair} : {road["maxButtonWidth"]}' in buttons
    assert f'.frame(height:{road["height"]})' in buttons
    background=re.sub(r'\s+','',(SRC/"WorkspaceBackground.swift").read_text().lower())
    for field,swift_name in (("navigation","navigationGround"),("session","sessionGround"),
                             ("reading","readingGround"),("tools","dockGround")):
        rgb=tokens["color"]["background"][field][1:]
        assert f'{swift_name}=Color(rgb:0x{rgb})'.lower() in background,field
    for color in [*tokens["color"]["background"].values(),*tokens["color"]["foreground"].values()]:
        assert re.fullmatch(r'#[0-9A-F]{6}',color)
        if color not in ('#151516','#FFFFFF','#ADD6FF'):assert '0x'+color[1:].lower() in background
    for name in NAMES:
        text=(KIT/name).read_text()
        assert '/Users/' not in text and 'xsec_token' not in text
        if name.endswith('.md'):
            for link in re.findall(r'\]\(([^)]+)\)',text):
                assert link in NAMES,link


def main():
    cli=argparse.ArgumentParser(description=__doc__)
    cli.add_argument('--sync',action='store_true',help='Recreate the standalone Swift source from the app')
    cli.add_argument('--export',action='store_true',help='Create a portable ZIP under dist/')
    options=cli.parse_args()
    tokens=json.loads((KIT/'macOS-Tokens.json').read_text())
    generated=swift_source(tokens)
    example=KIT/'WorkspaceFoundation.swift'
    if options.sync:example.write_text(generated)
    if not example.is_file() or example.read_text()!=generated:
        raise SystemExit('Native reference changed. Check the guide, then run with --sync.')
    validate(tokens)
    with tempfile.TemporaryDirectory() as tmp:
        sample=Path(tmp)/'Sample.swift'
        sample.write_text('''import SwiftUI
@MainActor struct Sample: View {
    @State var shown = false
    var body: some View {
        let chrome = WindowChromeMetrics(width:1170)
        let strip = CGSize(width:chrome.toolsWidth(count:4), height:chrome.controlHeight)
        AnchoredToolGlass(strip:strip, panel:shown ? CGSize(width:330,height:100) : nil, textHeavy:true) {
            Button("Tools") { shown.toggle() }.frame(width:strip.width,height:strip.height)
            if shown { Text("Field").padding(.top,strip.height+12) }
        }
    }
}
''')
        subprocess.run(['xcrun','swiftc','-swift-version','6','-typecheck','-target','arm64-apple-macosx26.0',
                        str(example),str(sample)],check=True)
    print('Checked parameters, links, portable SwiftUI sources and test usage.')
    if options.export:
        output=ROOT/'dist'/'macOS-Design-Kit.zip'
        output.parent.mkdir(exist_ok=True)
        with zipfile.ZipFile(output,'w',compression=zipfile.ZIP_DEFLATED) as archive:
            for name in NAMES:archive.write(KIT/name,arcname='macOS-Design-Kit/'+name)
        with zipfile.ZipFile(output) as archive:assert archive.testzip() is None
        print(output)


if __name__=='__main__':main()
