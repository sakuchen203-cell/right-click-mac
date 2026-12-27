import AppKit
import CoreImage
import UniformTypeIdentifiers

enum ImageTools {
    static func pixelSize(_ p: String) -> (Int, Int)? {
        guard let s = CGImageSourceCreateWithURL(URL(fileURLWithPath: p) as CFURL, nil),
              let d = CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [CFString: Any],
              let w = d[kCGImagePropertyPixelWidth] as? Int, let h = d[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return (w, h)
    }
    /// 读取图片并按 EXIF 方向摆正。
    static func load(_ p: String) throws -> CGImage {
        let u = URL(fileURLWithPath: p)
        if let ci = CIImage(contentsOf: u, options: [.applyOrientationProperty: true]),
           let cg = CIContext().createCGImage(ci, from: ci.extent, format: .RGBA8, colorSpace: ci.colorSpace?.model == .rgb ? ci.colorSpace : CGColorSpace(name: CGColorSpace.sRGB)) { return cg }
        // SVG 等矢量图
        guard let i = NSImage(contentsOf: u), i.size.width > 0 else { throw Fail("读不了这张图片：\(Engine.name(p))") }
        let k = max(1, 1024 / max(i.size.width, i.size.height))
        return try draw(Int(i.size.width * k), Int(i.size.height * k), opaque: false) { i.draw(in: $0) }
    }
    static func draw(_ w: Int, _ h: Int, opaque: Bool, space: CGColorSpace? = nil, _ f: (NSRect) -> Void) throws -> CGImage {
        let info = opaque ? CGImageAlphaInfo.noneSkipLast : .premultipliedLast
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                space: space ?? CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info.rawValue) else { throw Fail("图片太大，无法处理") }
        c.interpolationQuality = .high
        let r = NSRect(x: 0, y: 0, width: w, height: h)
        if opaque { c.setFillColor(.white); c.fill(r) }
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
        f(r); NSGraphicsContext.restoreGraphicsState()
        guard let i = c.makeImage() else { throw Fail("图片处理失败") }
        return i
    }
    static func square(_ i: CGImage, _ s: Int, opaque: Bool = false) throws -> CGImage {
        try draw(s, s, opaque: opaque) { r in
            let k = r.width / CGFloat(max(i.width, i.height)), w = CGFloat(i.width) * k, h = CGFloat(i.height) * k
            NSGraphicsContext.current!.cgContext.draw(i, in: NSRect(x: (r.width - w) / 2, y: (r.height - h) / 2, width: w, height: h))
        }
    }
    static func save(_ i: CGImage, _ path: String, _ type: UTType, quality: Double = 0.92) throws {
        guard let d = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, type.identifier as CFString, 1, nil) else { throw Fail("系统不支持写 \(type.identifier)") }
        CGImageDestinationAddImage(d, i, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(d) else { throw Fail("图片写入失败") }
    }

