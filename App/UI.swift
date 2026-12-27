import AppKit
import SwiftUI

// MARK: - 弹窗（可从任意线程调用）
enum UI {
    static func sync<T>(_ f: () throws -> T) rethrows -> T { Thread.isMainThread ? try f() : try DispatchQueue.main.sync(execute: f) }

    static func alert(_ t: String, _ m: String) {
        if Engine.headless { FileHandle.standardError.write(Data("\(t)：\(m)\n".utf8)); return }
        sync { let a = NSAlert(); a.messageText = t; a.informativeText = m; NSApp.activate(ignoringOtherApps: true); a.runModal() }
    }
    static func confirm(_ t: String, _ m: String, ok: String, danger: Bool = false) -> Bool {
        sync {
            let a = NSAlert(); a.messageText = t; a.informativeText = m; a.alertStyle = danger ? .critical : .informational
            let b = a.addButton(withTitle: ok); let c = a.addButton(withTitle: "取消"); c.keyEquivalent = "\u{1b}"
            // 危险操作不把回车绑到确认按钮上，避免误按
            if danger { b.hasDestructiveAction = true; b.keyEquivalent = "" }
            NSApp.activate(ignoringOtherApps: true)
            return a.runModal() == .alertFirstButtonReturn
        }
    }
    static func chooseFolder(_ t: String) throws -> String {
        if Engine.headless { throw Fail("需要选择文件夹") }
        return try sync {
            let p = NSOpenPanel(); p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true; p.message = t; p.prompt = "选择"
            NSApp.activate(ignoringOtherApps: true)
            guard p.runModal() == .OK, let u = p.url else { throw Cancelled() }
            return u.path
        }
    }
    static func savePanel(_ dir: String, _ name: String) throws -> URL {
        try sync {
            let p = NSSavePanel(); p.directoryURL = URL(fileURLWithPath: dir); p.nameFieldStringValue = name; p.message = "新建文件"; p.prompt = "新建"
            NSApp.activate(ignoringOtherApps: true)
            guard p.runModal() == .OK, let u = p.url else { throw Cancelled() }
            return u
        }
    }
    private static var askedOnce = false
    static func password(_ t: String, confirm: Bool) throws -> String {
        if Engine.headless {
            guard !askedOnce, let p = ProcessInfo.processInfo.environment["RCH_PASSWORD"] else { throw Fail("需要密码或密码不对") }
            askedOnce = true; return p
        }
        return try sync {
            var note = ""
            while true {
                let a = NSAlert(); a.messageText = t; a.informativeText = note
                let one = NSSecureTextField(frame: NSRect(x: 0, y: confirm ? 32 : 0, width: 260, height: 24)); one.placeholderString = "密码"
                let two = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24)); two.placeholderString = "再输入一次"
                let v = NSView(frame: NSRect(x: 0, y: 0, width: 260, height: confirm ? 56 : 24)); v.addSubview(one)
                if confirm { v.addSubview(two); one.nextKeyView = two }
                a.accessoryView = v; a.addButton(withTitle: "确定"); a.addButton(withTitle: "取消")
                a.window.initialFirstResponder = one; NSApp.activate(ignoringOtherApps: true)
                guard a.runModal() == .alertFirstButtonReturn else { throw Cancelled() }
                let s = one.stringValue
                if s.isEmpty { note = "密码不能为空"; continue }
                if confirm && s != two.stringValue { note = "两次输入不一致"; continue }
                return s
            }
        }
    }
    static func archiveOptions(_ name: String) throws -> Archive.Options {
        if Engine.headless { var o = Archive.Options(); o.name = name; return o }
        return try sync {
            let m = ArchiveForm(); m.o.name = name
            let a = NSAlert(); a.messageText = "自定义压缩"; a.addButton(withTitle: "压缩"); a.addButton(withTitle: "取消")
            let v = NSHostingView(rootView: ArchiveFormView(m: m)); v.frame = NSRect(x: 0, y: 0, width: 320, height: 230); a.accessoryView = v
            NSApp.activate(ignoringOtherApps: true)
            guard a.runModal() == .alertFirstButtonReturn else { throw Cancelled() }
            m.o.name = m.o.name.replacingOccurrences(of: "/", with: "-")
            if m.o.format.hasPrefix("tar") { m.o.password = ""; m.o.volume = "" }
            return m.o
        }
    }
    private static var windows: [NSWindow] = []
    static func show(_ title: String, _ v: NSView, _ size: NSSize) {
        sync {
            let w = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            w.title = title; w.contentView = v; w.isReleasedWhenClosed = false; w.center()
            windows.removeAll { !$0.isVisible }; windows.append(w)
            NSApp.activate(ignoringOtherApps: true); w.makeKeyAndOrderFront(nil)
        }
    }
    static func showText(_ title: String, _ text: String) {
        sync {
            show(title, NSHostingView(rootView: VStack(alignment: .trailing) {
                ScrollView { Text(text).font(.system(size: 12, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                Button("全部拷贝") { Engine.setClipboard(text) }
            }.padding()), NSSize(width: 640, height: 320))
        }
    }
    static func showQR(_ text: String) {
        do {
            let img = try ImageTools.qr(text)
            sync {
                show("二维码", NSHostingView(rootView: VStack(spacing: 12) {
                    Image(nsImage: img)
                    Text(text).lineLimit(2).foregroundColor(.secondary).frame(maxWidth: 320)
                    HStack {
                        Button("拷贝图片") { let p = NSPasteboard.general; p.clearContents(); p.writeObjects([img]) }
                        Button("存到桌面") {
                            do {
                                var r = NSRect(origin: .zero, size: img.size)
                                let o = Engine.unique(Paths.home + "/Desktop", "二维码.png")
                                try ImageTools.save(img.cgImage(forProposedRect: &r, context: nil, hints: nil)!, o, .png); Engine.reveal([o])
                            } catch { alert("保存失败", error.localizedDescription) }
                        }
                    }
                }.padding()), NSSize(width: 360, height: 450))
            }
        } catch { alert("二维码", error.localizedDescription) }
    }
}

final class ArchiveForm: ObservableObject { @Published var o = Archive.Options() }
struct ArchiveFormView: View {
    @ObservedObject var m: ArchiveForm
    var body: some View {
        Form {
            TextField("名称", text: $m.o.name).disabled(m.o.separate)
            Picker("格式", selection: $m.o.format) { ForEach(["zip", "7z", "tar", "tar.gz", "tar.xz"], id: \.self) { Text($0) } }
            Picker("级别", selection: $m.o.level) { Text("仅打包（最快）").tag(0); Text("快速").tag(1); Text("标准").tag(5); Text("最小").tag(9) }.disabled(m.o.format.hasPrefix("tar"))
            Group {
                SecureField("密码", text: $m.o.password)
                Picker("分卷", selection: $m.o.volume) { Text("不分卷").tag(""); ForEach(["10m", "100m", "1g", "4g"], id: \.self) { Text($0.uppercased() + "B").tag($0) } }
            }.disabled(m.o.format.hasPrefix("tar"))
            Toggle("每个项目单独压缩", isOn: $m.o.separate)
            Toggle("完成后把原文件移到废纸篓", isOn: $m.o.delete)
        }
    }
}

// MARK: - 长任务提示
enum HUD {
    static var current: Process?
    static func during<T>(_ t: String, _ f: () throws -> T) throws -> T {
        if Engine.headless { return try f() }
        var panel: NSPanel?
        let show = DispatchWorkItem {
            let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 260, height: 64), styleMask: [.titled, .nonactivatingPanel, .utilityWindow], backing: .buffered, defer: false)
            p.title = "右键助手"; p.level = .floating; p.isReleasedWhenClosed = false
            p.contentView = NSHostingView(rootView: HStack { ProgressView().controlSize(.small); Text(t); Spacer(); Button("取消") { HUD.current?.terminate() } }.padding())
            p.center(); p.orderFrontRegardless(); panel = p
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: show)
        defer { show.cancel(); DispatchQueue.main.async { panel?.close() } }
        return try f()
    }
}

