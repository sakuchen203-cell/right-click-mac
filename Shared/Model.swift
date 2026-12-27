import AppKit
import UniformTypeIdentifiers

let appBundleID = "local.rightclick.helper"
/// 「快截」截图工具；没安装时相关菜单自动隐藏
let kuaijieID = "local.kuaijie.app"

// MARK: - 路径
enum Paths {
    /// 沙盒里 NSHomeDirectory() 指向容器，所以从系统账户信息取真实主目录。
    static let home: String = {
        if let pw = getpwuid(getuid()) { return String(cString: pw.pointee.pw_dir) }
        return NSHomeDirectory()
    }()
    static let support: URL = {
        if let p = ProcessInfo.processInfo.environment["RCH_SUPPORT"] { return URL(fileURLWithPath: p) }
        return URL(fileURLWithPath: home + "/Library/Application Support/RightClickHelper")
    }()
    static var config: URL { support.appendingPathComponent("config.json") }
    static var requests: URL { support.appendingPathComponent("requests") }
    static var templates: URL { support.appendingPathComponent("Templates") }
    static var icons: URL { support.appendingPathComponent("Icons") }
    static var cutState: URL { support.appendingPathComponent("cut.json") }
}

// MARK: - 配置
struct Item: Codable, Identifiable, Equatable {
    var id: String
    var title: String
    var enabled = true
    /// 新建文件：扩展名；目录类：路径；图标类：自定义图片文件名
    var value = ""
    /// 新建文件：模板文件名（空表示创建空文件）
    var template = ""
    var custom = false
}

struct Config: Codable, Equatable {
    var newFiles = Defaults.newFiles
    var apps = Defaults.apps
    var commonDirs = Defaults.commonDirs
    var copyDirs = Defaults.targetDirs
    var moveDirs = Defaults.targetDirs
    var fileOps = Defaults.fileOps
    var sendTo = Defaults.sendTo
    var archives = Defaults.archives
    var images = Defaults.images
    var icons = Defaults.icons

    var enableNewFiles = true, enableApps = true, enableCommonDirs = true
    var enableCopyTo = true, enableMoveTo = true, enableArchives = true
    var enableImages = true, enableIcons = true
    var mergeApps = true, mergeFileOps = false, mergeArchives = true, mergeImages = true

    var showMenuBarIcon = true, showMenuIcons = true, sound = true
    var openNewFile = false, newFileViaWindow = false
    var confirmDelete = true, hideOnCut = false
    var copyRealPath = false, openTerminalInTab = false
    var includeExternal = true
    var blacklist: [String] = []
    var customIconSize = 128
    var trigRight = false, trigMiddle = false, trigThreeFinger = false
    var trigModifier = "option"

    /// 用默认值补齐旧配置里缺少的字段，升级后不会丢设置。
    static func load(from url: URL = Paths.config) -> Config {
        guard let data = try? Data(contentsOf: url) else { return Config() }
        return (try? decode(data)) ?? Config()
    }
    static func decode(_ data: Data) throws -> Config {
        guard let saved = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              var base = try JSONSerialization.jsonObject(with: JSONEncoder().encode(Config())) as? [String: Any]
        else { throw CocoaError(.fileReadCorruptFile) }
        for (k, v) in saved where base[k] != nil { base[k] = v }
        var c = try JSONDecoder().decode(Config.self, from: JSONSerialization.data(withJSONObject: base))
        // 这几个列表的项目由程序决定，升级时补上新增的、去掉已取消的，保留用户的排序、改名和勾选
        for (k, d) in [(\Config.fileOps, Defaults.fileOps), (\.sendTo, Defaults.sendTo), (\.archives, Defaults.archives), (\.images, Defaults.images)] as [(WritableKeyPath<Config, [Item]>, [Item])] {
            c[keyPath: k].removeAll { i in !d.contains { $0.id == i.id } }
            c[keyPath: k] += d.filter { i in !c[keyPath: k].contains { $0.id == i.id } }
        }
        return c
    }
    func encoded() throws -> Data {
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try e.encode(self)
    }
}

