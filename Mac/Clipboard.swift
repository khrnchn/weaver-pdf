import PDFKit

// Marks stay in memory, so nothing on the system clipboard is ever read back as one. Other apps get a picture or text.
struct CopiedMark {
    var mark: Markup
    var rotation: Int
    var change: Int                // The clipboard's change count. Once it moves on, something newer was copied.
}

extension Markup {
    // The same mark for a page that is turned differently, around the same middle.
    func turned(from old: Int, to new: Int) -> Markup {
        var result = self
        let turn = ((new - old) % 360 + 360) % 360
        guard turn != 0 else { return result }
        if kind == .text || kind == .palang || picture != nil { result.turn = (self.turn + turn) % 360 }
        result.strokes = strokes.map { stroke in
            var stroke = stroke
            stroke.withUnsafeMutableBytes { _ = weaver_turn($0.baseAddress?.assumingMemoryBound(to: Double.self), $0.count / 8, Int32(turn)) }
            return stroke
        }
        if turn % 180 != 0 { result.rect = CGRect(x: rect.midX - rect.height / 2, y: rect.midY - rect.width / 2, width: rect.height, height: rect.width) }
        return result
    }

    // Ink or a picture on a clear background, for pasting into other apps.
    var png: Data? {
        if let picture { return NSBitmapImageRep(cgImage: picture).representation(using: .png, properties: [:]) }
        let scale: CGFloat = 4, space = rect.insetBy(dx: -size, dy: -size)
        guard !strokes.isEmpty, space.width * space.height < 1_000_000,
              let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(ceil(space.width * scale)), pixelsHigh: Int(ceil(space.height * scale)),
                                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        image.size = space.size
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: image)
        color.setStroke()
        for stroke in strokes where stroke.count > 1 {
            let path = NSBezierPath()
            path.lineWidth = size
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            for (i, point) in stroke.enumerated() {
                let p = CGPoint(x: size + point.x * rect.width, y: size + point.y * rect.height)
                if i == 0 { path.move(to: p) } else { path.line(to: p) }
            }
            path.stroke()
        }
        NSGraphicsContext.current?.flushGraphics()
        return image.representation(using: .png, properties: [:])
    }
}

