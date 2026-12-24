import PDFKit
import UniformTypeIdentifiers

// Curves through the points a mouse or trackpad gave.
func smoothed(_ points: [CGPoint]) -> [CGPoint] {
    guard points.count > 2 else { return points }
    let flat = points.flatMap { [Double($0.x), Double($0.y)] }
    var out = [Double](repeating: 0, count: (points.count * 4 - 3) * 2)
    guard weaver_smooth(flat, flat.count, &out, out.count) == 0, blood_last_trap_code() == 0 else { return points }
    return stride(from: 0, to: out.count, by: 2).map { CGPoint(x: out[$0], y: out[$0 + 1]) }
}

// The three ways to make a signature share one area.
final class SignaturePad: NSView, NSTextFieldDelegate {
    enum Way: Int { case draw, type, photo }
    static let fonts = ["SnellRoundhand", "SavoyeLetPlain", "SignPainter-HouseScript", "BradleyHandITCTT-Bold", "Noteworthy-Light"]
    static let inks = [NSColor(srgbRed: 0.11, green: 0.12, blue: 0.15, alpha: 1), NSColor(srgbRed: 0.09, green: 0.2, blue: 0.62, alpha: 1)]
    var way = Way.draw { didSet { refresh() } }
    var strokes = [[CGPoint]]()
    var photo: CGImage?
    var words = "" { didSet { refresh() } }
    var font = 0 { didSet { refresh() } }
    var ink = 0 { didSet { refresh() } }
    weak var confirm: NSButton?
    // Under the button that opens a photo, while there is none.
    var onPhoto: ((Data) -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL, .png, .tiff])
    }
    required init?(coder: NSCoder) { fatalError() }

    // What would be placed now, or nil while there is nothing yet.
    var signature: Signature? {
        switch way {
        case .draw:
            // Fit the frame to the ink, so it lands under the pointer and its handles hug it.
            let lines = strokes.filter { $0.count > 1 }.map(smoothed)
            var points = lines.joined().map { CGPoint(x: $0.x * bounds.width, y: $0.y * bounds.height) }
            guard !points.isEmpty else { return nil }
            let frame = points.withUnsafeMutableBytes { weaver_drawn($0.baseAddress!.assumingMemoryBound(to: Double.self), $0.count / 8) }
            guard blood_last_trap_code() == 0 else { return nil }
            var start = 0
            return Signature(strokes: lines.map { line in
                defer { start += line.count }
                return points[start..<(start + line.count)].map { CGPoint(x: min(1, max(0, $0.x)), y: min(1, max(0, $0.y))) }
            }, shape: min(20, max(0.2, frame.width / frame.height)))
        case .type: return typed().map { Signature(picture: $0) }
        case .photo: return photo.map { Signature(picture: $0) }
        }
    }

    private func refresh() {
        confirm?.isEnabled = signature != nil
        needsDisplay = true
    }

    private func typed() -> CGImage? {
        let name = words.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let font = NSFont(name: Self.fonts[font], size: 240) else { return nil }
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: name, attributes: [.font: font, .foregroundColor: Self.inks[ink]]))
        // Script letters reach well outside their advance widths.
        let space = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds).insetBy(dx: -6, dy: -6)
        let scale = min(1, 2000 / space.width)
        guard space.width > 12, let context = CGContext(data: nil, width: Int(ceil(space.width * scale)), height: Int(ceil(space.height * scale)), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.scaleBy(x: scale, y: scale)
        context.textPosition = CGPoint(x: -space.minX, y: -space.minY)
        CTLineDraw(line, context)
        return context.makeImage()
    }

    func controlTextDidChange(_ note: Notification) { words = (note.object as? NSTextField)?.stringValue ?? "" }

    override func mouseDown(with event: NSEvent) {
        guard way == .draw else { return }
        strokes.append([])
        mouseDragged(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        guard way == .draw, !strokes.isEmpty else { return }
        let p = convert(event.locationInWindow, from: nil)
        strokes[strokes.count - 1].append(CGPoint(x: min(0.99, max(0.01, p.x / bounds.width)), y: min(0.97, max(0.03, p.y / bounds.height))))
        refresh()
    }

    override func resetCursorRects() { if way == .draw { addCursorRect(bounds, cursor: .crosshair) } }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { way == .photo && picture(in: sender.draggingPasteboard) != nil ? .copy : [] }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard way == .photo, let data = picture(in: sender.draggingPasteboard) else { return false }
        onPhoto?(data)
        return true
    }
    func picture(in board: NSPasteboard) -> Data? {
        if let url = NSURL(from: board) as URL?, url.isFileURL {
            return UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true ? try? Data(contentsOf: url) : nil
        }
        return board.data(forType: .png) ?? board.data(forType: .tiff)
    }

    override func draw(_ dirtyRect: NSRect) {
        // Always paper, since the ink ends up on a page.
        NSColor.white.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
        NSColor.separatorColor.setStroke()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 6, yRadius: 6).stroke()
        func hint(_ words: String) {
            let look: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor(white: 0.45, alpha: 1)]
            let size = (words as NSString).size(withAttributes: look)
            (words as NSString).draw(at: NSPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2), withAttributes: look)
        }
        guard way == .draw else {
            guard let image = signature?.picture else {
                hint(way == .type ? "Type your name below" : "Drop a photo of your signature here")
                return
            }
            let room = bounds.insetBy(dx: 18, dy: 14), scale = min(room.width / CGFloat(image.width), room.height / CGFloat(image.height))
            let size = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
            NSGraphicsContext.current?.imageInterpolation = .high
            NSGraphicsContext.current?.cgContext.draw(image, in: CGRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2, width: size.width, height: size.height))
            return
        }
        NSColor(white: 0.8, alpha: 1).setStroke()
        let line = NSBezierPath()
        line.move(to: NSPoint(x: 28, y: 34.5))
        line.line(to: NSPoint(x: bounds.width - 28, y: 34.5))
        line.stroke()
        if strokes.isEmpty { hint("Sign here with your mouse or trackpad") }
        Self.inks[ink].setStroke()
        for stroke in strokes where stroke.count > 1 {
            let path = NSBezierPath()
            path.lineWidth = 2.5
            path.lineJoinStyle = .round
            path.lineCapStyle = .round
            for (i, sample) in smoothed(stroke).enumerated() {
                let p = CGPoint(x: sample.x * bounds.width, y: sample.y * bounds.height)
                if i == 0 { path.move(to: p) } else { path.line(to: p) }
            }
            path.stroke()
        }
    }

    @objc func clear() {
        strokes = []
        photo = nil
        refresh()
    }
}

