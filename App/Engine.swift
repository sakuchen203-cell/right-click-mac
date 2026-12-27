import AppKit
import CryptoKit

struct Fail: LocalizedError { var errorDescription: String?; init(_ s: String) { errorDescription = s } }
struct Cancelled: Error {}

/// 所有文件动作。除非特别说明，绝不覆盖已有文件：重名时自动加编号。
enum Engine {
    static let fm = FileManager.default
    /// 命令行测试模式：不弹窗，提示直接用默认回答。
    static var headless = false
    /// 测试模式用独立剪贴板，不影响用户正在用的内容。
    static var board: NSPasteboard { headless ? NSPasteboard(name: .init("rch-test-" + Paths.support.lastPathComponent)) : .general }

    // MARK: 工具
    static func exists(_ p: String) -> Bool { (try? fm.attributesOfItem(atPath: p)) != nil }
    static func isDir(_ p: String) -> Bool { var d: ObjCBool = false; return fm.fileExists(atPath: p, isDirectory: &d) && d.boolValue }
    static func isPlainDir(_ p: String) -> Bool { isDir(p) && !NSWorkspace.shared.isFilePackage(atPath: p) && !isLink(p) }
    static func isLink(_ p: String) -> Bool { (try? fm.destinationOfSymbolicLink(atPath: p)) != nil }
    static func parent(_ p: String) -> String { (p as NSString).deletingLastPathComponent }
    static func name(_ p: String) -> String { (p as NSString).lastPathComponent }

    static func unique(_ dir: String, _ name: String) -> String {
        let ns = name as NSString
        var ext = ns.pathExtension, stem = ns.deletingPathExtension
        if stem.hasSuffix(".tar") { stem = (stem as NSString).deletingPathExtension; ext = "tar." + ext }
        var p = (dir as NSString).appendingPathComponent(name), i = 2
        while exists(p) { p = (dir as NSString).appendingPathComponent(ext.isEmpty ? "\(stem) \(i)" : "\(stem) \(i).\(ext)"); i += 1 }
        return p
    }
    static func reveal(_ paths: [String]) {
        if headless { paths.forEach { print($0) }; return }
        DispatchQueue.main.async { NSWorkspace.shared.activateFileViewerSelecting(paths.map { URL(fileURLWithPath: $0) }) }
    }
    static func setClipboard(_ s: String) { let p = board; p.clearContents(); p.setString(s, forType: .string) }

