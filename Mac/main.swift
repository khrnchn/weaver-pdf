import PDFKit
let arguments = Array(CommandLine.arguments.dropFirst())
if arguments.first == "--cli" || arguments.first == "--mcp" { runAutomation(arguments) }
if arguments == ["--self-test"] { try selfTest(); try utilityTests(); exit(0) }

final class Reader: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1040, height: 740),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
    let root = Workspace()
    let view = DocumentView()
    let rail = Rail()
    let railBox = Surface()
    let bar = Surface()
    let findBar = Surface()
    let welcome = NSStackView()
    var buttons = [Selector: NSButton]()
    let export = NSButton(title: "Export…", target: nil, action: nil)
    let pageField = NSTextField()
    let total = NSTextField(labelWithString: "")
    let scale = NSTextField(labelWithString: "")
    let search = NSSearchField()
    let resultLabel = NSTextField(labelWithString: "")
    var placement: Placement?
    let prompt = NSTextField(labelWithString: "")
    var showRail = true
    var finding = false
    var matches = [PDFSelection]()
    var match = 0
    var pendingQuery: String?
    var searching = false
    var source: PDFDocument?
    var plan = Plan(count: 0)
    var cleanRevision = UUID()
    var history = [Plan]()
    var future = [Plan]()
    var name = "Weaver"

    func applicationDidFinishLaunching(_ notification: Notification) {
        installMenus()
        window.delegate = self
        window.isReleasedWhenClosed = false
        window.contentMinSize = NSSize(width: 500, height: 380)
        window.center()
        makeChrome()
        for event in [Notification.Name.PDFViewPageChanged, .PDFViewScaleChanged] {
            NotificationCenter.default.addObserver(self, selector: #selector(refresh), name: event, object: view)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(searchEnded),
                                               name: .PDFDocumentDidEndFind, object: nil)
        refresh()
        if arguments == ["--ui-test"] { uiTest(); exit(0) }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowDidResize(_ notification: Notification) { root.needsLayout = true }

    var index: Int {
        guard let page = view.currentPage, let doc = view.document else { return 0 }
        let number = doc.index(for: page)
        return plan.pages.indices.contains(number) ? number : 0
    }

    @objc func refresh() {
        rail.follow(index)
        window.title = name
        for (action, button) in buttons {
            button.isEnabled = available(action)
        }
        buttons[#selector(toggleRail)]?.contentTintColor = showRail ? .ink : .secondaryLabelColor
        buttons[#selector(find)]?.contentTintColor = finding ? .ink : .labelColor
        if pageField.currentEditor() == nil { pageField.integerValue = index + 1 }
        total.stringValue = "/ \(plan.pages.count)"
        scale.stringValue = "\(Int((view.scaleFactor * 100).rounded()))%"
        root.needsLayout = true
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
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        _ = open(url)
    }

    func open(_ url: URL) -> Bool {
        guard canDiscard() else { return false }
        guard let pdf = PDFDocument(url: url), !pdf.isLocked, pdf.pageCount > 0 else {
            warn("Choose a readable, unlocked PDF.")
            return false
        }
        load(pdf, url)
        return true
    }

    func load(_ pdf: PDFDocument, _ url: URL) {
        placement = nil
        closeFind()
        source = pdf
        name = url.lastPathComponent
        plan = Plan(count: pdf.pageCount)
        cleanRevision = plan.revision
        history = []
        future = []
        rail.display(nil)
        display(pdf)
        root.needsLayout = true
        root.layoutSubtreeIfNeeded()
        window.makeFirstResponder(view)
        rail.display(view.document)
        view.autoScales = true
        window.isDocumentEdited = false
        refresh()
    }

    func display(_ document: PDFDocument) {
        // PDFKit may finish drawing tiles after the old document leaves the view.
        if let old = view.document {
            old.delegate = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { withExtendedLifetime(old) {} }
        }
        view.document = document
        document.delegate = self
    }

    func change(_ action: Edit? = nil, back: Bool = false) {
        guard source?.allowsDocumentAssembly == true else {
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
        commit(next, undoing: action == nil ? back : nil)
    }

    func commit(_ next: Plan, undoing: Bool? = nil) {
        guard let pdf = source, let result = next.render(pdf) else {
            warn("Could not copy every page.")
            return
        }
        plan.selection = index
        switch undoing {
        case nil: history.append(plan); future.removeAll()
        case true: future.append(plan); history.removeLast()
        case false: history.append(plan); future.removeLast()
        }
        rail.display(nil)
        placement = nil
        plan = next
        if undoing == nil { plan.revision = UUID() }
        resetSearch()
        display(result)
        view.go(to: result.page(at: next.selection)!)
        rail.display(view.document)
        if finding { runSearch() }
        window.isDocumentEdited = plan.revision != cleanRevision
        refresh()
    }
    @objc func earlier() { change(.earlier) }
    @objc func later() { change(.later) }
    @objc func rotate() { change(.rotate) }
    @objc func removePage() { change(.remove) }
    @objc func undo() { change(back: true) }
    @objc func menuUndo() {
        if let text = window.firstResponder as? NSTextView { text.undoManager?.undo() }
        else { undo() }
    }
    @objc func redo() { change() }
    @objc func menuRedo() {
        if let text = window.firstResponder as? NSTextView { text.undoManager?.redo() }
        else { redo() }
    }
    @objc func smaller() { view.zoomOut(nil) }
    @objc func larger() { view.zoomIn(nil) }
    @objc func fit() { view.autoScales = true }

    @objc func exportCopy() {
        guard let doc = view.document else { return }
        if save(doc, suffix: "Weaver") {
            cleanRevision = plan.revision
            window.isDocumentEdited = false
        }
    }

}

let app = NSApplication.shared
if arguments == ["--build-icon"] { try buildIcon(); exit(0) }
let reader = Reader()
app.setActivationPolicy(.regular)
app.delegate = reader
if arguments == ["--ui-test"] { reader.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification)) }
app.run()
