import PDFKit
let arguments = Array(CommandLine.arguments.dropFirst())
if arguments.first == "--cli" || arguments.first == "--mcp" { runAutomation(arguments) }
if arguments.first == "--shrink" { shrinkInput(Array(arguments.dropFirst())) }
if arguments == ["--self-test"] { try selfTest(); try contentTests(); try bookmarkTests(); try authorTests(); try utilityTests(); try wordTests(); try imageTests(); try inkTests(); try lockTests(); exit(0) }

// PDFKit moves Tab between text fields only, so give the form a first look at each key.
final class EditorWindow: NSWindow {
    weak var canvas: DocumentView?
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, canvas?.formKey(event) == true { return }
        // PDFKit drops a letter that does not fit its field, but takes a narrower one after it, which garbles numbers.
        // Take nothing more until something is deleted.
        let key = event.type == .keyDown ? event.characters?.unicodeScalars.first?.value ?? 0 : 0
        guard let canvas, key >= 32, key != 127, !(0xF700...0xF8FF).contains(key), event.modifierFlags.isDisjoint(with: [.command, .control]),
              let text = firstResponder as? NSTextView, text !== canvas.field, let pages = canvas.documentView, text.isDescendant(of: pages),
              !text.hasMarkedText(), text.selectedRange().length == 0 else { super.sendEvent(event); return }
        let before = text.string
        if canvas.full?.text !== text || canvas.full?.string != before {
            canvas.full = nil
            super.sendEvent(event)
            guard text.string == before, !text.hasMarkedText() else { return }
            canvas.full = (text, before)
            NSAccessibility.post(element: text, notification: .announcementRequested, userInfo: [.announcement: "This field is full"])
        }
        NSSound.beep()
    }
}

