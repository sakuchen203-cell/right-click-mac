import AppKit
import FinderSync
import ServiceManagement
import SwiftUI

enum Login {
    static var on: Bool { SMAppService.mainApp.status == .enabled }
    static func set(_ v: Bool) {
        do { if v { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
        catch { UI.alert("设置登录启动失败", error.localizedDescription) }
    }
}
enum Ext {
    static var enabled: Bool { FIFinderSyncController.isExtensionEnabled }
    static func openSettings() { FIFinderSyncController.showExtensionManagementInterface() }
}

/// 串行执行请求，保证「剪切→粘贴」这类先后顺序。
enum Runner {
    static let queue = DispatchQueue(label: "rch.engine", qos: .userInitiated)
    static func run(_ r: Request) {
        queue.async {
            do {
                try Engine.run(r)
                if Config.load().sound && !["open", "goto", "info"].contains(r.action) && !r.action.hasPrefix("kj") { DispatchQueue.main.async { NSSound(named: "Glass")?.play() } }
            } catch is Cancelled {
            } catch { UI.alert("操作没有完成", error.localizedDescription) }
        }
    }
}

/// 监视扩展写入的请求。
final class Inbox {
    private var src: DispatchSourceFileSystemObject?
    func start() {
        try? FileManager.default.createDirectory(at: Paths.requests, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let fd = open(Paths.requests.path, O_EVTONLY); guard fd >= 0 else { return }
        let s = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: .write, queue: .main)
        s.setEventHandler { [weak self] in self?.drain() }; s.setCancelHandler { close(fd) }
        s.resume(); src = s; drain()
    }
    private func drain() {
        let l = (try? FileManager.default.contentsOfDirectory(at: Paths.requests, includingPropertiesForKeys: nil)) ?? []
        let rs = l.filter { $0.pathExtension == "json" && !$0.lastPathComponent.hasPrefix(".") }.compactMap { u -> Request? in
            defer { try? FileManager.default.removeItem(at: u) }
            return (try? Data(contentsOf: u)).flatMap { try? JSONDecoder().decode(Request.self, from: $0) }
        }
        // 过期请求直接丢弃，避免主程序很久以后启动时突然执行旧操作
        let now = Date().timeIntervalSince1970
        for r in rs.sorted(by: { $0.time < $1.time }) where abs(now - r.time) < 30 { Runner.run(r) }
    }
}

// MARK: - 备用触发方式
final class Trigger: NSObject {
    static let shared = Trigger()
    private var tap: CFMachPort?, tapSource: CFRunLoopSource?, swallowUp = false
    private var store: [Request] = []
    static func askPermission() { AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary) }

    func update() {
        let c = Store.shared.c
        if c.trigRight || c.trigMiddle { startTap() } else { stopTap() }
        ThreeFinger.shared.enabled = c.trigThreeFinger
    }
    private func stopTap() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
        if let tapSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), tapSource, .commonModes) }
        tap = nil; tapSource = nil
    }
    private func startTap() {
        guard tap == nil else { return }
        let types: [CGEventType] = [.rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp]
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << CGEventMask($1.rawValue)) }
        tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask, callback: { _, t, e, _ in
            Trigger.shared.handle(t, e) ? nil : Unmanaged.passUnretained(e)
        }, userInfo: nil)
        guard let tap else { return } // 没有辅助功能权限；授权后由定时检查重试
        tapSource = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), tapSource, .commonModes)
    }
    private func handle(_ t: CGEventType, _ e: CGEvent) -> Bool {
        if t == .tapDisabledByTimeout || t == .tapDisabledByUserInput { if let tap { CGEvent.tapEnable(tap: tap, enable: true) }; return false }
        if t == .rightMouseUp || t == .otherMouseUp { defer { swallowUp = false }; return swallowUp }
        let c = Store.shared.c
        let flags: [String: CGEventFlags] = ["option": .maskAlternate, "command": .maskCommand, "control": .maskControl, "shift": .maskShift]
        let hit = t == .rightMouseDown ? c.trigRight && e.flags.contains(flags[c.trigModifier] ?? .maskAlternate)
            : c.trigMiddle && e.getIntegerValueField(.mouseEventButtonNumber) == 2
        guard hit, Trigger.overFinder(e.location) else { return false }
        swallowUp = true
        DispatchQueue.main.async { self.popup() }
        return true
    }
    /// 鼠标下最上层的窗口（含桌面）是否属于访达。
    static func overFinder(_ p: CGPoint) -> Bool {
        let l = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[CFString: Any]] ?? []
        for w in l {
            guard let b = w[kCGWindowBounds] as? NSDictionary, let r = CGRect(dictionaryRepresentation: b), r.contains(p),
                  (w[kCGWindowAlpha] as? Double ?? 1) > 0, let layer = w[kCGWindowLayer] as? Int, layer <= 0 else { continue }
            return NSRunningApplication(processIdentifier: w[kCGWindowOwnerPID] as? pid_t ?? 0)?.bundleIdentifier == "com.apple.finder"
        }
        return false
    }
    func popup() {
        Runner.queue.async {
            do {
                let out = try Engine.osa("""
                tell application "Finder"
                  set r to ""
                  try
                    set r to POSIX path of (insertion location as alias)
                  end try
                  repeat with f in (get selection)
                    set r to r & linefeed & POSIX path of (f as alias)
                  end repeat
                  return r
                end tell
                """)
                func clean(_ s: String) -> String { s.count > 1 && s.hasSuffix("/") ? String(s.dropLast()) : s }
                let l = out.components(separatedBy: "\n").map(clean)
                let sel = l.dropFirst().filter { !$0.isEmpty }
                DispatchQueue.main.async { self.show(sel: Array(sel), folder: l.first.flatMap { $0.isEmpty ? nil : $0 } ?? Paths.home + "/Desktop") }
            } catch { UI.alert("读取访达选中的文件失败", "请在 系统设置 › 隐私与安全性 › 自动化 里允许右键助手控制访达。\n" + error.localizedDescription) }
        }
    }
    private func show(sel: [String], folder: String) {
        let c = Store.shared.c
        var nodes = MenuBuilder.build(c, selection: sel, dirs: Set(sel.filter(Engine.isDir)), folder: sel.first.map(Engine.parent) ?? folder)
        if !sel.isEmpty { nodes += [.separator, Node(title: "在当前文件夹空白处", symbol: "square.dashed", children: MenuBuilder.build(c, selection: [], dirs: [], folder: folder))] }
        guard !nodes.isEmpty else { return }
        store = []
        let m = MenuBuilder.menu(nodes, icons: c.showMenuIcons, target: self, action: #selector(pick(_:)), store: &store)
        m.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }
    @objc private func pick(_ i: NSMenuItem) { var r = store[i.tag]; r.time = Date().timeIntervalSince1970; Runner.run(r) }
}