extension Reader {
    // Highlights and lines under text belong to their words, so they are not copied.
    var pickedMark: Markup? { view.picked.flatMap(mark).flatMap { $0.lines.isEmpty ? $0 : nil } }
    var canPaste: Bool {
        available(#selector(textTool)) && (Self.copied?.change == clipboard.changeCount || clipboard.availableType(from: [.string, .png, .tiff, .fileURL]) != nil)
    }

    func copyPicked() {
        guard let pick = view.picked, let mark = pickedMark, let page = view.document?.page(at: pick.row) else { return }
        // Keep it on this Mac, and out of clipboard histories when it is a signature.
        clipboard.prepareForNewContents(with: .currentHostOnly)
        let item = NSPasteboardItem()
        if let png = mark.png { item.setData(png, forType: .png) }
        if !mark.text.isEmpty { item.setString(mark.text, forType: .string) }
        if mark.kind == .signature { item.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")) }
        clipboard.writeObjects([item])
        Self.copied = CopiedMark(mark: mark, rotation: page.rotation, change: clipboard.changeCount)
    }

    // Paste in the middle of `point`, or where weaver_paste puts it on the page being worked on.
    func pasteMark(at point: NSPoint? = nil) {
        guard canPaste, let document = view.document else { return }
        // Two pages can be on screen, so a picked mark in sight says more than the current page number.
        var row = index
        if let point, let page = view.page(for: point, nearest: true) { row = document.index(for: page) }
        else if let pick = view.picked, view.pickedInSight { row = pick.row }
        guard let page = document.page(at: row) else { return }
        let visible = view.convert(view.bounds, to: page).intersection(page.bounds(for: .cropBox))
        if let copied = Self.copied, copied.change == clipboard.changeCount {
            place(copied.mark.turned(from: copied.rotation, to: page.rotation), row: row, page: page, visible: visible, point: point)
        } else if let picture = pastedPicture {
            insertPicture(picture.image, size: picture.size, row: row, at: point)
        } else if let text = clipboard.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
            guard text.count <= 20_000 else { warn("This text is too long for one text box."); return }
            var mark = newMark(.text, rect: .zero)
            mark.text = text
            let sideways = page.rotation % 180 != 0
            let width = min(mark.textSize(width: 100_000).width, max(60, (sideways ? visible.height : visible.width) * 0.8))
            mark.rect = CGRect(origin: CGPoint(x: visible.midX - width / 2, y: visible.midY), size: CGSize(width: width, height: mark.textSize(width: width).height))
            place(mark.turned(from: 0, to: page.rotation), row: row, page: page, visible: visible, point: point)
        }
    }

    func place(_ mark: Markup, row: Int, page: PDFPage, visible: CGRect, point: NSPoint?) {
        var mark = mark
        mark.id = UUID()
        if let point {
            let p = view.convert(point, to: page)
            mark.rect.origin = CGPoint(x: p.x - mark.rect.width / 2, y: p.y - mark.rect.height / 2)
            mark.rect = clamped(mark.rect, to: page)
        } else {
            let taken = (plan.marks[plan.pages[row] / 4] ?? []).filter { $0.kind == mark.kind }.map { core_Cell($0.rect) }
            let spot = weaver_paste(core_Cell(mark.rect), taken, taken.count, core_Cell(visible), core_Cell(page.bounds(for: .cropBox)))
            guard blood_last_trap_code() == 0 else { return }
            mark.rect = CGRect(spot)
        }
        insert(mark, row: row)
    }

    @objc func duplicatePicked() {
        guard let pick = view.picked, let mark = pickedMark, let page = view.document?.page(at: pick.row) else { return }
        place(mark, row: pick.row, page: page, visible: page.bounds(for: .cropBox), point: nil)
    }

    // For initials: the same mark in the same place on every other page, as one step to undo.
    @objc func repeatPicked() {
        guard let pick = view.picked, let mark = pickedMark, let document = view.document, let from = document.page(at: pick.row) else { return }
        var next = plan
        var done = Set([plan.pages[pick.row] / 4])
        for row in plan.pages.indices where done.insert(plan.pages[row] / 4).inserted {
            guard let page = document.page(at: row) else { continue }
            var copy = mark.turned(from: from.rotation, to: page.rotation)
            copy.id = UUID()
            copy.rect = clamped(copy.rect, to: page)
            next.marks[plan.pages[row] / 4, default: []].append(copy)
        }
        commit(next)
        refresh()
    }
}

extension DocumentView {
    override func copy(_ sender: Any?) {
        if reader?.pickedMark != nil { reader?.copyPicked() } else { super.copy(sender) }
    }
    @objc func cut(_ sender: Any?) {
        guard reader?.pickedMark != nil else { return }
        reader?.copyPicked()
        reader?.deletePicked()
    }
    @objc func paste(_ sender: Any?) { reader?.pasteMark() }
    @objc func pasteHere(_ sender: NSMenuItem) { reader?.pasteMark(at: (sender.representedObject as? NSValue)?.pointValue) }

    // PDFView has this method but does not declare it, so its own answer for other items has to be looked up.
    @objc func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(copy(_:)): return reader?.pickedMark != nil || currentSelection?.string?.isEmpty == false
        case #selector(cut): return reader?.pickedMark != nil
        case #selector(paste), #selector(pasteHere): return reader?.canPaste == true
        default:
            let name = #selector(validateMenuItem)
            guard let method = class_getInstanceMethod(PDFView.self, name) else { return true }
            typealias Original = @convention(c) (AnyObject, Selector, NSMenuItem) -> Bool
            return unsafeBitCast(method_getImplementation(method), to: Original.self)(self, name, item)
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let reader, reader.tool == .select else { return super.menu(for: event) }
        let point = convert(event.locationInWindow, from: nil)
        let here = NSMenuItem(title: "Paste", action: #selector(pasteHere), keyEquivalent: "")
        here.target = self
        here.representedObject = NSValue(point: point)
        guard let pick = hit(point) else {
            let menu = super.menu(for: event) ?? NSMenu()
            if reader.canPaste {
                menu.insertItem(here, at: 0)
                menu.insertItem(.separator(), at: 1)
            }
            return menu
        }
        finishEditing()
        window?.makeFirstResponder(self)
        picked = pick
        let menu = NSMenu()
        if reader.pickedMark != nil {
            for (title, action) in [("Cut", #selector(cut)), ("Copy", #selector(copy(_:)))] {
                menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = self
            }
        }
        if reader.canPaste { menu.addItem(here) }
        if reader.pickedMark != nil {
            reader.add(menu, "Duplicate", #selector(Reader.duplicatePicked))
            reader.add(menu, "Add to All Pages", #selector(Reader.repeatPicked))
        }
        menu.addItem(.separator())
        reader.add(menu, "Delete", #selector(Reader.deletePicked))
        return menu
    }
}