enum Defaults {
    static func f(_ id: String, _ t: String, _ ext: String, _ on: Bool = true) -> Item {
        Item(id: id, title: t, enabled: on, value: ext, template: "\(id).\(ext)")
    }
    static let newFiles = [
        Item(id: "txt", title: "TXT 文本", value: "txt"),
        Item(id: "md", title: "Markdown", value: "md"),
        f("rtf", "RTF 富文本", "rtf"), f("xml", "XML", "xml"),
        f("word", "Word 文档", "docx"), f("excel", "Excel 表格", "xlsx"), f("ppt", "PPT 演示", "pptx"),
        f("pages", "Pages 文稿", "pages"), f("numbers", "Numbers 表格", "numbers"), f("keynote", "Keynote 讲演", "key", false),
        f("wps", "WPS 文字", "wps", false), f("et", "WPS 表格", "et", false), f("dps", "WPS 演示", "dps", false),
        f("psd", "Photoshop PSD", "psd", false), f("ai", "Illustrator AI", "ai", false),
    ]
    static func a(_ id: String, _ t: String) -> Item { Item(id: id, title: t) }
    /// id 是 Bundle ID；没有安装的 app 不会出现在右键菜单里。
    static let apps = [
        a("com.apple.Terminal", "终端"), a("com.googlecode.iterm2", "iTerm2"), a("dev.warp.Warp-Stable", "Warp"),
        a("co.zeit.hyper", "Hyper"), a("org.tabby", "Tabby"), a("com.microsoft.VSCode", "VSCode"),
        a("com.microsoft.visual-studio", "Visual Studio"), a("com.sublimetext.4", "Sublime Text"),
        a("com.sublimemerge", "Sublime Merge"), a("com.jetbrains.intellij", "IDEA"), a("com.jetbrains.pycharm", "PyCharm"),
        a("com.jetbrains.WebStorm", "WebStorm"), a("com.jetbrains.PhpStorm", "PhpStorm"), a("com.jetbrains.goland", "GoLand"),
        a("com.jetbrains.CLion", "CLion"), a("com.jetbrains.rider", "Rider"), a("com.jetbrains.rubymine", "RubyMine"),
        a("com.jetbrains.datagrip", "DataGrip"), a("com.jetbrains.AppCode", "AppCode"),
        a("com.google.android.studio", "Android Studio"), a("org.gnu.Emacs", "Emacs"), a("io.dcloud.HBuilderX", "HBuilderX"),
        a("abnerworks.Typora", "Typora"), a("com.github.marktext.marktext", "MarkText"), a("md.obsidian", "Obsidian"),
        a("com.coteditor.CotEditor", "CotEditor"),
    ]
    static func d(_ t: String, _ sub: String) -> Item { Item(id: sub, title: t, value: Paths.home + "/" + sub) }
    static let commonDirs = [d("桌面", "Desktop"), d("文稿", "Documents"), d("下载", "Downloads"), d("图片", "Pictures"),
                             Item(id: "Applications", title: "应用程序", value: "/Applications")]
    static let targetDirs = [d("桌面", "Desktop"), d("文稿", "Documents"), d("下载", "Downloads")]
    static let fileOps = [
        a("copyPath", "拷贝路径"), a("copyName", "拷贝文件(夹)名称"), a("cut", "剪切"), a("copy", "拷贝"), a("paste", "粘贴"),
        a("delete", "彻底删除"), a("hideSelected", "隐藏已选文件"), a("unhideSelected", "取消隐藏已选文件"),
        a("hideAll", "隐藏所有文件"), a("unhideAll", "取消隐藏所有文件"), a("toggleExtension", "隐藏/显示文件扩展名"),
        a("folderByName", "根据文件名新建文件夹"), a("dissolve", "解散文件夹"), a("fixName", "修复乱码文件名"),
        a("grantWrite", "授予写入权限"), a("wallpaper", "设置为墙纸"), a("info", "文件信息"),
        a("addCommonDir", "添加到常用目录"), a("kjCapture", "截图存到这里"), a("kjPin", "贴到屏幕上"),
        a("kjOCR", "识别图中文字"), a("kjTranslate", "翻译图中文字"),
    ]
    static let sendTo = [a("airdrop", "隔空投送"), a("mail", "邮件"), a("messages", "信息"), a("desktopAlias", "发送快捷方式到桌面")]
    static let archives: [Item] = {
        var r: [Item] = []
        for x in ["zip", "7z"] {
            r += [a("c|\(x)", "压缩为 \(x)"), a("c|\(x)|del", "压缩为 \(x) 并删除原文件"),
                  a("c|\(x)|sep", "压缩到单独的 \(x)"), a("c|\(x)|sep|del", "压缩到单独的 \(x) 并删除原文件"),
                  a("c|\(x)|fast", "秒速打包为 \(x)"), a("c|\(x)|fast|del", "秒速打包为 \(x) 并删除原文件"),
                  a("c|\(x)|fast|sep", "秒速打包到单独的 \(x)"), a("c|\(x)|fast|sep|del", "秒速打包到单独的 \(x) 并删除原文件"),
                  a("c|\(x)|enc", "加密压缩为 \(x)"), a("c|\(x)|enc|sep", "加密压缩到单独的 \(x)")]
        }
        r += [a("custom", "自定义压缩…"), a("x|here", "解压到当前文件夹"), a("x|here|del", "解压到当前文件夹并删除原压缩包"),
              a("x|sep", "解压到单独文件夹"), a("x|sep|del", "解压到单独文件夹并删除原压缩包")]
        let on: Set = ["c|zip", "c|7z", "c|zip|sep", "c|zip|fast", "c|zip|enc", "custom", "x|here", "x|sep", "x|sep|del"]
        return r.map { var i = $0; i.enabled = on.contains(i.id); return i }
    }()
    static let images = [a("jpg", "转为 JPG"), a("png", "转为 PNG"), a("heic", "转为 HEIC"), a("webp", "转为 WebP"),
                         a("icns", "转为 ICNS"), a("iosicon", "转为 iOS 图标集"), a("macicon", "转为 Mac 图标集")]
    /// value = "SF 符号|色相(0-1，-1 不变色)"
    static func ic(_ id: String, _ t: String, _ v: String) -> Item { Item(id: id, title: t, value: v) }
    static let icons = [
        ic("picture", "图片", "photo|-1"), ic("music", "音乐", "music.note|-1"), ic("video", "视频", "film|-1"),
        ic("book", "书本", "book|-1"), ic("cloud", "云端", "cloud|-1"), ic("calendar", "日历", "calendar|-1"),
        ic("mail", "邮件", "envelope|-1"), ic("red", "红色", "|0.0"), ic("orange", "橙色", "|0.08"),
        ic("yellow", "黄色", "|0.14"), ic("green", "绿色", "|0.36"), ic("purple", "紫色", "|0.76"),
    ]
}

