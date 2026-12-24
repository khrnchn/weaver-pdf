import PDFKit

extension Reader {
    // MARK: Tools

    func use(_ value: Tool) {
        view.finishEditing()
        view.picked = nil
        tool = value
        if source != nil { window.makeFirstResponder(view) }
        refresh()
    }

    @objc func selectTool() { use(.select) }
    @objc func textTool() { use(.text) }
    @objc func editTool() { use(.edit) }
    @objc func penTool() { use(.pen) }
    @objc func boxTool() { use(.box) }
    @objc func note() { use(.note) }
    @objc func highlight() { textMark(.highlight, .highlight) }
    @objc func underline() { textMark(.underline, .underline) }
    @objc func strikeout() { textMark(.strikeout, .strikeout) }

    // Mark text that is already selected, otherwise wait for a drag.
    private func textMark(_ kind: Markup.Kind, _ next: Tool) {
        if view.currentSelection?.string?.isEmpty == false { markText(kind) } else { use(next) }
    }

    @objc func sign() {
        view.finishEditing()
        let alert = NSAlert()
        var saved: SignatureStore.Drawing?
        var canSave = true
        do { saved = try SignatureStore.load() }
        catch { canSave = false }
        alert.messageText = saved == nil ? "Draw your signature" : "Your signature"
        alert.informativeText = canSave
            ? "Draw below, then click the page to place the ink. Press Esc to cancel placement."
            : "Keychain is unavailable. You can still draw a signature for this document."
        let pad = SignaturePad(frame: NSRect(x: 0, y: 30, width: 360, height: 120))
        pad.setAccessibilityLabel("Signature drawing area")
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 360, height: 150))
        let clear = NSButton(title: "Clear", target: pad, action: #selector(SignaturePad.clear))
        clear.sizeToFit()
        let remember = NSButton(checkboxWithTitle: saved == nil ? "Save to this Mac’s Keychain" : "Replace saved signature",
                                target: nil, action: nil)
        remember.isEnabled = canSave
        remember.sizeToFit()
        remember.setFrameOrigin(NSPoint(x: box.bounds.width - remember.frame.width, y: 4))
        pad.strokes = saved ?? []
        box.addSubview(pad)
        box.addSubview(clear)
        box.addSubview(remember)
        alert.accessoryView = box
        pad.confirm = alert.addButton(withTitle: "Place Signature")
        pad.confirm?.isEnabled = saved != nil
        alert.addButton(withTitle: "Cancel")
        if saved != nil { alert.addButton(withTitle: "Forget Saved Signature…") }
        let choice = alert.runModal()
        if choice == .alertThirdButtonReturn {
            let confirm = NSAlert()
            confirm.messageText = "Remove the saved signature from this Mac?"
            confirm.informativeText = "Signatures already placed in PDFs will stay there."
            confirm.addButton(withTitle: "Cancel")
            confirm.addButton(withTitle: "Remove")
            if confirm.runModal() == .alertSecondButtonReturn {
                do { try SignatureStore.remove() } catch { NSAlert(error: error).runModal() }
            }
            return
        }
        guard choice == .alertFirstButtonReturn else { return }
        if remember.state == .on {
            do { try SignatureStore.save(pad.strokes) }
            catch { warn("Could not save to Keychain. You can still place the signature in this document.") }
        }
        signature = pad.strokes
        use(.sign)
    }

    // MARK: Style

    static let palette = [0x1C1F26, 0xE5484D, 0xF76B15, 0xFFD60A, 0x30A46C, 0x3E63DD].map {
        NSColor(srgbRed: CGFloat($0 >> 16) / 255, green: CGFloat($0 >> 8 & 255) / 255, blue: CGFloat($0 & 255) / 255, alpha: 1)
    }

    func color(_ kind: Markup.Kind) -> NSColor {
        if let chosen = colors[kind] { return chosen }
        switch kind {
        case .highlight, .note: return Self.palette[3]
        case .underline, .strikeout, .box: return Self.palette[1]
        case .pen: return Self.palette[5]
        case .text, .signature, .check: return Self.palette[0]
        }
    }

    func size(_ kind: Markup.Kind) -> CGFloat {
        sizes[kind] ?? (kind == .text ? 14 : kind == .signature || kind == .check ? 1.6 : 2)
    }

    func newMark(_ kind: Markup.Kind, rect: CGRect) -> Markup {
        Markup(kind: kind, rect: rect, color: color(kind), size: size(kind), font: textFont)
    }

    // What the style bar describes: the text being typed, the picked mark, or the next mark.
    var styled: Markup? {
        view.editingMark ?? view.picked.flatMap(mark) ?? tool.kind.map { newMark($0, rect: .zero) }
    }

    @objc func pickColor(_ sender: NSButton) { restyle { $0.color = Self.palette[sender.tag] } }
    @objc func smallerSize() { stepSize(-1) }
    @objc func largerSize() { stepSize(1) }
    private func stepSize(_ step: CGFloat) {
        restyle {
            $0.size = $0.kind == .text ? min(144, max(6, $0.size + step * ($0.size >= 24 ? 4 : 1)))
                : min(12, max(1, $0.size + step))
        }
    }

    @objc func fontMenu() {
        guard let mark = styled, let font = NSFont(name: mark.font, size: 12) else { return }
        let menu = NSMenu()
        for family in ["Helvetica", "Helvetica Neue", "Arial", "Times New Roman", "Georgia", "Courier New"] {
            let item = menu.addItem(withTitle: family, action: #selector(pickFamily), keyEquivalent: "")
            item.target = self
            item.state = font.familyName == family ? .on : .off
        }
        menu.addItem(.separator())
        for (title, trait) in [("Bold", NSFontTraitMask.boldFontMask), ("Italic", .italicFontMask)] {
            let item = menu.addItem(withTitle: title, action: #selector(toggleTrait), keyEquivalent: "")
            item.target = self
            item.tag = Int(trait.rawValue)
            item.state = NSFontManager.shared.traits(of: font).contains(trait) ? .on : .off
        }
        menu.popUp(positioning: nil, at: .zero, in: buttons[#selector(fontMenu)])
    }

    @objc func pickFamily(_ sender: NSMenuItem) {
        restyle { mark in
            guard let font = NSFont(name: mark.font, size: 12) else { return }
            mark.font = NSFontManager.shared.convert(font, toFamily: sender.title).fontName
        }
    }

    @objc func toggleTrait(_ sender: NSMenuItem) {
        let trait = NSFontTraitMask(rawValue: UInt(sender.tag))
        restyle { mark in
            guard let font = NSFont(name: mark.font, size: 12) else { return }
            let manager = NSFontManager.shared
            mark.font = (manager.traits(of: font).contains(trait) ? manager.convert(font, toNotHaveTrait: trait)
                         : manager.convert(font, toHaveTrait: trait)).fontName
        }
    }

    private func restyle(_ change: (inout Markup) -> Void) {
        guard var mark = styled else { return }
        change(&mark)
        if mark.fill == nil {
            colors[mark.kind] = mark.color
            sizes[mark.kind] = mark.size
            if mark.kind == .text { textFont = mark.font }
        }
        if view.editingMark != nil { view.restyle(change) }
        else if let pick = view.picked, let page = view.document?.page(at: pick.row) {
            if mark.kind == .text, let old = self.mark(pick) {
                // A single line stays on one line when its font grows.
                let width = view.convert(old.rect, from: page).width / view.scaleFactor
                let single = !old.text.contains("\n") && old.textSize(width: 100_000).width <= width + 1
                mark.rect = fitText(mark, on: page, widen: single)
            }
            replace(pick, with: mark)
        }
        refresh()
    }

    // Grow a text box downward, as seen on screen, until all of its text shows.
    private func fitText(_ mark: Markup, on page: PDFPage, widen: Bool = false) -> CGRect {
        if mark.cells > 0 { return mark.rect }
        let frame = view.convert(mark.rect, from: page)
        let s = view.scaleFactor
        var width = frame.width / s
        if widen {
            let room = (view.convert(page.bounds(for: .cropBox), from: page).maxX - frame.minX) / s
            width = max(width, min(room, mark.textSize(width: 100_000).width))
        }
        let height = max(frame.height / s, mark.textSize(width: width).height)
        return view.convert(CGRect(x: frame.minX, y: frame.maxY - height * s, width: width * s, height: height * s), to: page)
    }

    // Rewrite the page's own text. Returns why not, if it cannot be done.
    func replaceText(_ old: String, in line: CGRect, with new: String, style: TextStyle?, row: Int) -> Error? {
        guard let source, plan.pages.indices.contains(row), let page = plan.sourcePage(row, in: source) else { return nil }
        do {
            var next = plan
            next.contents[plan.pages[row] / 4] = try page.replacing(old, in: line, with: new, style: style)
            next.selection = row
            commit(next)
            return nil
        } catch { return error }
    }

    // MARK: Marks

    func mark(_ pick: Pick) -> Markup? {
        guard case let .mark(id) = pick.target, plan.pages.indices.contains(pick.row) else { return nil }
        return plan.marks[plan.pages[pick.row] / 4]?.first { $0.id == id }
    }

    func originalPositions(_ row: Int) -> [Int] {
        guard plan.pages.indices.contains(row), let source, let page = plan.sourcePage(row, in: source) else { return [] }
        let changes = plan.edits[plan.pages[row] / 4] ?? [:]
        return view.originals(on: page).indices.filter { changes[$0]?.isNull != true }
    }

    func clamped(_ rect: CGRect, to page: PDFPage) -> CGRect {
        let box = page.bounds(for: .cropBox)
        return CGRect(x: max(box.minX, min(rect.minX, box.maxX - rect.width)),
                      y: max(box.minY, min(rect.minY, box.maxY - rect.height)), width: rect.width, height: rect.height)
    }

    func insert(_ mark: Markup, row: Int, pick: Bool = true) {
        guard plan.pages.indices.contains(row) else { return }
        var next = plan
        next.marks[plan.pages[row] / 4, default: []].append(mark)
        commit(next)
        if pick {
            if tool != .edit { tool = .select }
            view.picked = Pick(row: row, target: .mark(mark.id))
        }
        refresh()
    }

    func replace(_ pick: Pick, with mark: Markup?, on row: Int? = nil) {
        guard case let .mark(id) = pick.target else { return }
        let from = plan.pages[pick.row] / 4
        let to = plan.pages[row ?? pick.row] / 4
        guard let i = plan.marks[from]?.firstIndex(where: { $0.id == id }) else { return }
        if from == to, plan.marks[from]![i] == mark { sync(pick.row); return }
        var next = plan
        if from == to, let mark { next.marks[from]![i] = mark }
        else {
            next.marks[from]!.remove(at: i)
            if let mark { next.marks[to, default: []].append(mark) }
        }
        commit(next)
        view.picked = mark == nil ? nil : Pick(row: row ?? pick.row, target: pick.target)
    }

    func setRect(_ pick: Pick, _ rect: CGRect, on row: Int) {
        guard let page = view.document?.page(at: row) else { return }
        let rect = clamped(rect, to: page)
        switch pick.target {
        case .mark:
            guard var mark = mark(pick) else { return }
            let dx = rect.minX - mark.rect.minX, dy = rect.minY - mark.rect.minY
            mark.lines = mark.lines.map { $0.offsetBy(dx: dx, dy: dy) }
            mark.rect = rect
            if mark.kind == .text { mark.rect = clamped(fitText(mark, on: page), to: page) }
            replace(pick, with: mark, on: row)
        case let .original(i):
            var next = plan
            next.edits[plan.pages[pick.row] / 4, default: [:]][i] = rect
            commit(next)
            view.picked = pick
        }
    }

    @objc func editPicked() { view.editPicked() }
    @objc func deletePicked() {
        guard let pick = view.picked else { return }
        switch pick.target {
        case .mark: replace(pick, with: nil)
        case let .original(i):
            var next = plan
            next.edits[plan.pages[pick.row] / 4, default: [:]][i] = .null
            commit(next)
        }
        view.picked = nil
    }

    func markText(_ kind: Markup.Kind) {
        guard let doc = view.document, let lines = view.currentSelection?.selectionsByLine() else { return }
        var rects = [Int: [CGRect]]()
        for line in lines {
            for page in line.pages {
                let rect = line.bounds(for: page).intersection(page.bounds(for: .cropBox))
                if !rect.isEmpty { rects[doc.index(for: page), default: []].append(rect) }
            }
        }
        var next = plan
        for (row, lines) in rects where plan.pages.indices.contains(row) {
            var mark = newMark(kind, rect: lines.dropFirst().reduce(lines[0]) { $0.union($1) })
            mark.lines = lines
            next.marks[plan.pages[row] / 4, default: []].append(mark)
        }
        view.clearSelection()
        if !rects.isEmpty { commit(next) }
    }

    // Redraw one page's marks without replacing the document, so the view stays put.
    func sync(_ row: Int) {
        guard let page = view.document?.page(at: row), plan.pages.indices.contains(row) else { return }
        for item in page.annotations where item is MarkAnnotation {
            if let popup = item.popup { page.removeAnnotation(popup) }
            page.removeAnnotation(item)
        }
        for mark in plan.marks[plan.pages[row] / 4] ?? [] { page.addAnnotation(mark.annotation()) }
        view.annotationsChanged(on: page)
        rail.redraw(IndexSet(integer: row))
    }

    // MARK: Zoom

    // Keep the page point under `anchor` still. The default anchor is the middle of the view.
    func zoom(to value: CGFloat, at anchor: NSPoint? = nil) {
        fitMode = .none
        rescale(value, at: anchor ?? NSPoint(x: view.bounds.midX, y: view.bounds.midY))
    }

    private func rescale(_ value: CGFloat, at anchor: NSPoint) {
        guard let page = view.page(for: anchor, nearest: true) else { return }
        let point = view.convert(anchor, to: page)
        view.scaleFactor = min(Self.maxScale, max(Self.minScale, value))
        view.layoutDocumentView()
        scroll(page, point, to: anchor)
        refresh()
    }

    func scroll(_ page: PDFPage, _ point: CGPoint, to anchor: NSPoint) {
        guard let content = view.documentView, let clip = content.enclosingScrollView?.contentView else { return }
        let now = clip.convert(view.convert(point, from: page), from: view)
        let wanted = clip.convert(anchor, from: view)
        var bounds = clip.bounds
        bounds.origin.x += now.x - wanted.x
        bounds.origin.y += now.y - wanted.y
        clip.scroll(to: clip.constrainBoundsRect(bounds).origin)
        clip.enclosingScrollView?.reflectScrolledClipView(clip)
    }

    // Reapply after a resize or a document change.
    func applyFit() {
        guard view.document != nil else { return }
        switch fitMode {
        case .none: break
        case .width: view.autoScales = true
        case .page:
            guard let page = view.currentPage else { return }
            let box = page.bounds(for: .cropBox).size
            let size = page.rotation % 180 == 0 ? box : CGSize(width: box.height, height: box.width)
            let margins = view.pageBreakMargins
            let scale = min(view.bounds.width / (size.width + margins.left + margins.right),
                            view.bounds.height / (size.height + margins.top + margins.bottom))
            view.autoScales = false
            view.scaleFactor = min(Self.maxScale, max(Self.minScale, scale))
            view.layoutDocumentView()
            scroll(page, CGPoint(x: page.bounds(for: .cropBox).midX, y: page.bounds(for: .cropBox).midY),
                   to: NSPoint(x: view.bounds.midX, y: view.bounds.midY))
        }
    }

    @objc func fitWidth() { fitMode = .width; applyFit(); refresh() }
    @objc func fit() { fitMode = .page; applyFit(); refresh() }
    @objc func larger() { zoom(to: Self.steps.first { $0 > view.scaleFactor * 1.01 } ?? Self.maxScale) }
    @objc func smaller() { zoom(to: Self.steps.last { $0 < view.scaleFactor * 0.99 } ?? Self.minScale) }
    @objc func slideZoom() { zoom(to: pow(2, slider.doubleValue)) }
    @objc func pickZoom(_ sender: NSMenuItem) { zoom(to: CGFloat(sender.tag) / 100) }
    @objc func actualSize() { zoom(to: 1) }

    @objc func zoomMenu() {
        let menu = NSMenu()
        zoomItems(menu)
        menu.addItem(.separator())
        for percent in [50, 75, 100, 125, 150, 200, 400] {
            let item = menu.addItem(withTitle: "\(percent)%", action: #selector(pickZoom), keyEquivalent: "")
            item.target = self
            item.tag = percent
            item.state = Int((view.scaleFactor * 100).rounded()) == percent ? .on : .off
        }
        menu.popUp(positioning: nil, at: .zero, in: buttons[#selector(zoomMenu)])
    }
}