    @discardableResult
    static func shell(_ tool: String, _ args: [String], input: String? = nil, cwd: String? = nil) throws -> (code: Int32, out: String) {
        let p = Process(), o = Pipe(), i = Pipe()
        p.executableURL = URL(fileURLWithPath: tool); p.arguments = args
        if let cwd { p.currentDirectoryURL = URL(fileURLWithPath: cwd) }
        p.standardOutput = o; p.standardError = o
        p.standardInput = input == nil ? FileHandle.nullDevice : i
        try p.run()
        HUD.current = p
        if let input { try? i.fileHandleForWriting.write(contentsOf: Data(input.utf8)); try? i.fileHandleForWriting.close() }
        let d = o.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
        HUD.current = nil
        if p.terminationReason == .uncaughtSignal { throw Cancelled() }
        return (p.terminationStatus, String(decoding: d, as: UTF8.self))
    }
    /// 参数通过 argv 传入，不拼进脚本文本，文件名里的引号不会变成代码。
    static func osa(_ script: String, _ args: [String] = []) throws -> String {
        let r = try shell("/usr/bin/osascript", ["-e", script] + args)
        guard r.code == 0 else { throw r.out.contains("-128") ? Cancelled() as Error : Fail(r.out.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return r.out.trimmingCharacters(in: .newlines)
    }

    // MARK: 分发
    static func run(_ r: Request) throws {
        let c = Config.load()
        let paths = r.paths.filter(exists)
        if !r.paths.isEmpty && paths.isEmpty { throw Fail("所选文件已不存在。") }
        switch r.action {
        case "new": try newFile(r.arg, in: r.folder, c)
        case "open": try openIn(r.arg, paths, r.folder, c)
        case "goto":
            guard isDir(r.arg) else { throw Fail("\(r.arg) 不存在") }
            NSWorkspace.shared.open(URL(fileURLWithPath: r.arg))
        case "copyTo", "moveTo":
            let dir = r.arg.isEmpty ? try UI.chooseFolder(r.action == "copyTo" ? "复制到" : "移动到") : r.arg
            reveal(try transfer(paths, to: dir, move: r.action == "moveTo"))
        case "copyPath":
            let l = paths.isEmpty ? [r.folder] : paths
            setClipboard(l.map { c.copyRealPath ? URL(fileURLWithPath: $0).resolvingSymlinksInPath().path : $0 }.joined(separator: "\n"))
        case "copyName": setClipboard(paths.map(name).joined(separator: "\n"))
        case "copy": try Cut.clear(); Cut.write(paths)
        case "cut": try Cut.cut(paths, hide: c.hideOnCut)
        case "paste": reveal(try Cut.paste(into: paths.count == 1 && isPlainDir(paths[0]) ? paths[0] : r.folder))
        case "delete": try permanentDelete(paths, confirm: c.confirmDelete)
        case "hideSelected": try paths.forEach { try setHidden($0, true) }
        case "unhideSelected": try paths.forEach { try setHidden($0, false) }
        case "hideAll", "unhideAll":
            for n in try fm.contentsOfDirectory(atPath: r.folder) where !n.hasPrefix(".") && n != "Icon\r" {
                try setHidden(r.folder + "/" + n, r.action == "hideAll")
            }
        case "toggleExtension":
            for p in paths where !(p as NSString).pathExtension.isEmpty {
                let h = (try fm.attributesOfItem(atPath: p)[.extensionHidden] as? Bool) ?? false
                try fm.setAttributes([.extensionHidden: !h], ofItemAtPath: p)
            }
        case "folderByName": reveal(try paths.filter { !isPlainDir($0) }.map(folderByName))
        case "dissolve": reveal(try paths.flatMap(dissolve))
        case "fixName": try fixNames(paths)
        case "grantWrite": try grantWrite(paths)
        case "wallpaper":
            guard let p = paths.first else { return }
            try onMain { for s in NSScreen.screens { try NSWorkspace.shared.setDesktopImageURL(URL(fileURLWithPath: p), for: s) } }
        case "info": try info(paths.isEmpty ? [r.folder] : paths)
        case "addCommonDir":
            let dirs = paths.isEmpty ? [r.folder] : paths.filter(isDir)
            try onMain { try Store.shared.addCommon(dirs) }
        case "kjCapture": try kuaijie("capture", folder: r.folder)
        case "kjPin": try kuaijie("pin", paths)
        case "kjOCR": try kuaijie("ocr", paths)
        case "kjTranslate": try kuaijie("translate", paths)
        case "airdrop": try share(.sendViaAirDrop, paths)
        case "mail": try share(.composeEmail, paths)
        case "messages": try share(.composeMessage, paths)
        case "desktopAlias": reveal(try paths.map { try makeAlias($0, in: Paths.home + "/Desktop") })
        case "convert": reveal(try paths.map { try ImageTools.convert($0, to: r.arg) })
        case "icon": try paths.forEach { try ImageTools.setIcon($0, id: r.arg, c) }
        case "archive": reveal(try Archive.run(r.arg, paths))
        default: throw Fail("未知操作：\(r.action)")
        }
    }
    static func onMain<T>(_ f: () throws -> T) throws -> T {
        if Thread.isMainThread { return try f() }
        return try DispatchQueue.main.sync { try f() }
    }

    // MARK: 新建文件
    static func newFile(_ id: String, in folder: String, _ c: Config) throws {
        guard let t = c.newFiles.first(where: { $0.id == id }) else { throw Fail("找不到这个模板") }
        guard isDir(folder) else { throw Fail("\(folder) 不存在") }
        var stem = "未命名", ext = t.value, dir = folder
        if c.newFileViaWindow && !headless {
            let u = try UI.savePanel(dir, stem + (ext.isEmpty ? "" : "." + ext))
            dir = parent(u.path); stem = u.deletingPathExtension().lastPathComponent
            if !u.pathExtension.isEmpty { ext = u.pathExtension }
        }
        let dst = unique(dir, ext.isEmpty ? stem : "\(stem).\(ext)")
        if t.template.isEmpty { try Data().write(to: URL(fileURLWithPath: dst), options: .withoutOverwriting) }
        else { try fm.copyItem(atPath: try templatePath(t), toPath: dst) }
        try? fm.setAttributes([.creationDate: Date(), .modificationDate: Date()], ofItemAtPath: dst)
        reveal([dst])
        if c.openNewFile && !headless { NSWorkspace.shared.open(URL(fileURLWithPath: dst)) }
    }
    static func templatePath(_ t: Item) throws -> String {
        let user = Paths.templates.appendingPathComponent(t.template).path
        if exists(user) { return user }
        if let b = Bundle.main.resourceURL?.appendingPathComponent("Templates/" + t.template).path, exists(b) { return b }
        // iWork 格式不公开，第一次使用时让本机的 iWork 自己生成一份空白文档，之后重复使用。
        let ids = ["pages": ["com.apple.iWork.Pages", "com.apple.Pages"], "numbers": ["com.apple.iWork.Numbers", "com.apple.Numbers"],
                   "keynote": ["com.apple.iWork.Keynote", "com.apple.Keynote"]][t.id] ?? []
        guard let app = ids.first(where: { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil })
        else { throw Fail(ids.isEmpty ? "模板文件丢失：\(t.template)" : "新建 \(t.title) 需要先安装对应的 app。") }
        try fm.createDirectory(at: Paths.templates, withIntermediateDirectories: true)
        _ = try osa("""
        on run argv
          set f to POSIX file (item 1 of argv)
          tell application id "\(app)"
            set d to make new document
            save d in f
            close d saving no
          end tell
        end run
        """, [user])
        guard exists(user) else { throw Fail("生成空白 \(t.title) 失败") }
        return user
    }

    // MARK: 打开方式
    static let terminals: Set = ["com.apple.Terminal", "com.googlecode.iterm2", "dev.warp.Warp-Stable", "co.zeit.hyper", "org.tabby"]
    static func openIn(_ id: String, _ paths: [String], _ folder: String, _ c: Config) throws {
        var t = paths.isEmpty ? [folder] : paths
        if terminals.contains(id) {
            var seen = Set<String>(); t = t.map { isPlainDir($0) ? $0 : parent($0) }.filter { seen.insert($0).inserted }
            let svc = ["com.apple.Terminal": "New Terminal Tab at Folder", "com.googlecode.iterm2": "New iTerm2 Tab Here"][id]
            if c.openTerminalInTab, let svc {
                let ok = try onMain { () -> Bool in
                    let pb = NSPasteboard.withUniqueName(); pb.writeObjects(t.map { URL(fileURLWithPath: $0) as NSURL })
                    return NSPerformService(svc, pb)
                }
                if ok { return }
            }
        }
        try launch(id, t)
    }
    static func launch(_ id: String, _ paths: [String]) throws {
        guard NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) != nil else { throw Fail("没有安装这个 app：\(id)") }
        let r = try shell("/usr/bin/open", ["-b", id] + paths)
        if r.code != 0 { throw Fail(r.out) }
    }

    // MARK: 快截联动
    /// 把请求写进快截的请求文件夹；快截没开就启动它，启动后会自己取走。
    static func kuaijie(_ action: String, _ paths: [String] = [], folder: String = "") throws {
        let base = ProcessInfo.processInfo.environment["KJ_REQUESTS"] ?? Paths.home + "/Library/Application Support/KuaiJie/requests"
        try fm.createDirectory(atPath: base, withIntermediateDirectories: true)
        let d = try JSONSerialization.data(withJSONObject: ["action": action, "paths": paths, "folder": folder, "time": Date().timeIntervalSince1970])
        try d.write(to: URL(fileURLWithPath: base + "/" + UUID().uuidString + ".json"), options: .atomic)
        // 已在运行时不能再 open，否则会弹出它的设置窗口
        guard !headless, NSRunningApplication.runningApplications(withBundleIdentifier: kuaijieID).isEmpty else { return }
        let app = "/Applications/快截.app"
        let r = try shell("/usr/bin/open", exists(app) ? ["-g", app] : ["-g", "-b", kuaijieID])
        if r.code != 0 { throw Fail("打不开快截：" + r.out) }
    }

    // MARK: 复制、移动
    static func transfer(_ paths: [String], to dir: String, move: Bool) throws -> [String] {
        guard isDir(dir) else { throw Fail("目标文件夹不存在：\(dir)") }
        let real = URL(fileURLWithPath: dir).resolvingSymlinksInPath().path
        return try paths.map { p in
            let rp = URL(fileURLWithPath: p).resolvingSymlinksInPath().path
            if !isLink(p) && (real == rp || real.hasPrefix(rp + "/")) { throw Fail("不能把「\(name(p))」放进它自己里面。") }
            if move && URL(fileURLWithPath: parent(p)).resolvingSymlinksInPath().path == real { return p }
            let d = unique(dir, name(p))
            if move { try fm.moveItem(atPath: p, toPath: d) } else { try fm.copyItem(atPath: p, toPath: d) }
            return d
        }
    }

    // MARK: 删除
    static func permanentDelete(_ paths: [String], confirm: Bool) throws {
        let guardList: Set = ["/", "/Applications", "/Library", "/System", "/Users", "/Volumes", Paths.home]
        for p in paths where guardList.contains(p) || (parent(p) == "/Volumes") || (parent(p) == Paths.home && ["Desktop", "Documents", "Downloads", "Library"].contains(name(p))) {
            throw Fail("「\(p)」是重要目录，已拒绝删除。")
        }
        if confirm && !headless {
            let l = paths.prefix(5).map { "• " + name($0) }.joined(separator: "\n") + (paths.count > 5 ? "\n…共 \(paths.count) 项" : "")
            guard UI.confirm("彻底删除这 \(paths.count) 项？", l + "\n\n文件不会进废纸篓，无法恢复。", ok: "彻底删除", danger: true) else { throw Cancelled() }
        }
        for p in paths { try fm.removeItem(atPath: p) }
    }

    // MARK: 属性
    static func setHidden(_ p: String, _ h: Bool) throws {
        var u = URL(fileURLWithPath: p), v = URLResourceValues(); v.isHidden = h; try u.setResourceValues(v)
    }
    static func grantWrite(_ paths: [String]) throws {
        var hard: [String] = []
        for p in paths {
            do {
                try fm.setAttributes([.immutable: false], ofItemAtPath: p)
                let m = (try fm.attributesOfItem(atPath: p)[.posixPermissions] as? Int) ?? 0o644
                try fm.setAttributes([.posixPermissions: m | 0o600], ofItemAtPath: p)
            } catch { hard.append(p) }
            if !fm.isWritableFile(atPath: p) && !hard.contains(p) { hard.append(p) }
        }
        guard !hard.isEmpty else { return }
        if headless { throw Fail("需要管理员权限：\(hard)") }
        // 不属于当前用户的文件：弹系统的管理员授权框，只给当前用户加读写权限。
        _ = try osa("""
        on run argv
          set c to "/bin/chmod +a " & quoted form of ("user:" & (item 1 of argv) & " allow read,write,append,delete")
          repeat with i from 2 to count of argv
            set c to c & " " & quoted form of (item i of argv)
          end repeat
          do shell script c with administrator privileges
        end run
        """, [NSUserName()] + hard)
    }

    // MARK: 文件夹整理
    static func folderByName(_ p: String) throws -> String {
        let n = name(p), stem = (n as NSString).deletingPathExtension
        // 没有扩展名时，文件夹会和文件本身重名
        let d = unique(parent(p), stem == n ? n + " 文件夹" : stem)
        try fm.createDirectory(atPath: d, withIntermediateDirectories: false)
        try fm.moveItem(atPath: p, toPath: d + "/" + n)
        return d
    }
    static func dissolve(_ p: String) throws -> [String] {
        guard isPlainDir(p) else { throw Fail("「\(name(p))」不是普通文件夹") }
        // 先把文件夹改成临时名，里面有同名内容时也能放到原位置。
        let tmp = parent(p) + "/.rch-" + UUID().uuidString
        try fm.moveItem(atPath: p, toPath: tmp)
        var out: [String] = []
        do {
            for n in try fm.contentsOfDirectory(atPath: tmp) where n != ".DS_Store" && n != "Icon\r" {
                let d = unique(parent(p), n); try fm.moveItem(atPath: tmp + "/" + n, toPath: d); out.append(d)
            }
        } catch { try? fm.moveItem(atPath: tmp, toPath: unique(parent(p), name(p))); throw error }
        try fm.removeItem(atPath: tmp)
        return out
    }
    static func makeAlias(_ p: String, in dir: String) throws -> String {
        let d = unique(dir, name(p) + " 快捷方式")
        let b = try URL(fileURLWithPath: p).bookmarkData(options: .suitableForBookmarkFile, includingResourceValuesForKeys: nil, relativeTo: nil)
        try URL.writeBookmarkData(b, to: URL(fileURLWithPath: d))
        return d
    }

    // MARK: 乱码修复
    static func enc(_ e: CFStringEncodings) -> String.Encoding { .init(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(e.rawValue))) }
    static func hanCount(_ s: String) -> Int { s.unicodeScalars.filter { (0x4E00...0x9FFF).contains($0.value) }.count }
    static func fixedName(_ n: String) -> String? {
        let s = n.precomposedStringWithCanonicalMapping
        if s.contains("%"), let d = s.removingPercentEncoding, d != s, !d.contains("/"), !d.contains("\0") { return d }
        guard s.unicodeScalars.contains(where: { $0.value > 127 }) else { return nil }
        let gbk = enc(.GB_18030_2000), dos = enc(.dosLatinUS)
        // UTF-8 被当成其他编码读取：能严格还原成 UTF-8 基本就是乱码
        for from in [gbk, dos, .windowsCP1252, .isoLatin1, .macOSRoman] {
            if let d = s.data(using: from, allowLossyConversion: false), let r = String(data: d, encoding: .utf8), r != s, hanCount(r) > 0 { return r }
        }
        // GBK/Big5 被当成西文读取：原名里已有汉字就不动
        guard hanCount(s) == 0 else { return nil }
        for from in [dos, .windowsCP1252, .isoLatin1, .macOSRoman] {
            guard let d = s.data(using: from, allowLossyConversion: false) else { continue }
            for to in [gbk, enc(.big5)] {
                // 汉字的两个字节都会变成西文特殊字符，数量必须正好是两倍；德语、法语的单个重音字母不满足
                func wide(_ x: String) -> Int { x.unicodeScalars.filter { $0.value > 127 }.count }
                if let r = String(data: d, encoding: to), hanCount(r) > 1, wide(r) * 2 == wide(s) { return r }
            }
        }
        return nil
    }
    static func fixNames(_ paths: [String]) throws {
        let todo = paths.compactMap { p in fixedName(name(p)).map { (p, $0) } }
        guard !todo.isEmpty else { throw Fail("没有识别出可以修复的乱码文件名。") }
        if !headless {
            let l = todo.prefix(8).map { "\(name($0.0))\n→ \($0.1)" }.joined(separator: "\n\n")
            guard UI.confirm("按下面的结果改名？", l + (todo.count > 8 ? "\n…共 \(todo.count) 项" : ""), ok: "改名") else { throw Cancelled() }
        }
        reveal(try todo.map { let d = unique(parent($0.0), $0.1); try fm.moveItem(atPath: $0.0, toPath: d); return d })
    }