// MARK: - 请求（扩展 → 主程序）
struct Request: Codable {
    var action: String
    var arg = ""
    var paths: [String] = []
    var folder = ""
    var time = Date().timeIntervalSince1970
}

// MARK: - 菜单
struct Node {
    var title: String
    var symbol = ""
    var iconPath = ""
    var request: Request?
    var children: [Node] = []
    static let separator = Node(title: "-")
}

enum MenuBuilder {
    static let archiveExts: Set = ["zip", "7z", "rar", "tar", "gz", "tgz", "bz2", "tbz", "tbz2", "xz", "txz", "zst", "lzma",
                                   "cab", "iso", "jar", "war", "apk", "ipa", "cpio", "lzh", "arj", "xar"]
    static let opSymbols = ["copyPath": "link", "copyName": "textformat", "cut": "scissors", "copy": "doc.on.doc", "paste": "doc.on.clipboard",
        "delete": "trash.slash", "hideSelected": "eye.slash", "unhideSelected": "eye", "hideAll": "eye.slash.fill", "unhideAll": "eye.fill",
        "toggleExtension": "ellipsis.rectangle", "folderByName": "folder.badge.plus", "dissolve": "folder.badge.minus",
        "fixName": "character.bubble", "grantWrite": "lock.open", "wallpaper": "photo.on.rectangle", "info": "info.circle",
        "addCommonDir": "star", "kjCapture": "camera.viewfinder", "kjPin": "pin", "kjOCR": "text.viewfinder", "kjTranslate": "translate", "airdrop": "dot.radiowaves.left.and.right",
        "mail": "envelope", "messages": "message", "desktopAlias": "arrowshape.turn.up.right"]

