import PDFKit
import UniformTypeIdentifiers
import Vision

// A photo of one side of a card, with a handle on each corner of the card.
final class CardWell: NSView {
    let side: String
    var onChange: (() -> Void)?
    var onChoose: (() -> Void)?
    private(set) var photo: CGContext?
    private var picture: CGImage?
    // Pairs of x and y in pixels from the top left, clockwise from the card's own top left.
    private(set) var corners = [Double]()
    private var held: Int?

    init(_ side: String, frame: NSRect) {
        self.side = side
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL, .png, .tiff])
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        describe()
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    private func describe() {
        setAccessibilityLabel("\(side), \(photo == nil ? "no photo yet" : "photo added")")
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
        onChange?()
    }

    func read(_ data: Data) -> Bool {
        guard let image = readPicture(data, longest: 3200)?.image,
              let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
              let pixels = context.data?.assumingMemoryBound(to: UInt8.self) else { return false }
        let area = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.setFillColor(.white)
        context.fill(area)
        context.draw(image, in: area)
        var found = [Double](repeating: 0, count: 8)
        let status = weaver_find_card(pixels, context.bytesPerRow * context.height, UInt64(context.bytesPerRow), UInt64(context.width), UInt64(context.height), &found, 8)
        guard blood_last_trap_code() == 0, status >= 0 else { return false }
        if status == 0 {
            // A white card on a white table has hardly any edge. Vision looks for lines and can still see it.
            let ask = VNDetectRectanglesRequest()
            ask.minimumAspectRatio = 0.5
            ask.maximumAspectRatio = 0.8
            ask.quadratureTolerance = 25
            try? VNImageRequestHandler(cgImage: image).perform([ask])
            if let card = ask.results?.first {
                found = [card.topLeft, card.topRight, card.bottomRight, card.bottomLeft].flatMap { [$0.x * area.width, (1 - $0.y) * area.height] }
            }
        }
        photo = context
        picture = context.makeImage()
        corners = found
        describe()
        return true
    }

    func clear() {
        photo = nil
        picture = nil
        corners = []
        describe()
    }

    @objc func turn() {
        guard !corners.isEmpty else { return }
        // A card is wider than it is tall, so one lying the right way can only be upside down.
        let level = hypot(corners[2] - corners[0], corners[3] - corners[1]) > hypot(corners[4] - corners[2], corners[5] - corners[3])
        let step = level ? 4 : 2
        corners = Array(corners[step...] + corners[..<step])
        describe()
    }

    // The card as seen from straight above, at 400 dots per inch, or nil while the corners cross.
    var card: CGImage? {
        guard let photo, let pixels = photo.data?.assumingMemoryBound(to: UInt8.self),
              let flat = CGContext(data: nil, width: 1348, height: 850, bitsPerComponent: 8, bytesPerRow: 1348 * 4, space: photo.colorSpace!,
                                   bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue), let out = flat.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let status = weaver_flatten(pixels, photo.bytesPerRow * photo.height, UInt64(photo.bytesPerRow), UInt64(photo.width), UInt64(photo.height), corners, 8,
                                    out, 1348 * 850 * 4, 1348, 850)
        guard blood_last_trap_code() == 0, status == 0, let image = flat.makeImage() else { return nil }
        // A PDF keeps a JPEG as it is, and any other picture at its full size.
        guard let jpeg = NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.9]),
              let provider = CGDataProvider(data: jpeg as CFData) else { return image }
        return CGImage(jpegDataProviderSource: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    private var room: CGRect {
        guard let photo else { return .zero }
        let space = bounds.insetBy(dx: 10, dy: 10), scale = min(space.width / CGFloat(photo.width), space.height / CGFloat(photo.height))
        let size = CGSize(width: CGFloat(photo.width) * scale, height: CGFloat(photo.height) * scale)
        return CGRect(x: space.midX - size.width / 2, y: space.midY - size.height / 2, width: size.width, height: size.height)
    }

    private var handles: [CGPoint] {
        guard let photo else { return [] }
        let room = room, scale = room.width / CGFloat(photo.width)
        return stride(from: 0, to: corners.count, by: 2).map { CGPoint(x: room.minX + corners[$0] * scale, y: room.minY + corners[$0 + 1] * scale) }
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        guard photo != nil else { onChoose?(); return }
        held = handles.indices.min { hypot(handles[$0].x - p.x, handles[$0].y - p.y) < hypot(handles[$1].x - p.x, handles[$1].y - p.y) }
        if let near = held, hypot(handles[near].x - p.x, handles[near].y - p.y) > 24 { held = nil }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let held, let photo else { return }
        let p = convert(event.locationInWindow, from: nil), scale = room.width / CGFloat(photo.width)
        corners[held * 2] = min(Double(photo.width), max(0, (p.x - room.minX) / scale))
        corners[held * 2 + 1] = min(Double(photo.height), max(0, (p.y - room.minY) / scale))
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard held != nil else { return }
        held = nil
        describe()
    }

    override func resetCursorRects() {
        if photo == nil { addCursorRect(bounds, cursor: .pointingHand) }
        for p in handles { addCursorRect(CGRect(x: p.x - 12, y: p.y - 12, width: 24, height: 24), cursor: .crosshair) }
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { dropped(sender.draggingPasteboard) != nil ? .copy : [] }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool { dropped(sender.draggingPasteboard).map(read) ?? false }
    private func dropped(_ board: NSPasteboard) -> Data? {
        if let url = NSURL(from: board) as URL?, url.isFileURL {
            return UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true ? try? Data(contentsOf: url) : nil
        }
        return board.data(forType: .png) ?? board.data(forType: .tiff)
    }

    override func draw(_ dirtyRect: NSRect) {
        let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 8, yRadius: 8)
        NSColor.controlBackgroundColor.setFill()
        shape.fill()
        NSColor.separatorColor.setStroke()
        shape.stroke()
        guard let picture, let context = NSGraphicsContext.current?.cgContext else {
            let style = NSMutableParagraphStyle()
            style.alignment = .center
            let look: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: style]
            ("Click to choose a photo,\nor drop one here" as NSString).draw(in: CGRect(x: 0, y: bounds.midY - 16, width: bounds.width, height: 36), withAttributes: look)
            return
        }
        context.saveGState()
        context.translateBy(x: 0, y: room.maxY + room.minY)
        context.scaleBy(x: 1, y: -1)
        context.interpolationQuality = .high
        context.draw(picture, in: room)
        context.restoreGState()
        let outline = NSBezierPath(), points = handles
        outline.move(to: points[0])
        for p in points[1...] { outline.line(to: p) }
        outline.close()
        // Darken what will be left out.
        let around = NSBezierPath(rect: room)
        around.append(outline)
        around.windingRule = .evenOdd
        NSColor.black.withAlphaComponent(0.45).setFill()
        around.fill()
        NSColor.controlAccentColor.setStroke()
        outline.lineWidth = 2
        outline.stroke()
        for (i, p) in points.enumerated() {
            let dot = NSBezierPath(ovalIn: CGRect(x: p.x - 5.5, y: p.y - 5.5, width: 11, height: 11))
            // The filled one is the card's top left.
            (i == 0 ? NSColor.controlAccentColor : .white).setFill()
            dot.fill()
            dot.lineWidth = 2
            dot.stroke()
        }
    }
}

