import AppKit
let out = CommandLine.arguments[1]
for s in [16, 32, 128, 256, 512] { for k in [1, 2] {
    let n = CGFloat(s * k), r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: s * k, pixelsHigh: s * k, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: r)
    let b = NSBezierPath(roundedRect: NSRect(x: n * 0.1, y: n * 0.1, width: n * 0.8, height: n * 0.8), xRadius: n * 0.18, yRadius: n * 0.18)
    NSGradient(starting: NSColor(red: 0.16, green: 0.62, blue: 0.56, alpha: 1), ending: NSColor(red: 0.08, green: 0.36, blue: 0.42, alpha: 1))!.draw(in: b, angle: -90)
    let c = NSImage.SymbolConfiguration(pointSize: n * 0.42, weight: .medium).applying(.init(paletteColors: [.white]))
    let i = NSImage(systemSymbolName: "contextualmenu.and.cursorarrow", accessibilityDescription: nil)!.withSymbolConfiguration(c)!
    let q = min(n * 0.52 / i.size.width, n * 0.52 / i.size.height), w = i.size.width * q, h = i.size.height * q
    i.draw(in: NSRect(x: (n - w) / 2, y: (n - h) / 2, width: w, height: h))
    try! r.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(out)/icon_\(s)x\(s)\(k == 2 ? "@2x" : "").png"))
} }
