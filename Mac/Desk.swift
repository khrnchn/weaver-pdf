import PDFKit

// Every open document has a Reader, with a window of its own that macOS can show as a tab.
final class Desk: NSObject, NSApplicationDelegate, NSMenuDelegate {
    var readers = [Reader]()
    private var count = 0
    private var early = [URL]()
    private var ready = false

    func prepare() {
        // macOS caches app icons and can show an old one. Alerts look the icon up by name, not from NSApp.
        if let logo = Bundle.main.url(forResource: "Weaver", withExtension: "icns").flatMap(NSImage.init(contentsOf:)) {
            NSApp.applicationIconImage = logo
            NSImage(named: NSImage.applicationIconName)?.setName(nil)
            logo.setName(NSImage.applicationIconName)
        }
        add().installMenus()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        prepare()
        readers[0].window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        ready = true
        _ = readers[0].offerDrafts()
        for url in early { _ = open(url) }
    }

    @discardableResult
    func add() -> Reader {
        let reader = Reader(number: count)
        count += 1
        reader.start()
        readers.append(reader)
        return reader
    }

    // Menus act on the window in front.
    func aimMenus(at reader: Reader) {
        func aim(_ menu: NSMenu) {
            for item in menu.items {
                if item.target is Reader { item.target = reader }
                if let list = item.submenu { aim(list) }
            }
        }
        if let menu = NSApp.mainMenu { aim(menu) }
    }

    // An empty window is used first. Otherwise a new one joins the tabs of `near`.
    func reader(for near: Reader?) -> Reader {
        if let near, near.source == nil { return near }
        if near == nil, let empty = readers.first(where: { $0.source == nil && $0.window.isVisible }) { return empty }
        let made = add(), host = near?.window ?? readers.first { $0 !== made && $0.window.isVisible }?.window
        if let host {
            made.window.setFrame(host.frame, display: false)
            host.addTabbedWindow(made.window, ordered: .above)
        }
        made.window.makeKeyAndOrderFront(nil)
        return made
    }

    func open(_ url: URL, in near: Reader? = nil) -> Bool {
        if let shown = readers.first(where: { $0.source?.documentURL?.standardizedFileURL == url.standardizedFileURL && $0.window.isVisible }) {
            shown.window.makeKeyAndOrderFront(nil)
            return true
        }
        let front = near ?? readers.first { $0.window.isKeyWindow } ?? readers.first { $0.window.isMainWindow }
        // Read it first, so that a bad file leaves no empty window behind.
        guard let pdf = (front ?? readers.last ?? add()).read(url) else { return false }
        reader(for: front).load(pdf, url)
        return true
    }

    @objc func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf]
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        for url in panel.urls { _ = open(url) }
    }

    // The + beside the tabs.
    @objc func newWindowForTab(_ sender: Any?) { choose() }

    // Finder can deliver files before the first window exists.
    func application(_ application: NSApplication, open urls: [URL]) {
        let files = urls.filter(\.isFileURL)
        if ready { for url in files { _ = open(url) } } else { early += files }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        for reader in readers where reader.window.isVisible || reader.window.isMiniaturized {
            guard reader.canDiscard() else { return .terminateCancel }
        }
        return .terminateNow
    }

    // Open Recent.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        for url in NSDocumentController.shared.recentDocumentURLs {
            let item = menu.addItem(withTitle: url.lastPathComponent, action: #selector(openRecent), keyEquivalent: "")
            item.target = self
            item.representedObject = url
            item.toolTip = url.path
            item.image = NSWorkspace.shared.icon(forFile: url.path)
            item.image?.size = NSSize(width: 16, height: 16)
        }
        if menu.items.isEmpty { return }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Clear Menu", action: #selector(NSDocumentController.clearRecentDocuments), keyEquivalent: "").target = NSDocumentController.shared
    }
    @objc func openRecent(_ item: NSMenuItem) { if let url = item.representedObject as? URL { _ = open(url) } }
}