// The sheet's controls. Each way to sign shows its own row under the pad.
final class SignatureSheet: NSView {
    let pad = SignaturePad(frame: NSRect(x: 0, y: 72, width: 440, height: 150))
    let ways = NSSegmentedControl(labels: ["Draw", "Type", "Photo"], trackingMode: .selectOne, target: nil, action: nil)
    let clear = NSButton(title: "Clear", target: nil, action: nil)
    let name = NSTextField()
    let styles = NSPopUpButton()
    let choose = NSButton(title: "Choose Photo…", target: nil, action: nil)
    let paste = NSButton(title: "Paste", target: nil, action: nil)
    let inks = NSSegmentedControl(labels: ["Black", "Blue"], trackingMode: .selectOne, target: nil, action: nil)
    let remember = NSButton(checkboxWithTitle: "Save on this Mac to use again", target: nil, action: nil)
    let problem = NSTextField(labelWithString: "")
    var clipboard = NSPasteboard.general

    init(canSave: Bool) {
        super.init(frame: NSRect(x: 0, y: 0, width: 440, height: 262))
        pad.setAccessibilityLabel("Signature area")
        pad.onPhoto = { [weak self] in self?.read($0) }
        ways.frame = NSRect(x: 110, y: 232, width: 220, height: 24)
        ways.segmentDistribution = .fillEqually
        ways.selectedSegment = 0
        name.placeholderString = "Your name"
        name.delegate = pad
        name.frame = NSRect(x: 0, y: 38, width: 180, height: 24)
        for (i, font) in SignaturePad.fonts.enumerated() {
            styles.addItem(withTitle: "Style \(i + 1)")
            styles.lastItem?.attributedTitle = NSAttributedString(string: "Signature", attributes: [.font: NSFont(name: font, size: 16) ?? .systemFont(ofSize: 14)])
        }
        styles.frame = NSRect(x: 186, y: 36, width: 130, height: 28)
        styles.setAccessibilityLabel("Style")
        // Push buttons have invisible margins on some versions of macOS.
        clear.frame = clear.frame(forAlignmentRect: NSRect(x: 0, y: 38, width: 72, height: 24))
        choose.frame = choose.frame(forAlignmentRect: NSRect(x: 0, y: 38, width: 126, height: 24))
        paste.frame = paste.frame(forAlignmentRect: NSRect(x: 134, y: 38, width: 72, height: 24))
        inks.frame = NSRect(x: 330, y: 38, width: 110, height: 24)
        inks.selectedSegment = 0
        inks.setAccessibilityLabel("Ink color")
        remember.frame = NSRect(x: 0, y: 6, width: 440, height: 20)
        remember.isEnabled = canSave
        problem.frame = NSRect(x: 214, y: 40, width: 226, height: 18)
        problem.font = .systemFont(ofSize: 12)
        problem.textColor = .systemRed
        problem.alignment = .right
        for (control, action) in [(ways, #selector(change)), (styles, #selector(change)), (inks, #selector(change)), (clear, #selector(wipe)),
                                  (choose, #selector(choosePhoto)), (paste, #selector(pastePhoto))] as [(NSControl, Selector)] {
            control.target = self
            control.action = action
        }
        for item in [pad, ways, clear, name, styles, choose, paste, inks, remember, problem] { addSubview(item) }
        change()
    }
    required init?(coder: NSCoder) { fatalError() }

    @objc func change() {
        pad.font = styles.indexOfSelectedItem
        pad.ink = inks.selectedSegment
        pad.way = SignaturePad.Way(rawValue: ways.selectedSegment)!
        clear.isHidden = pad.way != .draw
        name.isHidden = pad.way != .type
        styles.isHidden = pad.way != .type
        choose.isHidden = pad.way != .photo
        paste.isHidden = pad.way != .photo
        inks.isHidden = pad.way == .photo
        problem.stringValue = ""
        window?.invalidateCursorRects(for: pad)
        if pad.way == .type { window?.makeFirstResponder(name) }
    }

    @objc func wipe() { pad.clear() }

    @objc func choosePhoto() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let data = try? Data(contentsOf: url) else { problem.stringValue = "Could not read this file."; return }
        read(data)
    }

    @objc func pastePhoto() {
        guard let data = pad.picture(in: clipboard) else { problem.stringValue = "No picture on the clipboard."; return }
        read(data)
    }

    func read(_ data: Data) {
        pad.photo = cutOut(data)
        problem.stringValue = pad.photo == nil ? "Found no signature here." : ""
        pad.words = pad.words
    }
}

extension Reader {
    // With saved signatures, the button offers those first.
    @objc func sign() {
        view.finishEditing()
        let saved = (try? SignatureStore.load()) ?? []
        guard !saved.isEmpty, let button = buttons[#selector(sign)] else { newSignature(); return }
        let place = button.isHidden || button.superview?.isHidden == true ? nil : button
        signatureMenu(saved).popUp(positioning: nil, at: place == nil ? NSPoint(x: view.bounds.midX - 100, y: view.bounds.maxY - 20) : NSPoint(x: 0, y: 50),
                                   in: place ?? view)
    }

    func signatureMenu(_ saved: [Signature]) -> NSMenu {
        let menu = NSMenu(), remove = NSMenu()
        for (i, signature) in saved.enumerated() {
            for (list, action) in [(menu, #selector(useSaved)), (remove, #selector(removeSaved))] {
                add(list, "Signature \(i + 1)", action)
                list.items.last!.tag = i
                list.items.last!.image = signature.thumbnail
                list.items.last!.attributedTitle = NSAttributedString(string: "")
                list.items.last!.setAccessibilityLabel("Signature \(i + 1)")
            }
        }
        menu.addItem(.separator())
        add(menu, "New Signature…", #selector(newSignature))
        menu.addItem(withTitle: "Remove from This Mac", action: nil, keyEquivalent: "").submenu = remove
        return menu
    }

    @objc func useSaved(_ item: NSMenuItem) {
        guard let saved = try? SignatureStore.load(), saved.indices.contains(item.tag) else { return }
        signature = saved[item.tag]
        use(.sign)
    }

    @objc func removeSaved(_ item: NSMenuItem) {
        let alert = NSAlert()
        alert.messageText = "Remove this signature from this Mac?"
        alert.informativeText = "Signatures already placed in PDFs will stay there."
        alert.addButton(withTitle: "Remove").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do {
            var saved = try SignatureStore.load()
            guard saved.indices.contains(item.tag) else { return }
            saved.remove(at: item.tag)
            if saved.isEmpty { try SignatureStore.removeAll() } else { try SignatureStore.save(saved) }
        } catch { NSAlert(error: error).runModal() }
    }

    func signatureAlert(_ sheet: SignatureSheet) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = "New Signature"
        alert.informativeText = "It stays on this Mac. Click the page to place it."
        alert.accessoryView = sheet
        sheet.pad.confirm = alert.addButton(withTitle: "Place Signature")
        sheet.pad.confirm?.isEnabled = sheet.pad.signature != nil
        alert.addButton(withTitle: "Cancel")
        return alert
    }

    @objc func newSignature() {
        let saved = try? SignatureStore.load()
        let sheet = SignatureSheet(canSave: saved != nil && saved!.count < SignatureStore.limit)
        if saved == nil { sheet.remember.title = "Keychain is unavailable, so it cannot be saved" }
        else if saved!.count >= SignatureStore.limit { sheet.remember.title = "\(SignatureStore.limit) signatures are saved. Remove one to save this" }
        let alert = signatureAlert(sheet)
        guard alert.runModal() == .alertFirstButtonReturn, let made = sheet.pad.signature else { return }
        if sheet.remember.state == .on, let saved {
            do { try SignatureStore.save(saved + [made]) }
            catch { warn("Could not save to Keychain. You can still place the signature in this document.") }
        }
        if sheet.pad.way == .draw { colors[.signature] = SignaturePad.inks[sheet.pad.ink] }
        signature = made
        use(.sign)
    }
}

extension Signature {
    var thumbnail: NSImage {
        NSImage(size: NSSize(width: 132, height: 44), flipped: false) { frame in
            NSColor.white.setFill()
            NSBezierPath(roundedRect: frame, xRadius: 5, yRadius: 5).fill()
            let width = min(120, 36 * shape), height = width / shape
            let room = CGRect(x: frame.midX - width / 2, y: frame.midY - height / 2, width: width, height: height)
            if let picture {
                NSGraphicsContext.current?.imageInterpolation = .high
                NSGraphicsContext.current?.cgContext.draw(picture, in: room)
            }
            SignaturePad.inks[0].setStroke()
            for stroke in strokes where stroke.count > 1 {
                let path = NSBezierPath()
                path.lineWidth = 1.2
                for (i, point) in stroke.enumerated() {
                    let p = CGPoint(x: room.minX + point.x * room.width, y: room.minY + point.y * room.height)
                    if i == 0 { path.move(to: p) } else { path.line(to: p) }
                }
                path.stroke()
            }
            return true
        }
    }
}