    static func convert(_ p: String, to f: String) throws -> String {
        let img = try load(p), dir = Engine.parent(p), stem = (Engine.name(p) as NSString).deletingPathExtension
        let full = NSRect(x: 0, y: 0, width: img.width, height: img.height)
        switch f {
        case "jpg":
            let o = Engine.unique(dir, stem + ".jpg")
            let flat = try draw(img.width, img.height, opaque: true, space: img.colorSpace) { _ in NSGraphicsContext.current!.cgContext.draw(img, in: full) }
            try save(flat, o, .jpeg); return o
        case "png": let o = Engine.unique(dir, stem + ".png"); try save(img, o, .png); return o
        case "heic": let o = Engine.unique(dir, stem + ".heic"); try save(img, o, .heic); return o
        case "webp": let o = Engine.unique(dir, stem + ".webp"); try webp(img, o); return o
        case "icns":
            let tmp = fmTemp() + "/icon.iconset"
            try FileManager.default.createDirectory(atPath: tmp, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(atPath: Engine.parent(tmp)) }
            for s in [16, 32, 128, 256, 512] {
                try save(square(img, s), "\(tmp)/icon_\(s)x\(s).png", .png)
                try save(square(img, s * 2), "\(tmp)/icon_\(s)x\(s)@2x.png", .png)
            }
            let o = Engine.unique(dir, stem + ".icns")
            let r = try Engine.shell("/usr/bin/iconutil", ["-c", "icns", tmp, "-o", o])
            guard r.code == 0 else { throw Fail("生成 ICNS 失败：" + r.out) }
            return o
        case "iosicon", "macicon":
            let mac = f == "macicon"
            let o = Engine.unique(dir, "\(stem)-\(mac ? "Mac" : "iOS").appiconset")
            try FileManager.default.createDirectory(atPath: o, withIntermediateDirectories: false)
            let specs: [(String, Double, Int)] = mac
                ? [16, 32, 128, 256, 512].flatMap { [("mac", $0, 1), ("mac", $0, 2)] }
                : [("iphone", 20, 2), ("iphone", 20, 3), ("iphone", 29, 2), ("iphone", 29, 3), ("iphone", 40, 2), ("iphone", 40, 3),
                   ("iphone", 60, 2), ("iphone", 60, 3), ("ipad", 20, 1), ("ipad", 20, 2), ("ipad", 29, 1), ("ipad", 29, 2), ("ipad", 40, 1),
                   ("ipad", 40, 2), ("ipad", 76, 1), ("ipad", 76, 2), ("ipad", 83.5, 2), ("ios-marketing", 1024, 1)]
            var images: [[String: String]] = []
            for (idiom, pt, sc) in specs {
                let px = Int(pt * Double(sc)), n = "icon-\(px).png"
                // iOS 图标不允许透明
                if !Engine.exists(o + "/" + n) { try save(square(img, px, opaque: !mac), o + "/" + n, .png) }
                let s = pt == pt.rounded() ? "\(Int(pt))" : "\(pt)"
                images.append(["idiom": idiom, "size": "\(s)x\(s)", "scale": "\(sc)x", "filename": n])
            }
            try JSONSerialization.data(withJSONObject: ["images": images, "info": ["author": "xcode", "version": 1]], options: [.prettyPrinted, .sortedKeys])
                .write(to: URL(fileURLWithPath: o + "/Contents.json"))
            return o
        default: throw Fail("不支持的格式：\(f)")
        }
    }
    private static func fmTemp() -> String { NSTemporaryDirectory() + "rch-" + UUID().uuidString }

    /// 系统不能写 WebP，用随 app 附带的 libwebp（BSD 许可）。
    static func webp(_ img: CGImage, _ out: String) throws {
        let lib = Bundle.main.privateFrameworksPath! + "/libwebp.7.dylib"
        guard let h = dlopen(lib, RTLD_NOW), let s = dlsym(h, "WebPEncodeRGBA"), let fr = dlsym(h, "WebPFree") else { throw Fail("WebP 组件加载失败") }
        typealias Enc = @convention(c) (UnsafePointer<UInt8>, Int32, Int32, Int32, Float, UnsafeMutablePointer<UnsafeMutablePointer<UInt8>?>) -> Int
        typealias Free = @convention(c) (UnsafeMutableRawPointer?) -> Void
        let w = img.width, hgt = img.height
        guard w <= 16383, hgt <= 16383 else { throw Fail("WebP 最大只支持 16383 像素") }
        var buf = [UInt8](repeating: 0, count: w * hgt * 4)
        guard let c = CGContext(data: &buf, width: w, height: hgt, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw Fail("图片处理失败") }
        c.draw(img, in: CGRect(x: 0, y: 0, width: w, height: hgt)); c.flush()
        for i in stride(from: 0, to: buf.count, by: 4) where buf[i + 3] != 0 && buf[i + 3] != 255 {
            let a = Int(buf[i + 3]); for k in 0..<3 { buf[i + k] = UInt8(min(255, (Int(buf[i + k]) * 255 + a / 2) / a)) }
        }
        var o: UnsafeMutablePointer<UInt8>?
        let n = unsafeBitCast(s, to: Enc.self)(buf, Int32(w), Int32(hgt), Int32(w * 4), 88, &o)
        guard n > 0, let o else { throw Fail("WebP 编码失败") }
        defer { unsafeBitCast(fr, to: Free.self)(o) }
        try Data(bytes: o, count: n).write(to: URL(fileURLWithPath: out), options: .withoutOverwriting)
    }