// MARK: - 配置存储
final class Store: ObservableObject {
    static let shared = Store()
    @Published var c = Config.load() { didSet { if c != oldValue { save(); onChange?() } } }
    var onChange: (() -> Void)?
    func save() {
        do {
            try FileManager.default.createDirectory(at: Paths.requests, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try c.encoded().write(to: Paths.config, options: .atomic)
        } catch { UI.alert("保存设置失败", error.localizedDescription) }
    }
    func addCommon(_ dirs: [String]) throws {
        let new = dirs.filter { d in !c.commonDirs.contains { $0.value == d } }
        guard !new.isEmpty else { throw Fail("已经在常用目录里了。") }
        c.commonDirs += new.map { Item(id: UUID().uuidString, title: Engine.name($0), value: $0, custom: true) }
    }
}

// MARK: - 设置窗口
enum Pane: String, CaseIterable, Identifiable {
    case general = "通用", newFile = "新建文件", apps = "进入 App", common = "常用目录", copyMove = "复制/移动/发送", ops = "文件操作"
    case archive = "压缩与解压", image = "图片转换", icon = "文件夹图标", trigger = "触发方式", about = "权限与关于"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .general: return "gearshape"; case .newFile: return "doc.badge.plus"; case .apps: return "arrow.up.forward.app"
        case .common: return "star"; case .copyMove: return "arrow.right.square"; case .ops: return "wrench.and.screwdriver"
        case .archive: return "doc.zipper"; case .image: return "photo"; case .icon: return "folder"
        case .trigger: return "cursorarrow.click.2"; case .about: return "lock.shield"
        }
    }
}
final class Nav: ObservableObject { @Published var pane: Pane = .general }