final class CardSheet: NSView {
    let wells = [CardWell("Front", frame: NSRect(x: 0, y: 122, width: 290, height: 196)), CardWell("Back", frame: NSRect(x: 306, y: 122, width: 290, height: 196))]
    let crossed = NSButton(checkboxWithTitle: "Palang, with the purpose:", target: nil, action: nil)
    let purpose: PurposeSheet
    let problem = NSTextField(labelWithString: "")
    weak var confirm: NSButton?

    init(_ purpose: PurposeSheet) {
        self.purpose = purpose
        super.init(frame: NSRect(x: 0, y: 0, width: 596, height: 344))
        for (i, well) in wells.enumerated() {
            let title = NSTextField(labelWithString: i == 0 ? "Front" : "Back (optional)")
            title.font = .systemFont(ofSize: 12, weight: .medium)
            title.frame = NSRect(x: well.frame.minX, y: 324, width: 200, height: 18)
            addSubview(title)
            addSubview(well)
            well.onChange = { [weak self] in self?.check() }
            well.onChoose = { [weak self] in self?.choose(i) }
            for (k, (name, action)) in [("Choose…", #selector(pick)), ("Turn", #selector(turn)), ("Remove", #selector(remove))].enumerated() {
                let button = NSButton(title: name, target: self, action: action)
                button.controlSize = .small
                button.tag = i
                button.setAccessibilityLabel("\(name) \(well.side)")
                button.frame = NSRect(x: well.frame.minX + CGFloat(k) * 76, y: 92, width: 72, height: 24)
                addSubview(button)
            }
        }
        crossed.state = .on
        crossed.target = self
        crossed.action = #selector(check)
        crossed.frame = NSRect(x: 0, y: 34, width: 190, height: 20)
        purpose.setFrameOrigin(NSPoint(x: 196, y: 0))
        purpose.onChange = { [weak self] in self?.check() }
        problem.textColor = .systemRed
        problem.font = .systemFont(ofSize: 11)
        problem.frame = NSRect(x: 0, y: 66, width: 596, height: 16)
        for item in [crossed, purpose, problem] { addSubview(item) }
        check()
    }
    required init?(coder: NSCoder) { fatalError() }

    @objc func check() {
        for button in subviews.compactMap({ $0 as? NSButton }) where [#selector(turn), #selector(remove)].contains(button.action) {
            button.isEnabled = wells[button.tag].photo != nil
        }
        purpose.purpose.isEnabled = crossed.state == .on
        purpose.dated.isEnabled = crossed.state == .on
        confirm?.isEnabled = wells[0].photo != nil && (crossed.state == .off || purpose.ready)
    }

    @objc func pick(_ button: NSButton) { choose(button.tag) }
    @objc func turn(_ button: NSButton) { wells[button.tag].turn() }
    @objc func remove(_ button: NSButton) { wells[button.tag].clear() }

    func choose(_ side: Int) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        // Two photos at once are the front and the back.
        panel.allowsMultipleSelection = side == 0
        guard panel.runModal() == .OK else { return }
        problem.stringValue = ""
        for (well, url) in zip(wells[side...], panel.urls) {
            guard let data = try? Data(contentsOf: url), well.read(data) else { problem.stringValue = "Could not read \(url.lastPathComponent) as a photo."; continue }
        }
    }

