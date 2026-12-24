import SwiftUI
import ImageIO

extension Color {
    static let graphite = Color(red:0.083,green:0.083,blue:0.087)
    static let quiet = Color.white.opacity(0.68)
    static let separatorLine = Color.white.opacity(0.14)
    static let focusInk = Color(red:0.68,green:0.84,blue:1)
}

struct CapsuleAction: ButtonStyle {
    var primary=false
    var selected=false
    var subtle=false
    var height:CGFloat=34
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration:Configuration) -> some View {
        Face(content:configuration.label,style:self,pressed:configuration.isPressed)
            .opacity(enabled ? 1 : 0.44)
    }
    private struct Face: View {
        let content:Configuration.Label
        let style:CapsuleAction
        let pressed:Bool
        @State private var hover=false
        var body:some View {
            content.font(.system(size:13.5,weight:.medium)).lineLimit(1)
                .padding(.horizontal,style.subtle ? 10 : 15)
                .frame(minHeight:style.height)
                .foregroundStyle(style.primary ? Color.graphite : style.subtle && !hover && !style.selected ? .quiet : .white)
                .background(.white.opacity(style.primary ? (pressed ? 0.72 : hover ? 0.88 : 0.97) :
                            pressed ? 0.22 : hover ? 0.15 : style.selected ? 0.12 : style.subtle ? 0 : 0.08),
                            in:Capsule())
                .overlay { if style.selected { Capsule().strokeBorder(.white.opacity(0.12),lineWidth:0.8) } }
                .contentShape(Capsule()).onHover { hover=$0 }
        }
    }
}