struct SettingsView: View {
    @ObservedObject var nav: Nav
    @ObservedObject var s = Store.shared
    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Pane.allCases) { p in
                    Button { nav.pane = p } label: {
                        Label(p.rawValue, systemImage: p.symbol).frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 6).padding(.horizontal, 8).contentShape(Rectangle())
                            .background(RoundedRectangle(cornerRadius: 6).fill(nav.pane == p ? Color.accentColor.opacity(0.22) : .clear))
                    }.buttonStyle(.plain)
                }
                Spacer()
            }.padding(10).frame(width: 170)
            Divider()
            VStack(alignment: .leading, spacing: 10) { content }.padding(18).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }.frame(minWidth: 740, minHeight: 540)
    }
    @ViewBuilder var content: some View {
        switch nav.pane {
        case .general: GeneralPane(s: s)
        case .newFile:
            HStack { Toggle("启用", isOn: $s.c.enableNewFiles); Toggle("新建后自动打开", isOn: $s.c.openNewFile); Toggle("通过窗口命名和选位置", isOn: $s.c.newFileViaWindow) }
            ItemList(items: $s.c.newFiles, defaults: Defaults.newFiles, detail: { "." + $0.value }, add: ("添加模板文件…", addTemplate))
        case .apps:
            HStack { Toggle("启用", isOn: $s.c.enableApps); Toggle("合并到子菜单", isOn: $s.c.mergeApps); Toggle("终端、iTerm2 在新标签页打开", isOn: $s.c.openTerminalInTab) }
            Text("没安装的 app 不会出现在右键菜单里。").foregroundColor(.secondary)
            ItemList(items: $s.c.apps, defaults: Defaults.apps, detail: { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0.id) == nil ? "未安装" : "" }, add: ("添加 App…", addApp))
        case .common:
            Toggle("启用", isOn: $s.c.enableCommonDirs)
            ItemList(items: $s.c.commonDirs, defaults: Defaults.commonDirs, detail: \.value, add: ("添加目录…", { addDir(\.commonDirs) }))
        case .copyMove:
            Toggle("启用「复制文件到」", isOn: $s.c.enableCopyTo)
            ItemList(items: $s.c.copyDirs, defaults: Defaults.targetDirs, detail: \.value, add: ("添加目录…", { addDir(\.copyDirs) }))
            Toggle("启用「移动文件到」", isOn: $s.c.enableMoveTo)
            ItemList(items: $s.c.moveDirs, defaults: Defaults.targetDirs, detail: \.value, add: ("添加目录…", { addDir(\.moveDirs) }))
            Text("发送文件到")
            ItemList(items: $s.c.sendTo, defaults: Defaults.sendTo)
        case .ops:
            HStack { Toggle("合并到子菜单", isOn: $s.c.mergeFileOps); Toggle("彻底删除前再次确认", isOn: $s.c.confirmDelete) }
            HStack { Toggle("剪切时隐藏选中的文件", isOn: $s.c.hideOnCut); Toggle("拷贝路径时用真实路径（解析替身链接）", isOn: $s.c.copyRealPath) }
            ItemList(items: $s.c.fileOps, defaults: Defaults.fileOps)
        case .archive:
            HStack { Toggle("启用", isOn: $s.c.enableArchives); Toggle("合并到子菜单", isOn: $s.c.mergeArchives) }
            Text("“删除原文件”会先校验压缩包，再把原文件移到废纸篓。").foregroundColor(.secondary)
            ItemList(items: $s.c.archives, defaults: Defaults.archives)
        case .image:
            HStack { Toggle("启用", isOn: $s.c.enableImages); Toggle("合并到子菜单", isOn: $s.c.mergeImages) }
            ItemList(items: $s.c.images, defaults: Defaults.images)
        case .icon:
            HStack {
                Toggle("启用", isOn: $s.c.enableIcons)
                Picker("自定义图标尺寸", selection: $s.c.customIconSize) { ForEach([64, 128, 256, 512], id: \.self) { Text("\($0)") } }.frame(width: 200)
            }
            ItemList(items: $s.c.icons, defaults: Defaults.icons, add: ("添加图标图片…", addIcon))
        case .trigger: TriggerPane(s: s)
        case .about: AboutPane()
        }
    }
    func pick(_ setup: (NSOpenPanel) -> Void) -> [URL] {
        let p = NSOpenPanel(); p.allowsMultipleSelection = true; setup(p); return p.runModal() == .OK ? p.urls : []
    }
    func addDir(_ k: WritableKeyPath<Config, [Item]>) {
        for u in pick({ $0.canChooseDirectories = true; $0.canChooseFiles = false }) {
            s.c[keyPath: k].append(Item(id: UUID().uuidString, title: u.lastPathComponent, value: u.path, custom: true))
        }
    }
    func addApp() {
        for u in pick({ $0.directoryURL = URL(fileURLWithPath: "/Applications"); $0.allowedContentTypes = [.application] }) {
            guard let id = Bundle(url: u)?.bundleIdentifier, !s.c.apps.contains(where: { $0.id == id }) else { continue }
            s.c.apps.append(Item(id: id, title: u.deletingPathExtension().lastPathComponent, custom: true))
        }
    }
    func importFile(_ u: URL, _ dir: URL) -> String? {
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let n = UUID().uuidString + (u.pathExtension.isEmpty ? "" : "." + u.pathExtension)
            try FileManager.default.copyItem(at: u, to: dir.appendingPathComponent(n)); return n
        } catch { UI.alert("添加失败", error.localizedDescription); return nil }
    }
    func addTemplate() {
        for u in pick({ $0.canChooseFiles = true }) {
            guard let n = importFile(u, Paths.templates) else { continue }
            s.c.newFiles.append(Item(id: UUID().uuidString, title: u.deletingPathExtension().lastPathComponent, value: u.pathExtension, template: n, custom: true))
        }
    }
    func addIcon() {
        for u in pick({ $0.allowedContentTypes = [.image] }) {
            guard let n = importFile(u, Paths.icons) else { continue }
            s.c.icons.append(Item(id: UUID().uuidString, title: u.deletingPathExtension().lastPathComponent, value: n, custom: true))
        }
    }
}