    static func blocked(_ c: Config, _ path: String) -> Bool {
        if !c.includeExternal && path.hasPrefix("/Volumes/") { return true }
        return c.blacklist.contains { path == $0 || path.hasPrefix($0.hasSuffix("/") ? $0 : $0 + "/") }
    }
    static func isImage(_ p: String) -> Bool {
        UTType(filenameExtension: (p as NSString).pathExtension)?.conforms(to: .image) ?? false
    }
    static func isArchive(_ p: String) -> Bool { archiveExts.contains((p as NSString).pathExtension.lowercased()) }

    /// selection 为空表示在空白处点击。dirs 是 selection 中的文件夹。
    static func build(_ c: Config, selection: [String], dirs: Set<String>, folder: String) -> [Node] {
        if blocked(c, selection.first ?? folder) { return [] }
        let sel = !selection.isEmpty
        let target = selection.count == 1 && dirs.contains(selection[0]) ? selection[0] : folder
        func req(_ a: String, _ arg: String = "") -> Request { Request(action: a, arg: arg, paths: selection, folder: folder) }
        func on(_ l: [Item]) -> [Item] { l.filter(\.enabled) }
        var groups: [[Node]] = []
        func add(_ title: String, _ symbol: String, _ nodes: [Node], merge: Bool = true) {
            guard !nodes.isEmpty else { return }
            groups.append(merge ? [Node(title: title, symbol: symbol, children: nodes)] : nodes)
        }

        if c.enableNewFiles {
            add("新建文件", "doc.badge.plus", on(c.newFiles).map {
                Node(title: $0.title, symbol: "doc", request: Request(action: "new", arg: $0.id, paths: selection, folder: target)) })
        }
        if c.enableApps {
            add("进入 App", "arrow.up.forward.app", on(c.apps).compactMap { i in
                guard let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: i.id) else { return nil }
                return Node(title: (c.mergeApps ? "" : "进入 ") + i.title, iconPath: u.path, request: req("open", i.id))
            }, merge: c.mergeApps)
        }
        if c.enableCommonDirs { add("常用目录", "star", dirNodes(on(c.commonDirs), { req("goto", $0) }, choose: false)) }
        if sel {
            if c.enableCopyTo { add("复制文件到", "plus.square.on.square", dirNodes(on(c.copyDirs), { req("copyTo", $0) }, choose: true)) }
            if c.enableMoveTo { add("移动文件到", "arrow.right.square", dirNodes(on(c.moveDirs), { req("moveTo", $0) }, choose: true)) }
            add("发送文件到", "paperplane", on(c.sendTo).map { Node(title: $0.title, symbol: opSymbols[$0.id] ?? "", request: req($0.id)) })
        }