    // MARK: 分享与信息
    static func share(_ n: NSSharingService.Name, _ paths: [String]) throws {
        try onMain {
            let u = paths.map { URL(fileURLWithPath: $0) }
            guard let s = NSSharingService(named: n), s.canPerform(withItems: u) else { throw Fail("系统目前不能用这种方式发送所选文件。") }
            NSApp.activate(ignoringOtherApps: true); s.perform(withItems: u)
        }
    }
    static func info(_ paths: [String]) throws {
        let df = DateFormatter(); df.dateStyle = .medium; df.timeStyle = .medium
        let text = try paths.prefix(20).map { p -> String in
            let a = try fm.attributesOfItem(atPath: p); var l = ["名称：\(name(p))", "路径：\(p)"]
            var size = (a[.size] as? Int64) ?? 0, count = 0
            if isDir(p) {
                size = 0
                let e = fm.enumerator(at: URL(fileURLWithPath: p), includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey])
                while let u = e?.nextObject() as? URL {
                    let v = try? u.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
                    if v?.isRegularFile == true { size += Int64(v?.fileSize ?? 0); count += 1 }
                }
                l.append("包含文件：\(count) 个")
            }
            l.append("大小：\(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))（\(size) 字节）")
            if let d = a[.creationDate] as? Date { l.append("创建：" + df.string(from: d)) }
            if let d = a[.modificationDate] as? Date { l.append("修改：" + df.string(from: d)) }
            l.append("权限：" + String((a[.posixPermissions] as? Int) ?? 0, radix: 8) + "，所有者 \(a[.ownerAccountName] ?? "未知")")
            if !isDir(p) {
                if MenuBuilder.isImage(p), let s = ImageTools.pixelSize(p) { l.append("图片尺寸：\(s.0) × \(s.1) 像素") }
                let h = try FileHandle(forReadingFrom: URL(fileURLWithPath: p)); defer { try? h.close() }
                var md = Insecure.MD5(), s1 = Insecure.SHA1(), s2 = SHA256()
                while let d = try h.read(upToCount: 4 << 20), !d.isEmpty { md.update(data: d); s1.update(data: d); s2.update(data: d) }
                func hex<S: Sequence>(_ d: S) -> String where S.Element == UInt8 { d.map { String(format: "%02x", $0) }.joined() }
                l += ["MD5：" + hex(md.finalize()), "SHA-1：" + hex(s1.finalize()), "SHA-256：" + hex(s2.finalize())]
            }
            return l.joined(separator: "\n")
        }.joined(separator: "\n\n")
        if headless { print(text) } else { UI.showText("文件信息", text) }
    }
}