/// 通用列表：勾选启用、改名、拖拽排序、增删、重置。
struct ItemList: View {
    @Binding var items: [Item]
    let defaults: [Item]
    var detail: (Item) -> String = { _ in "" }
    var add: (String, () -> Void)?
    var body: some View {
        List {
            ForEach($items) { $i in
                HStack {
                    Toggle("", isOn: $i.enabled).labelsHidden()
                    TextField("显示名称", text: $i.title).textFieldStyle(.plain)
                    Text(detail(i)).foregroundColor(.secondary).lineLimit(1).truncationMode(.middle).frame(maxWidth: 260, alignment: .trailing)
                    if i.custom || add != nil {
                        Button { let id = i.id; items.removeAll { $0.id == id } } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless).help("从菜单移除")
                    }
                    Image(systemName: "line.3.horizontal").foregroundColor(.secondary).help("拖动排序")
                }
            }.onMove { items.move(fromOffsets: $0, toOffset: $1) }
        }.frame(minHeight: 90)
        HStack {
            if let add { Button(add.0, action: add.1) }
            Spacer()
            Button("恢复默认") { if UI.confirm("恢复这个列表的默认内容？", "自己添加的项目会从列表移除。", ok: "恢复") { items = defaults } }
        }
    }
}

struct GeneralPane: View {
    @ObservedObject var s: Store
    var body: some View {
        Group {
            Toggle("登录时自动启动", isOn: Binding(get: { Login.on }, set: { Login.set($0); s.objectWillChange.send() }))
            Toggle("显示菜单栏图标", isOn: $s.c.showMenuBarIcon)
            Toggle("右键菜单显示图标", isOn: $s.c.showMenuIcons)
            Toggle("操作完成后播放提示音", isOn: $s.c.sound)
            Picker("使用范围", selection: $s.c.includeExternal) { Text("系统磁盘").tag(false); Text("系统磁盘 + 外接磁盘").tag(true) }.frame(width: 300)
        }
        Divider()
        Text("黑名单：这些文件夹里不显示菜单")
        List { ForEach(s.c.blacklist, id: \.self) { p in
            HStack { Text(p); Spacer(); Button { s.c.blacklist.removeAll { $0 == p } } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless) }
        } }.frame(minHeight: 80)
        Button("添加文件夹…") { if let p = try? UI.chooseFolder("加入黑名单"), !s.c.blacklist.contains(p) { s.c.blacklist.append(p) } }
        Divider()
        HStack {
            Button("导出设置…") {
                let p = NSSavePanel(); p.nameFieldStringValue = "右键助手设置.json"
                guard p.runModal() == .OK, let u = p.url else { return }
                do { try s.c.encoded().write(to: u) } catch { UI.alert("导出失败", error.localizedDescription) }
            }
            Button("导入设置…") {
                let p = NSOpenPanel(); p.allowedContentTypes = [.json]
                guard p.runModal() == .OK, let u = p.url else { return }
                do { s.c = try Config.decode(Data(contentsOf: u)) } catch { UI.alert("导入失败", "文件不是有效的设置。") }
            }
            Spacer()
            Button("全部恢复默认") { if UI.confirm("所有设置恢复默认？", "", ok: "恢复") { s.c = Config() } }
        }
    }
}