        let onlyBG: Set = ["hideAll", "unhideAll", "kjCapture"], both: Set = ["copyPath", "paste", "info", "addCommonDir"]
        let ops = on(c.fileOps).compactMap { i -> Node? in
            if sel ? onlyBG.contains(i.id) : !(onlyBG.contains(i.id) || both.contains(i.id)) { return nil }
            switch i.id {
            case "dissolve" where !selection.allSatisfy(dirs.contains): return nil
            case "folderByName" where !selection.contains(where: { !dirs.contains($0) }): return nil
            case "toggleExtension" where !selection.contains(where: { !($0 as NSString).pathExtension.isEmpty }): return nil
            case "addCommonDir" where sel && !selection.contains(where: dirs.contains): return nil
            case "wallpaper" where !(selection.count == 1 && isImage(selection[0])): return nil
            case "kjPin" where !selection.allSatisfy(isImage): return nil
            case "kjOCR" where !(selection.count == 1 && isImage(selection[0])), "kjTranslate" where !(selection.count == 1 && isImage(selection[0])): return nil
            default: break
            }
            if i.id.hasPrefix("kj"), NSWorkspace.shared.urlForApplication(withBundleIdentifier: kuaijieID) == nil { return nil }
            return Node(title: i.title, symbol: opSymbols[i.id] ?? "", request: req(i.id))
        }
        add("文件（夹）操作", "wrench.and.screwdriver", ops, merge: c.mergeFileOps)

        if sel {
            if c.enableImages && selection.allSatisfy({ isImage($0) && !dirs.contains($0) }) {
                add("图片转换", "photo", on(c.images).map { Node(title: $0.title, symbol: "photo", request: req("convert", $0.id)) }, merge: c.mergeImages)
            }
            if c.enableArchives {
                let arch = selection.allSatisfy { isArchive($0) && !dirs.contains($0) }
                add("压缩/解压", "doc.zipper", on(c.archives).filter { !$0.id.hasPrefix("x|") || arch }.map {
                    Node(title: $0.title, symbol: "doc.zipper", request: req("archive", $0.id)) }, merge: c.mergeArchives)
            }
            if c.enableIcons {
                var n = on(c.icons).map { Node(title: $0.title, symbol: $0.custom ? "photo" : ($0.value.components(separatedBy: "|")[0].isEmpty ? "folder.fill" : $0.value.components(separatedBy: "|")[0]), request: req("icon", $0.id)) }
                if !n.isEmpty { n += [.separator, Node(title: "恢复默认图标", symbol: "arrow.uturn.backward", request: req("icon", "")) ] }
                add("文件(夹)图标", "folder", n)
            }
        }
        return Array(groups.joined())
    }
    private static func dirNodes(_ l: [Item], _ r: (String) -> Request, choose: Bool) -> [Node] {
        var n = l.map { Node(title: $0.title, symbol: "folder", request: r($0.value)) }
        if choose { if !n.isEmpty { n.append(.separator) }; n.append(Node(title: "选择文件夹…", symbol: "folder.badge.questionmark", request: r(""))) }
        return n
    }

    /// 访达会复制菜单并丢掉 representedObject，只保留 tag，所以请求按 tag 存在数组里。
    static func menu(_ nodes: [Node], icons: Bool, target: AnyObject, action: Selector, store: inout [Request]) -> NSMenu {
        let m = NSMenu(); m.autoenablesItems = false
        for n in nodes {
            if n.title == "-" { m.addItem(.separator()); continue }
            let i = NSMenuItem(title: n.title, action: nil, keyEquivalent: "")
            if icons {
                if !n.iconPath.isEmpty { i.image = NSWorkspace.shared.icon(forFile: n.iconPath) }
                else if !n.symbol.isEmpty { i.image = NSImage(systemSymbolName: n.symbol, accessibilityDescription: nil) }
                if !n.iconPath.isEmpty { i.image?.size = NSSize(width: 16, height: 16) }
            }
            if let r = n.request { i.tag = store.count; store.append(r); i.action = action; i.target = target }
            if !n.children.isEmpty { i.submenu = menu(n.children, icons: icons, target: target, action: action, store: &store) }
            m.addItem(i)
        }
        return m
    }
}
