import AppKit
let out = CommandLine.arguments[1]
for s in [16, 32, 128, 256, 512] { for k in [1, 2] {
    let n = CGFloat(s * k), r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: s * k, pixelsHigh: s * k, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: r)
    let b = NSBezierPath(roundedRect: NSRect(x: n * 0.1, y: n * 0.1, width: n * 0.8, height: n * 0.8), xRadius: n * 0.18, yRadius: n * 0.18)
    NSGradient(starting: NSColor(red: 0.16, green: 0.62, blue: 0.56, alpha: 1), ending: NSColor(red: 0.08, green: 0.36, blue: 0.42, alpha: 1))!.draw(in: b, angle: -90)
    // 白色菜单 + 鼠标箭头，全部自己画（苹果的 SF Symbols 不许用作 app 图标）
    func R(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> NSRect { NSRect(x: n * x, y: n * y, width: n * w, height: n * h) }
    let deep = NSColor(red: 0.08, green: 0.36, blue: 0.42, alpha: 1)
    NSColor.white.setFill(); NSBezierPath(roundedRect: R(0.27, 0.25, 0.40, 0.50), xRadius: n * 0.05, yRadius: n * 0.05).fill()
    NSColor(red: 0.16, green: 0.62, blue: 0.56, alpha: 1).setFill(); NSBezierPath(roundedRect: R(0.31, 0.51, 0.32, 0.09), xRadius: n * 0.025, yRadius: n * 0.025).fill()
    deep.withAlphaComponent(0.45).setFill(); for y in [0.655, 0.42, 0.33] as [CGFloat] { NSBezierPath(roundedRect: R(0.33, y, 0.24, 0.035), xRadius: n * 0.017, yRadius: n * 0.017).fill() }
    let m = NSBezierPath(); for (j, q) in ([(0.53, 0.54), (0.53, 0.19), (0.61, 0.265), (0.66, 0.155), (0.725, 0.185), (0.675, 0.29), (0.785, 0.30)] as [(CGFloat, CGFloat)]).enumerated() { let z = NSPoint(x: n * q.0, y: n * q.1); j == 0 ? m.move(to: z) : m.line(to: z) }
    m.close(); m.lineJoinStyle = .round; m.lineWidth = n * 0.04; deep.setStroke(); m.stroke(); NSColor.white.setFill(); m.fill()
    try! r.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(out)/icon_\(s)x\(s)\(k == 2 ? "@2x" : "").png"))
} }