    // One A4 page with each card at its real size, and where the cards are on it.
    func page() -> (PDFDocument, [CGRect])? {
        let cards = wells.filter { $0.photo != nil }.map(\.card)
        guard !cards.isEmpty, !cards.contains(where: { $0 == nil }) else { return nil }
        var paper = CGRect(x: 0, y: 0, width: 595.28, height: 841.89), places = [core_Cell](repeating: core_Cell(), count: cards.count)
        weaver_cards(core_Cell(paper), &places, places.count)
        let data = NSMutableData()
        guard blood_last_trap_code() == 0, let context = CGDataConsumer(data: data).flatMap({ CGContext(consumer: $0, mediaBox: &paper, nil) }) else { return nil }
        context.beginPDFPage(nil)
        for (card, place) in zip(cards, places) {
            context.saveGState()
            // Leave out the table behind the round corners, and any sliver of it along the sides.
            context.addPath(CGPath(roundedRect: CGRect(place), cornerWidth: 9, cornerHeight: 9, transform: nil))
            context.clip()
            context.draw(card!, in: CGRect(place).insetBy(dx: -1.5, dy: -1.5))
            context.restoreGState()
        }
        context.endPDFPage()
        context.closePDF()
        return PDFDocument(data: data as Data).map { ($0, places.map { CGRect($0) }) }
    }
}

extension Reader {
    func cardAlert(_ sheet: CardSheet) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = "Copy an IC"
        alert.informativeText = "Weaver finds the card in each photo and puts both sides on one A4 page, at their real size. Drag a corner if it is off. The solid dot marks the card’s own top left: press Turn if the card is upside down. Photos stay on this Mac."
        alert.accessoryView = sheet
        sheet.confirm = alert.addButton(withTitle: "Make Copy")
        alert.addButton(withTitle: "Cancel")
        sheet.check()
        return alert
    }

    @objc func copyCard() {
        view.finishEditing()
        let sheet = CardSheet(savedPurpose())
        let alert = cardAlert(sheet)
        while alert.runModal() == .alertFirstButtonReturn {
            if let (page, places) = sheet.page() {
                desk.reader(for: self).showCards(page, places, purpose: sheet.crossed.state == .on ? keep(sheet.purpose) : nil)
                return
            }
            sheet.problem.stringValue = "The corners of a card cross each other. Drag them apart, or press Turn."
        }
    }

    func showCards(_ page: PDFDocument, _ places: [CGRect], purpose: String?) {
        load(page, URL(fileURLWithPath: "IC Copy.pdf"))
        if let purpose {
            self.purpose = purpose
            for place in places {
                var mark = newMark(.palang, rect: place)
                mark.text = purpose
                insert(mark, row: 0, pick: false)
            }
        }
        fit()
        cleanRevision = UUID()
        window.isDocumentEdited = true
    }
}