// MARK: - 剪切板
/// 剪切时把文件列表和剪贴板版本号一起记下；粘贴时版本号一致才移动，
/// 之后又复制过别的内容就当普通粘贴，不会误移文件。
enum Cut {
    struct State: Codable { var paths: [String]; var hidden: [String]; var change: Int }
    static func state() -> State? { (try? Data(contentsOf: Paths.cutState)).flatMap { try? JSONDecoder().decode(State.self, from: $0) } }
    static func write(_ p: [String]) {
        let b = Engine.board; b.clearContents(); b.writeObjects(p.map { URL(fileURLWithPath: $0) as NSURL })
    }
    static func cut(_ p: [String], hide: Bool) throws {
        try clear(); write(p)
        var s = State(paths: p, hidden: [], change: Engine.board.changeCount)
        if hide { s.hidden = p.filter { (try? URL(fileURLWithPath: $0).resourceValues(forKeys: [.isHiddenKey]).isHidden) == false } }
        // 先存记录再隐藏，中途出错也能恢复显示
        try JSONEncoder().encode(s).write(to: Paths.cutState, options: .atomic)
        for h in s.hidden { try Engine.setHidden(h, true) }
    }
    static func clear() throws {
        guard let s = state() else { return }
        for h in s.hidden where Engine.exists(h) { try? Engine.setHidden(h, false) }
        try FileManager.default.removeItem(at: Paths.cutState)
    }
    static func paste(into dir: String) throws -> [String] {
        if let s = state() {
            try clear()
            if s.change == Engine.board.changeCount {
                let r = try Engine.transfer(s.paths.filter(Engine.exists), to: dir, move: true)
                Engine.board.clearContents(); return r
            }
        }
        let u = (Engine.board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        guard !u.isEmpty else { throw Fail("剪贴板里没有文件。") }
        return try Engine.transfer(u.map(\.path), to: dir, move: false)
    }
}