/// 三指轻点：系统没有公开接口，动态加载 MultitouchSupport；加载不到就静默不可用。
final class ThreeFinger {
    static let shared = ThreeFinger()
    private var started = false, start = 0.0, origin = (x: Float(0), y: Float(0)), moved = false, maxCount = 0
    var enabled = false { didSet { if enabled && !started { load() } } }
    private typealias CB = @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, Int32, Double, Int32) -> Int32
    private var devices: CFArray?
    private func load() {
        guard let h = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_NOW),
              let l = dlsym(h, "MTDeviceCreateList"), let r = dlsym(h, "MTRegisterContactFrameCallback"), let s = dlsym(h, "MTDeviceStart") else { return }
        devices = unsafeBitCast(l, to: (@convention(c) () -> Unmanaged<CFArray>?).self)()?.takeRetainedValue()
        guard let devices else { return }
        let cb: CB = { _, touches, n, time, _ in ThreeFinger.shared.frame(touches, Int(n), time); return 0 }
        for i in 0..<CFArrayGetCount(devices) {
            let d = UnsafeMutableRawPointer(mutating: CFArrayGetValueAtIndex(devices, i))
            unsafeBitCast(r, to: (@convention(c) (UnsafeMutableRawPointer?, CB) -> Void).self)(d, cb)
            _ = unsafeBitCast(s, to: (@convention(c) (UnsafeMutableRawPointer?, Int32) -> Int32).self)(d, 0)
        }
        started = true
    }
    private func frame(_ t: UnsafeMutableRawPointer?, _ n: Int, _ time: Double) {
        guard enabled else { return }
        if n == 0 {
            if maxCount == 3 && !moved && time - start < 0.3 {
                DispatchQueue.main.async { if let p = CGEvent(source: nil)?.location, Trigger.overFinder(p) { Trigger.shared.popup() } }
            }
            maxCount = 0; moved = false; return
        }
        if maxCount == 0 { start = time }
        guard let t else { return }
        let x = t.load(fromByteOffset: 32, as: Float.self), y = t.load(fromByteOffset: 36, as: Float.self)
        if n == 3 && maxCount < 3 { origin = (x, y) }
        if n == 3 && (abs(x - origin.x) > 0.03 || abs(y - origin.y) > 0.03) { moved = true }
        maxCount = max(maxCount, n)
    }
}

