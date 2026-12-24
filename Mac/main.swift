import PDFKit
if CommandLine.arguments.contains("--self-test") { try selfTest(); exit(0) }

final class Reader: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1040, height: 740),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
    let view = PDFView()
    let rail = PDFThumbnailView()
    let status = NSTextField(labelWithString: "No document")
    let welcome = NSStackView()
    var source: PDFDocument?
    var plan = Plan(count: 0)
    var history = [Plan]()
    var future = [Plan]()
    var controls = [NSButton]()
    var undoButton: NSButton!
    var redoButton: NSButton!
    var name = "Weaver"

    func button(_ title: String, _ icon: String, _ action: Selector, _ key: String = "") -> NSButton {
        let b = NSButton(image: NSImage(systemSymbolName: icon, accessibilityDescription: title)!, target: self, action: action)
        b.bezelStyle = .texturedRounded
        b.toolTip = title
        b.keyEquivalent = key
        b.keyEquivalentModifierMask = .command
        controls.append(b)
        return b
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let menu = NSMenu()
        let appMenu = NSMenu()
        menu.addItem(withTitle: "", action: nil, keyEquivalent: "").submenu = appMenu
        appMenu.addItem(withTitle: "Quit Weaver", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let file = NSMenu(title: "File")
        menu.addItem(withTitle: "", action: nil, keyEquivalent: "").submenu = file
        file.addItem(withTitle: "Open PDF…", action: #selector(choose), keyEquivalent: "o").target = self
        file.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        NSApp.mainMenu = menu
        window.delegate = self
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 830, height: 450)
        window.center()
        let root = window.contentView!
        let bar = NSStackView()
        bar.spacing = 6
        let open = NSButton(title: "Open…", target: self, action: #selector(choose))
        bar.addArrangedSubview(open)
        undoButton = button("Undo", "arrow.uturn.backward", #selector(undo), "z")
        redoButton = button("Redo", "arrow.uturn.forward", #selector(redo), "Z")
        redoButton.keyEquivalentModifierMask = [.command, .shift]
        for b in [undoButton!, redoButton!,
                  button("Move earlier", "arrow.left", #selector(earlier)),
                  button("Move later", "arrow.right", #selector(later)),
                  button("Rotate clockwise", "rotate.right", #selector(rotate), "r"),
                  button("Remove page", "trash", #selector(removePage))] { bar.addArrangedSubview(b) }
        let space = NSView()
        space.setContentHuggingPriority(.defaultLow, for: .horizontal)
        bar.addArrangedSubview(space)
        status.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        bar.addArrangedSubview(status)
        bar.addArrangedSubview(button("Zoom out", "minus.magnifyingglass", #selector(smaller), "-"))
        bar.addArrangedSubview(button("Fit page", "arrow.up.left.and.arrow.down.right", #selector(fit), "0"))
        bar.addArrangedSubview(button("Zoom in", "plus.magnifyingglass", #selector(larger), "="))
        let save = NSButton(title: "Export Copy…", target: self, action: #selector(exportCopy))
        save.keyEquivalent = "s"
        save.keyEquivalentModifierMask = .command
        controls.append(save)
        bar.addArrangedSubview(save)
        rail.pdfView = view
        rail.thumbnailSize = NSSize(width: 112, height: 144)
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        welcome.orientation = .vertical
        welcome.spacing = 14
        let title = NSTextField(labelWithString: "Weaver")
        title.font = .systemFont(ofSize: 32, weight: .semibold)
        let detail = NSTextField(labelWithString: "Arrange and rotate pages, then export a new PDF.")
        detail.textColor = .secondaryLabelColor
        let start = NSButton(title: "Open PDF…", target: self, action: #selector(choose))
        start.controlSize = .large
        for item in [title, detail, start] { welcome.addArrangedSubview(item) }
        for item in [bar, rail, view, welcome] {
            item.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(item)
        }
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: root.topAnchor, constant: 10),
            bar.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 14),
            bar.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -14),
            rail.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            rail.topAnchor.constraint(equalTo: bar.bottomAnchor, constant: 10),
            rail.widthAnchor.constraint(equalToConstant: 156),
            rail.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            view.leadingAnchor.constraint(equalTo: rail.trailingAnchor),
            view.topAnchor.constraint(equalTo: rail.topAnchor),
            view.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            view.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            welcome.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            welcome.centerYAnchor.constraint(equalTo: root.centerYAnchor)
        ])
        NotificationCenter.default.addObserver(self, selector: #selector(refresh), name: .PDFViewPageChanged, object: view)
        refresh()
        if CommandLine.arguments.contains("--ui-test") {
            let pdf = PDFDocument()
            for i in 0..<3 { pdf.insert(PDFPage(), at: i) }
            load(pdf, URL(fileURLWithPath: "Sample.pdf"))
            for mode in [NSAppearance.Name.aqua, .darkAqua] {
                window.appearance = NSAppearance(named: mode)
                for width in [830, 1040] {
                    window.setContentSize(NSSize(width: width, height: 650))
                    root.layoutSubtreeIfNeeded()
                    precondition(bar.frame.maxX <= root.bounds.width && view.bounds.width > 600)
                    precondition(controls.allSatisfy { !$0.isHidden && bar.bounds.contains($0.frame) })
                }
            }
            rotate()
            precondition(plan.pages == [1,4,8])
            undo()
            precondition(plan.pages == [0,4,8])
            redo()
            precondition(plan.pages == [1,4,8])
            print("PASS: window layout, appearance modes, rotate, undo and redo")
            exit(0)
        }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    var index: Int {
        guard let page = view.currentPage, let doc = view.document else { return 0 }
        return doc.index(for: page)
    }

    @objc func refresh() {
        let empty = source == nil
        welcome.isHidden = !empty
        view.isHidden = empty
        rail.isHidden = empty
        controls.forEach { $0.isEnabled = !empty }
        undoButton.isEnabled = !history.isEmpty
        redoButton.isEnabled = !future.isEmpty
        controls[2].isEnabled = index > 0
        controls[3].isEnabled = index < plan.pages.count - 1
        controls[5].isEnabled = plan.pages.count > 1
        window.title = name
        status.stringValue = empty ? "No document" : "Page \(index + 1) of \(plan.pages.count)"
    }

    func warn(_ text: String) {
        let alert = NSAlert()
        alert.messageText = text
        alert.runModal()
    }

    func canDiscard() -> Bool {
        guard window.isDocumentEdited else { return true }
        let alert = NSAlert()
        alert.messageText = "Discard unexported changes?"
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Discard")
        return alert.runModal() == .alertSecondButtonReturn
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool { canDiscard() }
    func windowWillClose(_ notification: Notification) { window.isDocumentEdited = false }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        canDiscard() ? .terminateNow : .terminateCancel
    }

    @objc func choose() {
        guard canDiscard() else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let pdf = PDFDocument(url: url), !pdf.isLocked, pdf.pageCount > 0 else {
            warn("Choose a readable, unlocked PDF.")
            return
        }
        load(pdf, url)
    }

    func load(_ pdf: PDFDocument, _ url: URL) {
        source = pdf
        name = url.lastPathComponent
        plan = Plan(count: pdf.pageCount)
        history = []
        future = []
        rail.pdfView = nil
        view.document = pdf
        rail.pdfView = view
        view.autoScales = true
        window.isDocumentEdited = false
        refresh()
    }

    func change(_ action: Edit? = nil, back: Bool = false) {
        guard let pdf = source, pdf.allowsDocumentAssembly else {
            warn("This document does not allow page changes.")
            return
        }
        plan.selection = index
        var next = plan
        if let action {
            guard next.apply(action, at: index) else { return }
        } else {
            guard let prior = back ? history.last : future.last else { return }
            next = prior
        }
        rail.pdfView = nil
        guard let result = next.render(pdf) else { rail.pdfView = view; warn("Could not copy every page."); return }
        if action != nil { history.append(plan); future.removeAll() }
        else if back { future.append(plan); history.removeLast() }
        else { history.append(plan); future.removeLast() }
        plan = next
        rail.pdfView = nil
        view.document = result
        view.go(to: result.page(at: next.selection)!)
        rail.pdfView = view
        window.isDocumentEdited = true
        refresh()
    }
    @objc func earlier() { change(.earlier) }
    @objc func later() { change(.later) }
    @objc func rotate() { change(.rotate) }
    @objc func removePage() { change(.remove) }
    @objc func undo() { change(back: true) }
    @objc func redo() { change() }
    @objc func smaller() { view.zoomOut(nil) }
    @objc func larger() { view.zoomIn(nil) }
    @objc func fit() { view.autoScales = true }

    @objc func exportCopy() {
        guard let doc = view.document else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = (name as NSString).deletingPathExtension + " - Weaver.pdf"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard !FileManager.default.fileExists(atPath: url.path) else {
            warn("Choose a new filename to keep existing files intact.")
            return
        }
        guard let data = doc.dataRepresentation(), PDFDocument(data: data)?.pageCount == plan.pages.count else {
            warn("Could not verify the exported PDF.")
            return
        }
        do {
            try data.write(to: url, options: .withoutOverwriting)
            window.isDocumentEdited = false
        } catch { NSAlert(error: error).runModal() }
    }
}

let app = NSApplication.shared
let reader = Reader()
app.setActivationPolicy(.regular)
app.delegate = reader
if CommandLine.arguments.contains("--ui-test") { reader.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification)) }
app.run()