struct TriggerPane: View {
    @ObservedObject var s: Store
    var body: some View {
        Text("系统不允许在 iCloud、OneDrive、Google Drive 等云文件夹的右键菜单里加内容。打开下面任意一种方式，就能在访达里直接呼出助手菜单：").fixedSize(horizontal: false, vertical: true)
        HStack {
            Toggle("按住修饰键 + 右键", isOn: $s.c.trigRight)
            Picker("", selection: $s.c.trigModifier) { Text("⌥ Option").tag("option"); Text("⌘ Command").tag("command"); Text("⌃ Control").tag("control"); Text("⇧ Shift").tag("shift") }.labelsHidden().frame(width: 130)
        }
        Toggle("鼠标中键点击", isOn: $s.c.trigMiddle)
        Toggle("触控板三指轻点", isOn: $s.c.trigThreeFinger)
        Text("使用时先选中文件，再触发；菜单针对当前选中的文件。\n需要「辅助功能」权限，第一次使用时系统还会询问是否允许控制访达，用来读取选中的文件。").foregroundColor(.secondary)
        HStack {
            Text(AXIsProcessTrusted() ? "辅助功能：已授权" : "辅助功能：未授权")
            Button("去授权") { Trigger.askPermission() }
        }
        Divider()
        Text("另外，访达窗口工具栏也可以放一个按钮：访达 › 显示 › 自定工具栏，拖入「右键助手」。")
    }
}

struct AboutPane: View {
    func open(_ s: String) { NSWorkspace.shared.open(URL(string: s)!) }
    var body: some View {
        Text("右键助手 \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")").font(.title2)
        Text("访达扩展：" + (Ext.enabled ? "已启用" : "未启用，右键菜单不会出现")).foregroundColor(Ext.enabled ? .primary : .red)
        Button("打开扩展设置") { Ext.openSettings() }
        Text("部分文件夹打不开或改不了时，给「完全磁盘访问权限」：")
        Button("打开完全磁盘访问设置") { open("x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") }
        Divider()
        Text("选中任意文字后，右键 › 服务 里有「谷歌翻译」「百度翻译」「转换成二维码」。翻译会把选中的文字发到对应网站。").fixedSize(horizontal: false, vertical: true)
        Text("压缩内核 7-Zip（LGPL），WebP 编码 libwebp（BSD）。许可文本在 app 的 Resources/Licenses 里。").foregroundColor(.secondary)
    }
}