final class Reader: NSObject, NSWindowDelegate {
    let window = EditorWindow(contentRect: NSRect(x: 0, y: 0, width: 1040, height: 740),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
    let root = Workspace()
    let view = DocumentView()
    let rail = Rail()
    let railBox = Surface()
    let header = Surface()
    let ribbon = Ribbon()
    let status = Surface()
    let styleBar = StyleBar()
    let styleLabel = NSTextField(labelWithString: "")
    let sizeLabel = NSTextField(labelWithString: "")
    let slider = NSSlider()
    var swatches = [Swatch]()
    var tabs = [ToolButton]()
    var tab = Tab.home
    var overflow = [Selector]()
    let findBar = Surface()
    let welcome = NSStackView()
    var buttons = [Selector: ToolButton]()
    let export = NSButton(title: "Export…", target: nil, action: nil)
    let pageField = NSTextField()
    let total = NSTextField(labelWithString: "")
    let search = NSSearchField()
    let resultLabel = NSTextField(labelWithString: "")
    enum FitMode { case width, page, none }
    static let minScale: CGFloat = 0.1
    static let maxScale: CGFloat = 8
    var fitMode = FitMode.width
    var progressSheet: NSWindow?
    var tool = Tool.select {
        didSet {
            let stamps: [Tool] = [.sign, .tick, .cross]
            if stamps.contains(tool) || stamps.contains(oldValue) { view.trackStamp(stamps.contains(tool)) }
            if oldValue == .sign && tool != .sign { signature = nil; NSCursor.arrow.set() }
        }
    }
    var colors = [Markup.Kind: NSColor]()
    var sizes = [Markup.Kind: CGFloat]()
    var textFont = "Helvetica"
    var signature: Signature?      // The one about to be placed.
    var purpose = ""               // What the next cross-mark says.
    // Why a text edit became a cover instead of changing the page.
    var coverReasons = [UUID: String]()
    var showRail = true
    var finding = false
    var matches = [PDFSelection]()
    var match = 0
    var pendingQuery: String?
    var searching = false
    // After a page edit, search again without moving: the page the shown result is on now, and its place there.
    var resumeMatch: (row: Int, place: Int)?
    var staleThumbnails = IndexSet()
    var source: PDFDocument?
    var plan = Plan(count: 0)
    var cleanRevision = UUID()
    var history = [Plan]()
    var clipboard = NSPasteboard.general
    static var copied: CopiedMark?
    var future = [Plan]()
    var name = "Weaver"
    var drafts: Timer?
    let number: Int                // Tells this window's recovery copy from the others.

    init(number: Int) { self.number = number }
    var recoveryFolder = URL.applicationSupportDirectory.appendingPathComponent("Weaver PDF/Recovery")
    var draftRevision: UUID?
    var needsPassword = false
    let draftQueue = DispatchQueue(label: "local.weaver.pdf.drafts")

    func start() {
        window.delegate = self
        window.canvas = view
        window.tabbingIdentifier = "document"
        window.tabbingMode = .preferred
        NotificationCenter.default.addObserver(self, selector: #selector(fieldTyped),
                                               name: NSText.didChangeNotification, object: nil)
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
        drafts = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in self?.saveDraft() }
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
        let allowed = allowedCommands
        for (action, button) in buttons { button.isEnabled = allowed >> (Self.commandBits[action] ?? 1) & 1 == 1 }
        let tools: [Selector: Tool] = [#selector(selectTool): .select, #selector(editTool): .edit, #selector(textTool): .text,
                                       #selector(highlight): .highlight, #selector(underline): .underline,
                                       #selector(strikeout): .strikeout, #selector(note): .note, #selector(penTool): .pen,
                                       #selector(boxTool): .box, #selector(sign): .sign, #selector(tick): .tick,
                                       #selector(cross): .cross, #selector(dateTool): .date, #selector(redact): .redact,
                                       #selector(arrowTool): .arrow, #selector(lineTool): .line, #selector(palangTool): .palang]
        let modes: [Selector: Bool] = [#selector(toggleRail): showRail, #selector(find): finding,
                                       #selector(fit): fitMode == .page, #selector(fitWidth): fitMode == .width]
        for (action, button) in buttons {
            button.active = modes[action] ?? (tools[action] == tool)
            button.contentTintColor = button.active ? .ink : .labelColor
        }
        for button in tabs {
            button.active = button.tag == tab.rawValue
            button.contentTintColor = button.active ? .ink : .muted
        }
        if pageField.currentEditor() == nil { pageField.integerValue = index + 1 }
        total.stringValue = "/ \(plan.pages.count)"
        buttons[#selector(zoomMenu)]?.title = "\(Int((view.scaleFactor * 100).rounded()))%"
        slider.doubleValue = log2(Double(max(Self.minScale, view.scaleFactor)))
        view.overlay.needsDisplay = true
        root.needsLayout = true
    }

    func warn(_ text: String) {
        let alert = NSAlert()
        alert.messageText = text
        alert.runModal()
    }

    func canDiscard() -> Bool {
        view.finishEditing()
        captureForms()
        guard window.isDocumentEdited else { clearDraft(); return true }
        let alert = NSAlert()
        alert.messageText = "Export your changes to “\(name)”?"
        alert.informativeText = "They are lost if you discard them. Your original file has not changed."
        alert.addButton(withTitle: "Export…")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Discard").hasDestructiveAction = true
        window.makeKeyAndOrderFront(nil)
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            exportCopy()
            // Still edited if the person canceled, or while redacted pages are being redrawn.
            return !window.isDocumentEdited
        case .alertThirdButtonReturn: break
        default: return false
        }
        clearDraft()
        return true
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool { canDiscard() }
    func windowWillClose(_ notification: Notification) {
        window.isDocumentEdited = false
        drafts?.invalidate()
        NotificationCenter.default.removeObserver(self)
        // AppKit and PDFKit still use the window's parts while it closes.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { desk.readers.removeAll { $0 === self } }
    }
    func windowDidBecomeKey(_ notification: Notification) { desk.aimMenus(at: self) }

    @objc func choose() { desk.choose() }

    // A document ready to load, or nil after telling the person why not.
    func read(_ url: URL) -> PDFDocument? {
        // Finder and drops can still get here while a sheet shows progress.
        guard progressSheet == nil else { NSSound.beep(); return nil }
        guard let pdf = PDFDocument(url: url) else { warn("“\(url.lastPathComponent)” is empty, damaged or not a PDF."); return nil }
        guard unlock(pdf, url.lastPathComponent) else { return nil }
        guard pdf.pageCount > 0 else { warn("“\(url.lastPathComponent)” is empty, damaged or not a PDF."); return nil }
        return pdf
    }

    // Asks until the password fits. Returns false if the person gives up.
    func unlock(_ pdf: PDFDocument, _ name: String) -> Bool {
        var wrong = false
        while pdf.isLocked {
            let alert = NSAlert()
            alert.messageText = "“\(name)” needs a password"
            alert.informativeText = wrong ? "That password did not work. Try again." : "Weaver does not store it."
            let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 230, height: 24))
            field.setAccessibilityLabel("Password")
            alert.accessoryView = field
            alert.addButton(withTitle: "Open")
            alert.addButton(withTitle: "Cancel")
            alert.window.initialFirstResponder = field
            guard alert.runModal() == .alertFirstButtonReturn else { return false }
            wrong = !pdf.unlock(withPassword: field.stringValue)
        }
        return true
    }

    func load(_ pdf: PDFDocument, _ url: URL) {
        // Marks are drawn on the visible pages and must never reach the source, so open it twice.
        // PDFDocument.copy() shares its pages.
        let again = pdf.documentURL.flatMap(PDFDocument.init(url:))
        // A second copy of a locked file is locked too, so copy the pages that were unlocked.
        let locked = again?.isLocked == true
        guard let shown = locked ? Plan(count: pdf.pageCount).render(pdf)
                : again ?? pdf.dataRepresentation().flatMap(PDFDocument.init(data:)), shown.pageCount == pdf.pageCount else {
            warn("Could not read every page.")
            return
        }
        view.finishEditing()
        view.picked = nil
        view.leaveField()
        tool = .select
        closeFind()
        source = pdf
        needsPassword = locked
        name = url.lastPathComponent
        plan = Plan(count: pdf.pageCount)
        cleanRevision = plan.revision
        history = []
        future = []
        rail.display(nil)
        display(shown)
        fitMode = .width
        root.needsLayout = true
        root.layoutSubtreeIfNeeded()
        window.makeFirstResponder(view)
        rail.display(view.document)
        applyFit()
        // PDFKit otherwise picks the page nearest the center when several fit on screen.
        view.layoutDocumentView()
        if let first = view.document?.page(at: 0) { view.go(to: first) }
        window.isDocumentEdited = false
        if arguments.isEmpty, let file = pdf.documentURL, !file.path.hasPrefix(recoveryFolder.path) { NSDocumentController.shared.noteNewRecentDocumentURL(file) }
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
        view.finishEditing()
        plan.selection = index
        var next = plan
        if let action {
            let rows = targets
            switch action {
            case .earlier: move(rows, to: max(0, rows.first! - 1)); return
            case .later: move(rows, to: min(plan.pages.count, rows.last! + 2)); return
            case .rotate, .remove:
                // Go backwards so removals do not shift the rows still to come.
                for row in rows.reversed() {
                    guard next.apply(action, at: row) else { return }
                }
            }
            if action == .rotate {
                next.selection = index
                commit(next)
                rail.select(rows)
                refresh()
                return
            }
        } else {
            guard let prior = back ? history.last : future.last else { return }
            next = prior
        }
        commit(next, undoing: action == nil ? back : nil)
    }

    func commit(_ next: Plan, undoing: Bool? = nil) {
        guard let pdf = source else { return }
        let marksOnly = next.pages == plan.pages && next.edits == plan.edits && next.additions == plan.additions
            && next.contents == plan.contents
        var next = next
        if !marksOnly { captureForms() }
        // Page history must not undo native form typing on surviving source pages.
        let ids = Set(next.pages.map { $0 / 4 })
        for (id, values) in plan.forms where ids.contains(id) {
            if next.forms[id] != values { next.revision = UUID() }
            next.forms[id] = values
        }
        let rebuilt = marksOnly ? nil : next.render(pdf)
        guard marksOnly || rebuilt != nil else {
            warn("A page could not be copied, so nothing was changed.")
            return
        }
        plan.selection = index
        switch undoing {
        case nil: history.append(plan); future.removeAll()
        case true: future.append(plan); history.removeLast()
        case false: history.append(plan); future.removeLast()
        }
        let last = plan
        plan = next
        if undoing == nil { plan.revision = UUID() }
        if let rebuilt {
            replaceDocument(rebuilt, after: last)
            if undoing != nil, last.pages == plan.pages,
               let row = plan.pages.indices.first(where: { last.contents[plan.pages[$0] / 4] != plan.contents[plan.pages[$0] / 4] }),
               index != row { navigate(row) }
        } else {
            let changed = plan.pages.indices.filter { last.marks[plan.pages[$0] / 4] != plan.marks[plan.pages[$0] / 4] }
            changed.forEach(sync)
            if let picked = view.picked, mark(picked) == nil { view.picked = nil }
            let visible = view.visiblePages.compactMap { view.document?.index(for: $0) }
            if undoing != nil, let first = changed.first, !changed.contains(where: visible.contains) { navigate(first) }
        }
        window.isDocumentEdited = plan.revision != cleanRevision
        refresh()
    }
    var targets: IndexSet {
        showRail && !rail.selection.isEmpty ? rail.selection : IndexSet(integer: index)
    }

    func move(_ rows: IndexSet, to gap: Int) {
        guard source?.allowsDocumentAssembly == true else { return }
        var next = plan
        guard next.move(rows, to: gap) else { return }
        commit(next)
        rail.select(IndexSet(integersIn: next.selection..<(next.selection + rows.count)))
        refresh()
    }
    // Swapping the document resets PDFView, so put zoom and position back.
    private func replaceDocument(_ document: PDFDocument, after last: Plan) {
        let middle = NSPoint(x: view.bounds.midX, y: view.bounds.midY)
        let anchor = view.page(for: middle, nearest: true).map { (view.document!.index(for: $0), view.convert(middle, to: $0)) }
        let scale = view.scaleFactor
        view.picked = nil
        view.leaveField()
        rail.display(nil)
        var resume: (row: Int, place: Int)?
        if finding, matches.indices.contains(match), let old = view.document {
            let rows = matches.map { UInt64($0.pages.first.map(old.index(for:)) ?? 0) }
            var place: UInt64 = 0
            let row = weaver_resume(rows, rows.count, UInt64(match), last.pages, last.pages.count, plan.pages, plan.pages.count,
                                    UInt64(plan.selection), &place)
            if blood_last_trap_code() == 0 { resume = (Int(row), Int(place)) }
        }
        resetSearch()
        resumeMatch = resume
        display(document)
        if fitMode == .none { view.scaleFactor = scale } else { applyFit() }
        view.layoutDocumentView()
        view.go(to: document.page(at: plan.selection)!)
        if last.pages == plan.pages, let (row, point) = anchor, let page = document.page(at: row) {
            scroll(page, point, to: middle)
        }
        rail.display(view.document)
        if finding { runSearch() }
    }

    @objc func earlier() { change(.earlier) }
    @objc func later() { change(.later) }
    @objc func rotate() { change(.rotate) }
    @objc func removePage() { change(.remove) }
    @objc func undo() { view.finishEditing(); if !history.isEmpty { change(back: true) } }
    @objc func menuUndo() {
        if let text = window.firstResponder as? NSTextView { text.undoManager?.undo() }
        else { undo() }
    }
    @objc func redo() { view.finishEditing(); if !future.isEmpty { change() } }
    @objc func menuRedo() {
        if let text = window.firstResponder as? NSTextView { text.undoManager?.redo() }
        else { redo() }
    }
    @objc func exportCopy() {
        view.finishEditing()
        captureForms()
        let revision = plan.revision
        finished(plan) { doc, plan, notes in
            guard self.save(doc, suffix: "Weaver", of: plan, notes: notes) else { return }
            self.cleanRevision = revision
            self.window.isDocumentEdited = false
            self.clearDraft()
        }
    }

}

let app = NSApplication.shared
if arguments == ["--build-icon"] { try buildIcon(); exit(0) }
let desk = Desk()
app.setActivationPolicy(.regular)
app.delegate = desk
if arguments.first == "--ui-test" {
    desk.prepare()
    // Nothing a test does may reach the recovery copies of the person running it.
    desk.readers[0].drafts?.invalidate()
    desk.readers[0].recoveryFolder = FileManager.default.temporaryDirectory.appendingPathComponent("weaver-test-\(getpid())")
    desk.readers[0].uiTest(arguments.dropFirst().first)
    exit(0)
}
app.run()