struct IconButton: View {
    let title:String
    let symbol:String
    var dimension:CGFloat=33
    var size:CGFloat=15
    var filled=false
    let action:() -> Void
    @Environment(\.isEnabled) private var enabled
    @State private var hover=false
    init(_ title:String,_ symbol:String,dimension:CGFloat=33,size:CGFloat=15,filled:Bool=false,action:@escaping ()->Void) {
        self.title=title; self.symbol=symbol; self.dimension=dimension; self.size=size; self.filled=filled; self.action=action
    }
    var body:some View {
        Button(action:action) {
            Image(systemName:symbol).font(.system(size:size,weight:.medium))
                .foregroundStyle(filled ? Color.graphite : .white.opacity(hover ? 1 : 0.87))
                .frame(width:dimension,height:dimension)
                .background(.white.opacity(filled ? hover ? 0.85 : 1 : hover ? 0.12 : 0),in:Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain).help(title).accessibilityLabel(title)
        .opacity(enabled ? 1 : 0.45).onHover { hover=$0 }
    }
}

struct Segments: View {
    let options:[String]
    @Binding var current:String
    var compact=false
    @Namespace private var marker
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body:some View {
        HStack(spacing:compact ? 14 : 22) {
            ForEach(options,id:\.self) { option in
                let active=current==option
                Button { withAnimation(WorkspaceMotion.selection(reduced)) { current=option } } label: {
                    Text(option).font(.system(size:compact ? 13 : 15,weight:active ? .semibold : .regular))
                        .foregroundStyle(active ? Color.white : .quiet).lineLimit(1)
                        .padding(.vertical,9).contentShape(Rectangle())
                        .overlay(alignment:.bottom) {
                            if active { Capsule().fill(.white).frame(height:2).matchedGeometryEffect(id:"bar",in:marker) }
                        }
                }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
            }
        }
    }
}
struct Line: View {
    var vertical=false
    var body:some View {
        if vertical { Color.separatorLine.frame(width:1) }
        else { Color.separatorLine.frame(height:1) }
    }
}
struct Hint: View {
    let title:String
    var detail=""
    var symbol="magnifyingglass"
    var body:some View {
        VStack(spacing:11) {
            Image(systemName:symbol).font(.system(size:26,weight:.light)).foregroundStyle(Color.quiet)
            Text(title).font(.system(size:16,weight:.medium))
            if !detail.isEmpty { Text(detail).foregroundStyle(Color.quiet).lineSpacing(4) }
        }.multilineTextAlignment(.center).frame(maxWidth:.infinity).padding(24)
    }
}
struct PanelHeading: View {
    let title:String
    @Environment(\.dismiss) private var dismiss
    init(_ title:String) { self.title=title }
    var body:some View {
        HStack(spacing:10) {
            Text(title).font(.system(size:20,weight:.semibold)).lineLimit(2)
            Spacer()
            IconButton("关闭","xmark") { dismiss() }.keyboardShortcut(.cancelAction)
        }
    }
}

private actor PictureStore {
    static let shared=PictureStore()
    private let cache=NSCache<NSString,CGImage>()
    private var work:[String:Task<CGImage?,Never>]=[:]
    private let client:URLSession
    private init() {
        let config=URLSessionConfiguration.ephemeral
        config.httpMaximumConnectionsPerHost=6
        config.httpShouldSetCookies=false
        config.timeoutIntervalForRequest=19
        client=URLSession(configuration:config)
        cache.totalCostLimit=152*1024*1024
    }
    func placeholder(for path:String,alternate:String) -> CGImage? {
        for url in [path,alternate] where !url.isEmpty {
            for edge in [3650,2200,740,300] {
                if let image=cache.object(forKey:(String(edge)+"/"+url) as NSString) { return image }
            }
        }
        return nil
    }
    func image(_ path:String, edge:Int) async -> CGImage? {
        guard let url=URL(string:path),url.scheme=="https",url.host?.hasSuffix(".xhscdn.com")==true else { return nil }
        let key=String(edge)+"/"+path
        // A loaded full-size image can also be used for the smaller rendering.
        // If decoding never reached its previous size limit, the original is already in memory.
        for size in [edge,3650,2200,740,300] {
            if let image=cache.object(forKey:(String(size)+"/"+path) as NSString),
               size>=edge || max(image.width,image.height)<size { return image }
        }
        if let task=work[key] { return await task.value }
        let task=Task<CGImage?,Never>.detached(priority:edge>740 ? .userInitiated : .utility) { [client] in
            guard let (data,response)=try? await client.data(from:url),
                  (response as? HTTPURLResponse)?.statusCode==200,
                  let source=CGImageSourceCreateWithData(data as CFData,nil) else { return nil }
            let options:[CFString:Any]=[kCGImageSourceCreateThumbnailFromImageAlways:true,
                                       kCGImageSourceCreateThumbnailWithTransform:true,
                                       kCGImageSourceShouldCacheImmediately:true,
                                       kCGImageSourceThumbnailMaxPixelSize:edge]
            return CGImageSourceCreateThumbnailAtIndex(source,0,options as CFDictionary)
        }
        work[key]=task
        let output=await task.value
        work[key]=nil
        if let output { cache.setObject(output,forKey:key as NSString,cost:output.height*output.bytesPerRow) }
        return output
    }
}

#if DEBUG
func availableCovers(_ notes:[Note]) async -> Int {
    var loaded=0
    for n in notes {
        if await PictureStore.shared.placeholder(for:n.thumb,alternate:n.preview) != nil { loaded+=1 }
    }
    return loaded
}
#endif

struct Picture:View {
    let src:String
    var alternate=""
    var edge=740
    var fit=false
    var fallback=""
    var nextPhoto:String?
    var renewCover:(@MainActor () async -> String?)?
    @State private var image:CGImage?
    @State private var failed=false
    var body:some View {
        GeometryReader { box in
            ZStack {
                Color.white.opacity(fit ? 0 : 0.062)
                if let image {
                    Image(decorative:image,scale:1).resizable().aspectRatio(contentMode:fit ? .fit : .fill)
                } else if failed || src.isEmpty {
                    if edge <= 96 {
                        Text(String(fallback.prefix(1))).font(.caption)
                    } else if !fallback.isEmpty {
                        Text(fallback).lineLimit(5).lineSpacing(5).padding(12)
                    } else {
                        Image(systemName:"photo").foregroundStyle(Color.quiet)
                    }
                } else if fit { ProgressView().controlSize(.small) }
            }
            .frame(width:box.size.width,height:box.size.height)
            .clipped()
        }
        .task(id:src) {
            failed=false
            if fit {
                let placeholder=await PictureStore.shared.placeholder(for:src,alternate:alternate)
                guard !Task.isCancelled else { return }
                image=placeholder
            } else { image=nil }
            guard !src.isEmpty || renewCover != nil else { return }
            var value=await PictureStore.shared.image(src,edge:edge)
            if value==nil,!alternate.isEmpty,alternate != src {
                value=await PictureStore.shared.image(alternate,edge:fit ? 740 : edge)
            }
            guard !Task.isCancelled else { return }
            if value==nil, let renewCover,let thumb=await renewCover(),!thumb.isEmpty,thumb != src,thumb != alternate,!Task.isCancelled {
                value=await PictureStore.shared.image(thumb,edge:edge)
            }
            guard !Task.isCancelled else { return }
            if let value { image=value }
            failed=(image==nil)
            if let nextPhoto,value != nil,fit {
                try? await Task.sleep(for:.milliseconds(350))
                if !Task.isCancelled { _=await PictureStore.shared.image(nextPhoto,edge:edge) }
            }
        }
        .accessibilityHidden(true)
    }
}
struct Avatar:View {
    let person:Person
    var size:CGFloat=22
    var body:some View {
        Picture(src:person.avatar,edge:92,fallback:person.name).frame(width:size,height:size).clipShape(Circle())
    }
}

struct MiniCover: View {
    let note:Note
    var width:CGFloat=94
    var body:some View {
        Picture(src:note.thumb,alternate:note.preview,edge:300)
            .frame(width:width,height:width*0.68).clipShape(RoundedRectangle(cornerRadius:9))
    }
}

extension View {
    func panelStyle(_ width:CGFloat) -> some View {
        self.padding(24).frame(width:width).background(Color.graphite).preferredColorScheme(.dark)
    }
}