    // MARK: 文件(夹)图标
    static func setIcon(_ p: String, id: String, _ c: Config) throws {
        var img: NSImage?
        if !id.isEmpty {
            guard let i = c.icons.first(where: { $0.id == id }) else { throw Fail("找不到这个图标") }
            img = try iconImage(i, size: CGFloat(c.customIconSize))
        }
        guard try Engine.onMain({ NSWorkspace.shared.setIcon(img, forFile: p) }) else { throw Fail("设置图标失败，可能没有写入权限：\(Engine.name(p))") }
    }
    static func iconImage(_ i: Item, size: CGFloat) throws -> NSImage {
        if i.custom {
            guard let s = NSImage(contentsOf: Paths.icons.appendingPathComponent(i.value)) else { throw Fail("图标文件丢失") }
            var r = NSRect(origin: .zero, size: s.size)
            guard let cg = s.cgImage(forProposedRect: &r, context: nil, hints: nil) else { throw Fail("图标读取失败") }
            return NSImage(cgImage: try square(cg, Int(size)), size: NSSize(width: size, height: size))
        }
        let v = i.value.components(separatedBy: "|"), hue = Double(v.last ?? "") ?? -1
        let base = NSWorkspace.shared.icon(for: .folder), n = 512
        var cg = try draw(n, n, opaque: false) { base.draw(in: $0) }
        if hue >= 0 {
            let ci = CIImage(cgImage: cg)
            // 系统文件夹约为 0.55 色相，旋转到目标颜色
            let t = ci.applyingFilter("CIHueAdjust", parameters: ["inputAngle": (hue - 0.55) * 2 * .pi]).applyingFilter("CIColorControls", parameters: ["inputSaturation": 1.5])
            cg = CIContext().createCGImage(t, from: ci.extent) ?? cg
        }
        let final = try draw(n, n, opaque: false) { r in
            NSGraphicsContext.current!.cgContext.draw(cg, in: r)
            let conf = NSImage.SymbolConfiguration(pointSize: 150, weight: .semibold).applying(.init(paletteColors: [NSColor(white: 1, alpha: 0.92)]))
            if !v[0].isEmpty, let s = NSImage(systemSymbolName: v[0], accessibilityDescription: nil)?.withSymbolConfiguration(conf) {
                let k = min(200 / s.size.width, 170 / s.size.height), w = s.size.width * k, h = s.size.height * k
                s.draw(in: NSRect(x: (r.width - w) / 2, y: (r.height - h) / 2 - 22, width: w, height: h))
            }
        }
        return NSImage(cgImage: final, size: NSSize(width: 512, height: 512))
    }

    static func qr(_ text: String) throws -> NSImage {
        let f = CIFilter(name: "CIQRCodeGenerator")!
        f.setValue(Data(text.utf8), forKey: "inputMessage"); f.setValue("M", forKey: "inputCorrectionLevel")
        guard let o = f.outputImage, let cg = CIContext().createCGImage(o, from: o.extent) else { throw Fail("文字太长，生成不了二维码（最多约 2300 字节）") }
        let side = 640
        let big = try draw(side, side, opaque: true) { r in
            let c = NSGraphicsContext.current!.cgContext; c.interpolationQuality = .none; c.draw(cg, in: r.insetBy(dx: 32, dy: 32))
        }
        return NSImage(cgImage: big, size: NSSize(width: 320, height: 320))
    }
}
