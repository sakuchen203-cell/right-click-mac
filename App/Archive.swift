import Foundation

enum Archive {
    struct Options { var format = "zip"; var level = 5; var password = ""; var separate = false; var delete = false; var volume = ""; var name = "" }
    static var sevenZip: String { Bundle.main.resourceURL!.appendingPathComponent("7zz").path }
    static let fm = FileManager.default

    static func run(_ id: String, _ paths: [String]) throws -> [String] {
        let parts = id.components(separatedBy: "|"), flags = Set(parts.dropFirst())
        if parts[0] == "x" { return try paths.map { try extract($0, separate: flags.contains("sep"), delete: flags.contains("del")) }.flatMap { $0 } }
        var o = Options()
        if id == "custom" { o = try UI.archiveOptions(defaultName(paths)) }
        else {
            o.format = parts[1]; o.level = flags.contains("fast") ? 0 : 5
            o.separate = flags.contains("sep"); o.delete = flags.contains("del")
            if flags.contains("enc") { o.password = try UI.password("设置加密密码", confirm: true) }
        }
        return try HUD.during("正在压缩…") { try compress(paths, o) }
    }
    static func defaultName(_ p: [String]) -> String {
        if p.count > 1 { return Engine.name(Engine.parent(p[0])) }
        return Engine.isPlainDir(p[0]) ? Engine.name(p[0]) : (Engine.name(p[0]) as NSString).deletingPathExtension
    }

    static func compress(_ paths: [String], _ o: Options) throws -> [String] {
        guard !paths.isEmpty else { return [] }
        if o.format == "zip" && !o.password.allSatisfy(\.isASCII) { throw Fail("zip 格式的密码只能用英文字母、数字和符号。要用中文密码请选 7z。") }
        let groups = o.separate ? paths.map { [$0] } : [paths]
        return try groups.map { g in
            let dir = Engine.parent(g[0]), base = !o.name.isEmpty && !o.separate ? o.name : defaultName(g)
            let out = Engine.unique(dir, "\(base).\(o.format)")
            var a: [String]
            if o.format.hasPrefix("tar") {
                // 名称前加 ./ 防止以 - 或 @ 开头的文件名被当成选项
                a = [o.format == "tar" ? "-cf" : o.format == "tar.gz" ? "-czf" : "-cJf", out, "--exclude", ".DS_Store"]
                for p in g { a += ["-C", Engine.parent(p), "./" + Engine.name(p)] }
                try check(Engine.shell("/usr/bin/tar", a), out)
            } else {
                a = ["a", "-t\(o.format)", "-mx=\(o.level)", "-spd", "-snl", "-bso0", "-bsp0", "-xr!.DS_Store"]
                if o.format == "zip" { a.append("-mcu=on") }
                if !o.password.isEmpty { a += ["-p"] + (o.format == "zip" ? ["-mem=AES256"] : ["-mhe=on"]) }
                if !o.volume.isEmpty { a.append("-v" + o.volume) }
                let pw = o.password.isEmpty ? nil : o.password + "\n" + o.password + "\n"
                try check(Engine.shell(sevenZip, a + ["--", out] + g, input: pw), out)
            }
            let made = o.volume.isEmpty ? out : out + ".001"
            if o.delete {
                // 校验通过才动原文件，并且放进废纸篓，可以找回
                let t = o.format.hasPrefix("tar") ? try Engine.shell("/usr/bin/tar", ["-tf", out])
                    : try Engine.shell(sevenZip, ["t", "-bso0", "-bsp0", "--", made], input: o.password.isEmpty ? nil : o.password + "\n")
                guard t.code == 0 else { throw Fail("压缩包校验没通过，原文件已保留。\n" + t.out) }
                for p in g { try fm.trashItem(at: URL(fileURLWithPath: p), resultingItemURL: nil) }
            }
            return made
        }
    }
    private static func check(_ r: (code: Int32, out: String), _ out: String) throws {
        guard r.code == 0 else { try? fm.removeItem(atPath: out); throw Fail("压缩失败：\n" + r.out.suffix(600)) }
    }

    /// 先解压到同目录的隐藏临时文件夹，成功后再移到最终位置，失败不会留下半成品，也不会覆盖同名文件。
    static func extract(_ p: String, separate: Bool, delete: Bool) throws -> [String] {
        let dir = Engine.parent(p), tmp = dir + "/.rch-" + UUID().uuidString
        try fm.createDirectory(atPath: tmp, withIntermediateDirectories: false)
        defer { try? fm.removeItem(atPath: tmp) }
        let low = p.lowercased()
        var stem = (Engine.name(p) as NSString).deletingPathExtension
        if stem.lowercased().hasSuffix(".tar") { stem = (stem as NSString).deletingPathExtension }
        let isTar = [".tar", ".tgz", ".tbz", ".tbz2", ".txz"].contains(where: low.hasSuffix) || low.contains(".tar.")
        try HUD.during("正在解压…") {
            if isTar {
                let r = try Engine.shell("/usr/bin/tar", ["-xf", p, "-C", tmp])
                guard r.code == 0 else { throw Fail("解压失败：\n" + r.out.suffix(600)) }
                return
            }
            var pw = ""
            while true {
                // 总是传入一行密码，未加密的压缩包会忽略它
                let r = try Engine.shell(sevenZip, ["x", "-y", "-spd", "-bso0", "-bsp0", "-o" + tmp, "--", p], input: pw + "\n")
                if r.code == 0 { return }
                let o = r.out.lowercased()
                guard o.contains("password") || o.contains("encrypted") else { throw Fail("解压失败：\n" + r.out.suffix(600)) }
                pw = try UI.password(pw.isEmpty ? "输入解压密码" : "密码不对，请重新输入", confirm: false)
                try fm.removeItem(atPath: tmp); try fm.createDirectory(atPath: tmp, withIntermediateDirectories: false)
            }
        }
        let names = try fm.contentsOfDirectory(atPath: tmp).filter { $0 != "__MACOSX" }
        guard !names.isEmpty else { throw Fail("压缩包是空的。") }
        var out: [String]
        if separate {
            let d = Engine.unique(dir, stem == Engine.name(p) ? stem + " 解压" : stem)
            try fm.createDirectory(atPath: d, withIntermediateDirectories: false)
            for n in names { try fm.moveItem(atPath: tmp + "/" + n, toPath: d + "/" + n) }
            out = [d]
        } else {
            out = try names.map { let d = Engine.unique(dir, $0); try fm.moveItem(atPath: tmp + "/" + $0, toPath: d); return d }
        }
        if delete { try fm.trashItem(at: URL(fileURLWithPath: p), resultingItemURL: nil) }
        return out
    }
}