// MARK: - 主程序
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let inbox = Inbox(), nav = Nav()
    var status: NSStatusItem?, window: NSWindow?, timer: Timer?

    func applicationDidFinishLaunching(_ n: Notification) {
        let first = !FileManager.default.fileExists(atPath: Paths.config.path)
        Store.shared.save()
        Store.shared.onChange = { [weak self] in self?.refresh() }
        refresh(); inbox.start()
        HubLink.shared.start(menu: { [weak self] in self?.menu() ?? NSMenu() }) { [weak self] in self?.refresh() }
        NSApp.servicesProvider = self; NSUpdateDynamicServices()
        // 用户授权辅助功能后自动生效，不用重启
        timer = .scheduledTimer(withTimeInterval: 5, repeats: true) { _ in Trigger.shared.update() }
        if first { nav.pane = .about; openSettings() }
    }
    func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows f: Bool) -> Bool { openSettings(); return true }

    func refresh() {
        Trigger.shared.update()
        if !MainActor.assumeIsolated({ HubLink.shared.managed }), Store.shared.c.showMenuBarIcon {
            guard status == nil else { return }
            let i = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            i.button?.image = NSImage(systemSymbolName: "contextualmenu.and.cursorarrow", accessibilityDescription: "右键助手")
            i.menu = menu(); status = i
        } else if let s = status { NSStatusBar.system.removeStatusItem(s); status = nil }
    }
    private func menu() -> NSMenu {
        let m = NSMenu()
        for (t, s, a) in [("设置…", "gearshape", #selector(openSettings)), ("用剪贴板文字生成二维码", "qrcode", #selector(qrClipboard)), ("取消剪切，恢复显示", "scissors", #selector(cancelCut)), ("-", "", nil), ("退出 右键助手", "power", #selector(quit))] as [(String, String, Selector?)] {
            if t == "-" { m.addItem(.separator()); continue }
            let i = m.addItem(withTitle: t, action: a, keyEquivalent: ""); i.target = self; i.identifier = .init(s)
        }
        return m
    }
    @objc func openSettings() {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            w.title = "右键助手设置"; w.isReleasedWhenClosed = false; w.contentView = NSHostingView(rootView: SettingsView(nav: nav)); w.center(); window = w
        }
        NSApp.activate(ignoringOtherApps: true); window?.makeKeyAndOrderFront(nil)
    }
    @objc func qrClipboard() {
        guard let s = NSPasteboard.general.string(forType: .string), !s.isEmpty else { return UI.alert("二维码", "剪贴板里没有文字。") }
        UI.showQR(s)
    }
    @objc func cancelCut() { Runner.queue.async { try? Cut.clear() } }
    @objc func quit() { NSApp.terminate(nil) }

    // 文字服务
    private func translate(_ p: NSPasteboard, _ base: String, _ q: [URLQueryItem]) {
        guard let s = p.string(forType: .string), var c = URLComponents(string: base) else { return }
        // 目标语言：含汉字译成英文，否则译成中文
        let zh = Engine.hanCount(s) > 0
        c.queryItems = q.map { URLQueryItem(name: $0.name, value: $0.value == "$t" ? String(s.prefix(1500)) : $0.value == "$l" ? (zh ? "en" : "zh-CN") : $0.value) }
        // “+” 在查询串里会被网站当成空格
        c.percentEncodedQuery = c.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        if let u = c.url { NSWorkspace.shared.open(u) }
    }
    @objc func translateGoogle(_ p: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        translate(p, "https://translate.google.com/", [.init(name: "sl", value: "auto"), .init(name: "tl", value: "$l"), .init(name: "op", value: "translate"), .init(name: "text", value: "$t")])
    }
    @objc func translateBaidu(_ p: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        guard let s = p.string(forType: .string), let q = String(s.prefix(1500)).addingPercentEncoding(withAllowedCharacters: .alphanumerics) else { return }
        if let u = URL(string: "https://fanyi.baidu.com/#auto/\(Engine.hanCount(s) > 0 ? "en" : "zh")/\(q)") { NSWorkspace.shared.open(u) }
    }
    @objc func makeQR(_ p: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        if let s = p.string(forType: .string) { UI.showQR(s) }
    }
}

