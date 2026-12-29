import AppKit

/// 接入 Saku Tools 的总菜单：它在运行时收起自己的菜单栏图标，把菜单交给它显示；它退出后图标自动回来。
/// 没装 Saku Tools 时什么也不影响。快截、划词助手、右键助手用的是同一份文件，改了要一起改；协议说明在 Saku Tools 的 Link.swift。
@MainActor final class HubLink: NSObject {
    static let shared = HubLink()
    private(set) var managed = false
    private let me = Bundle.main.bundleIdentifier ?? "", center = DistributedNotificationCenter.default()
    private var menu: () -> NSMenu = { NSMenu() }, changed: () -> Void = {}, last: (n: Int, menu: NSMenu)?, hub: pid_t = 0, timer: Timer?

    /// menu：现做一份菜单；changed：managed 变了，该收起或放回图标
    func start(menu: @escaping () -> NSMenu, changed: @escaping () -> Void) {
        self.menu = menu; self.changed = changed
        center.addObserver(self, selector: #selector(got(_:)), name: .init("local.saku.hub"), object: nil, suspensionBehavior: .deliverImmediately)
        send("ready")
    }
    func send(_ cmd: String, _ more: [String: Any] = [:]) {
        guard let d = try? JSONSerialization.data(withJSONObject: more.merging(["cmd": cmd, "id": me]) { a, _ in a }) else { return }
        center.postNotificationName(.init("local.saku.client"), object: String(decoding: d, as: UTF8.self), userInfo: nil, deliverImmediately: true)
    }
    @objc private func got(_ note: Notification) {
        guard let s = note.object as? String, let m = try? JSONSerialization.jsonObject(with: Data(s.utf8)) as? [String: Any],
              let to = m["to"] as? String, to == "*" || to == me else { return }
        switch m["cmd"] as? String {
        case "hello": if let p = m["pid"] as? Int, p > 0 { hub = pid_t(p); set(true) }
        case "bye": set(false)
        case "quit": NSApp.terminate(nil)
        case "menu":
            guard let n = m["n"] as? Int else { return }
            let x = menu(); last = (n, x)
            send("menu", ["n": n, "items": x.items.map(pack)])
        case "run":
            guard let last, m["n"] as? Int == last.n, let i = m["i"] as? Int, last.menu.items.indices.contains(i) else { return }
            let item = last.menu.items[i]
            if item.title == m["t"] as? String, let a = item.action { NSApp.sendAction(a, to: item.target, from: item) }
        default: break
        }
    }
    private func pack(_ i: NSMenuItem) -> [String: Any] {
        if i.isSeparatorItem { return [:] }
        var d: [String: Any] = ["t": i.title]
        if let s = i.identifier?.rawValue { d["icon"] = s }
        if i.state == .on { d["on"] = true }
        if i.action == nil || !i.isEnabled { d["off"] = true }
        if #available(macOS 14, *), let b = i.badge?.stringValue { d["badge"] = b }
        return d
    }
    private func set(_ v: Bool) {
        // 总菜单意外退出时没有 bye，隔几秒看一眼它还在不在
        timer?.invalidate(); timer = nil
        if v { timer = .scheduledTimer(timeInterval: 3, target: self, selector: #selector(check), userInfo: nil, repeats: true); timer?.tolerance = 1 }
        guard managed != v else { return }
        managed = v; changed()
    }
    @objc private func check() { if kill(hub, 0) != 0 && errno == ESRCH { set(false) } }
}
