import Cocoa
import FinderSync

/// 扩展只负责画菜单；点击后把请求写进共享目录，由主程序执行。
/// 该目录只有本扩展（靠沙盒例外权限）和非沙盒程序能写，其他沙盒 app 无法伪造请求。
@objc(FinderSync)
final class FinderSync: FIFinderSync {
    private var store: [Request] = []

    override init() {
        super.init()
        refreshDirs()
        let nc = NSWorkspace.shared.notificationCenter
        for n in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
            nc.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in self?.refreshDirs() }
        }
    }
    private func refreshDirs() {
        let vols = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: .skipHiddenVolumes) ?? []
        FIFinderSyncController.default().directoryURLs = Set([URL(fileURLWithPath: "/")] + vols)
    }

    override var toolbarItemName: String { "右键助手" }
    override var toolbarItemToolTip: String { "右键助手菜单" }
    override var toolbarItemImage: NSImage { NSImage(systemSymbolName: "contextualmenu.and.cursorarrow", accessibilityDescription: nil) ?? NSImage() }

    override func menu(for kind: FIMenuKind) -> NSMenu? {
        let c = FIFinderSyncController.default()
        guard let folder = c.targetedURL() else { return nil }
        let urls = kind == .contextualMenuForContainer ? [] : (c.selectedItemURLs() ?? [])
        if kind == .contextualMenuForSidebar { return nil }
        let cfg = Config.load()
        let sel = urls.map(\.path)
        let dir = kind == .contextualMenuForItems && !sel.isEmpty ? (sel[0] as NSString).deletingLastPathComponent : folder.path
        let nodes = MenuBuilder.build(cfg, selection: sel, dirs: Set(urls.filter(\.hasDirectoryPath).map(\.path)), folder: dir)
        store = []
        return MenuBuilder.menu(nodes, icons: cfg.showMenuIcons, target: self, action: #selector(run(_:)), store: &store)
    }

    @objc func run(_ sender: NSMenuItem) {
        guard store.indices.contains(sender.tag) else { return }
        var r = store[sender.tag]; r.time = Date().timeIntervalSince1970
        do {
            try FileManager.default.createDirectory(at: Paths.requests, withIntermediateDirectories: true)
            try JSONEncoder().encode(r).write(to: Paths.requests.appendingPathComponent(UUID().uuidString + ".json"), options: .atomic)
        } catch { NSLog("右键助手：写入请求失败 \(error)"); return }
        if NSRunningApplication.runningApplications(withBundleIdentifier: appBundleID).isEmpty {
            let app = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            let o = NSWorkspace.OpenConfiguration(); o.activates = false
            NSWorkspace.shared.openApplication(at: app, configuration: o)
        }
    }
}