/// 命令行模式，供自动测试使用：
///   右键助手 --run 动作 参数 当前文件夹 [文件…]
///   右键助手 --menu 当前文件夹 [文件…]      打印菜单
///   右键助手 --snapshot 输出目录            把各设置页渲染成图片
///   右键助手 --login on|off              开关登录时自动启动
///   右键助手 --fixname 名称 / --qr 文字 输出.png
func commandLine(_ a: [String]) -> Int32 {
    Engine.headless = true
    do {
        switch a[0] {
        case "--run": try Engine.run(Request(action: a[1], arg: a[2], paths: Array(a.dropFirst(4)), folder: a[3]))
        case "--login":
            if a.count > 1 { if a[1] == "on" { try SMAppService.mainApp.register() } else if a[1] == "off" { try SMAppService.mainApp.unregister() } }
            print(["未注册", "已开启", "需要在系统设置里允许", "找不到"][min(3, SMAppService.mainApp.status.rawValue)])
        case "--fixname": print(Engine.fixedName(a[1]) ?? "(不改)")
        case "--qr":
            let i = try ImageTools.qr(a[1]); var r = NSRect(origin: .zero, size: i.size)
            try ImageTools.save(i.cgImage(forProposedRect: &r, context: nil, hints: nil)!, a[2], .png)
        case "--menu":
            let sel = Array(a.dropFirst(2))
            func dump(_ n: [Node], _ d: Int) { for x in n { print(String(repeating: "  ", count: d) + x.title); dump(x.children, d + 1) } }
            dump(MenuBuilder.build(Config.load(), selection: sel, dirs: Set(sel.filter(Engine.isDir)), folder: a[1]), 0)
        case "--snapshot":
            _ = NSApplication.shared
            let nav = Nav(), v = NSHostingView(rootView: SettingsView(nav: nav))
            let w = NSWindow(contentRect: NSRect(x: -5000, y: 0, width: 800, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
            w.contentView = v; w.orderBack(nil)
            for (k, p) in Pane.allCases.enumerated() {
                nav.pane = p; RunLoop.main.run(until: Date().addingTimeInterval(0.4)); v.layoutSubtreeIfNeeded()
                let r = v.bitmapImageRepForCachingDisplay(in: v.bounds)!; v.cacheDisplay(in: v.bounds, to: r)
                try r.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: a[1] + "/\(k).png"))
            }
        default: throw Fail("未知命令 \(a[0])")
        }
        return 0
    } catch { FileHandle.standardError.write(Data("错误：\(error.localizedDescription)\n".utf8)); return 1 }
}

let args = Array(CommandLine.arguments.dropFirst())
if let f = args.first, ["--run", "--login", "--fixname", "--qr", "--menu", "--snapshot"].contains(f) { exit(commandLine(args)) }
let app = NSApplication.shared, delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
