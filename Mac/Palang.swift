import PDFKit

final class PurposeField: NSComboBox {
    // AppKit selects everything in a field that gets the keyboard. Select only the dots, ready to type over.
    override func becomeFirstResponder() -> Bool {
        let result = super.becomeFirstResponder(), dots = (stringValue as NSString).range(of: "...")
        if dots.length > 0 { currentEditor()?.selectedRange = dots }
        return result
    }
}

// The purpose of a copy, and whether to add today's date to it.
final class PurposeSheet: NSView, NSComboBoxDelegate {
    static let common = ["PDRM", "JPJ", "KWSP", "Bank"].map { "Untuk Kegunaan \($0) Sahaja" } + ["Untuk Permohonan Kerja Sahaja"]
    let purpose = PurposeField(frame: NSRect(x: 0, y: 30, width: 320, height: 26))
    let dated = NSButton(checkboxWithTitle: "Add today’s date", target: nil, action: nil)
    weak var confirm: NSButton?
    var onChange: (() -> Void)?

    init(_ text: String, dated on: Bool?) {
        super.init(frame: NSRect(x: 0, y: 0, width: 320, height: on == nil ? 28 : 58))
        if on == nil { purpose.frame.origin.y = 0 }
        purpose.addItems(withObjectValues: Self.common)
        purpose.stringValue = text
        purpose.delegate = self
        purpose.setAccessibilityLabel("Purpose")
        dated.frame = NSRect(x: 0, y: 2, width: 320, height: 20)
        dated.state = on == true ? .on : .off
        dated.isHidden = on == nil
        addSubview(purpose)
        addSubview(dated)
    }
    required init?(coder: NSCoder) { fatalError() }

    var words: String { purpose.stringValue.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
    // The dots stand for a name still to be typed.
    var ready: Bool { !words.isEmpty && !words.contains("...") && !words.contains("…") }
    func check() {
        confirm?.isEnabled = ready
        onChange?()
    }

    func controlTextDidChange(_ note: Notification) { check() }
    func comboBoxSelectionDidChange(_ note: Notification) {
        // The box still has its old text here.
        if let chosen = purpose.objectValueOfSelectedItem as? String { purpose.stringValue = chosen }
        check()
    }
}

extension Reader {
    @objc func palangTool() {
        view.finishEditing()
        let sheet = savedPurpose()
        guard purposeAlert(sheet, "Continue").runModal() == .alertFirstButtonReturn else { return }
        purpose = keep(sheet)
        use(.palang)
    }

    // Tests must not read or change what the person running them used last.
    private var purposeStore: UserDefaults? { arguments.first == "--ui-test" ? nil : .standard }

    func savedPurpose() -> PurposeSheet {
        PurposeSheet(purposeStore?.string(forKey: "PalangPurpose") ?? "Untuk Kegunaan ... Sahaja", dated: purposeStore?.object(forKey: "PalangDated") as? Bool ?? true)
    }

    // Remember what was typed for the next time, and return the words to write.
    func keep(_ sheet: PurposeSheet) -> String {
        purposeStore?.set(sheet.words, forKey: "PalangPurpose")
        purposeStore?.set(sheet.dated.state == .on, forKey: "PalangDated")
        return sheet.words + (sheet.dated.state == .on ? ", " + today(boxes: 0) : "")
    }

    func editPalang(_ pick: Pick, _ mark: Markup) {
        let sheet = PurposeSheet(mark.text, dated: nil)
        guard purposeAlert(sheet, "Change").runModal() == .alertFirstButtonReturn else { return }
        var mark = mark
        mark.text = sheet.words
        replace(pick, with: mark)
    }

    func purposeAlert(_ sheet: PurposeSheet, _ button: String) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = "What is this copy for?"
        alert.informativeText = "Weaver writes it between two lines across the copy. When you export, the lines and words become part of the page."
        alert.accessoryView = sheet
        sheet.confirm = alert.addButton(withTitle: button)
        alert.addButton(withTitle: "Cancel")
        sheet.check()
        alert.window.initialFirstResponder = sheet.purpose
        return alert
    }
}

extension Markup {
    var palang: (shape: core_Palang, rows: [String])? {
        let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        let look = [NSAttributedString.Key.font: NSFont(name: font, size: 100) ?? .boldSystemFont(ofSize: 100)]
        let widths = words.map { Double(($0 as NSString).size(withAttributes: look).width) / 100 }
        let size = turn % 180 == 0 ? rect.size : CGSize(width: rect.height, height: rect.width)
        let shape = weaver_palang(size.width, size.height, self.size, widths, widths.count, (" " as NSString).size(withAttributes: look).width / 100)
        guard blood_last_trap_code() == 0 else { return nil }
        let split = Int(shape.split)
        return (shape, (split == 0 ? [words] : [Array(words[..<split]), Array(words[split...])]).map { $0.joined(separator: " ") })
    }

    // Draw around the middle of the mark, in a context turned so the page reads upright.
    func drawPalang(in context: CGContext) {
        guard let (shape, rows) = palang else { return }
        context.setStrokeColor(color.cgColor)
        context.setLineWidth(size)
        context.setLineCap(.butt)
        context.strokeLineSegments(between: [CGPoint(x: shape.x, y: shape.y), CGPoint(x: shape.to_x, y: shape.to_y),
                                             CGPoint(x: -shape.x, y: -shape.y), CGPoint(x: -shape.to_x, y: -shape.to_y)])
        context.rotate(by: shape.angle)
        let font = NSFont(name: font, size: shape.size) ?? .boldSystemFont(ofSize: shape.size)
        context.textMatrix = .identity
        for (i, row) in rows.enumerated() {
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: row, attributes: [.font: font, .foregroundColor: color]))
            context.textPosition = CGPoint(x: -CTLineGetTypographicBounds(line, nil, nil, nil) / 2,
                                           y: (CGFloat(rows.count - 1) / 2 - CGFloat(i)) * shape.row - font.capHeight / 2)
            CTLineDraw(line, context)
        }
    }

    // On or between the lines. The rest of the area leaves clicks to the page beneath.
    func palangHolds(_ point: CGPoint, slack: CGFloat) -> Bool {
        guard let shape = palang?.shape else { return true }
        let angle = shape.angle + Double(turn) * .pi / 180
        return abs((point.y - rect.midY) * cos(angle) - (point.x - rect.midX) * sin(angle)) <= shape.gap / 2 + slack
    }
}

extension PDFAnnotationKey {
    // weaver_burn finds the annotation by the first of these. The others let a recovery copy open as the same mark.
    static let palang = PDFAnnotationKey(rawValue: "/WeaverPalang")
    static let palangTurn = PDFAnnotationKey(rawValue: "/WeaverTurn")
    static let palangLine = PDFAnnotationKey(rawValue: "/WeaverLine")
}

extension PDFAnnotation {
    var isPalang: Bool { value(forAnnotationKey: .palang) != nil }
}

extension PDFDocument {
    // Take cross-marks out of a recovery copy, so they can be edited again.
    func takePalangs() -> [UInt64: [Markup]] {
        var marks = [UInt64: [Markup]]()
        for row in 0..<pageCount {
            let page = page(at: row)!
            for item in page.annotations {
                guard let text = item.value(forAnnotationKey: .palang) as? String else { continue }
                let mark = Markup(kind: .palang, rect: item.bounds, color: item.color, size: item.value(forAnnotationKey: .palangLine) as? CGFloat ?? 2,
                                  text: text, font: Markup.palangFont, turn: item.value(forAnnotationKey: .palangTurn) as? Int ?? 0)
                marks[UInt64(row), default: []].append(mark)
                page.removeAnnotation(item)
            }
        }
        return marks
    }
}

func burnPalangs(_ data: Data, count: Int) -> Data? {
    var size: UInt64 = 0
    let bytes = data.withUnsafeBytes { weaver_burn($0.bindMemory(to: UInt8.self).baseAddress, $0.count, UInt64(count), &size) }
    guard blood_last_trap_code() == 0, let bytes else { return nil }
    return Data(bytesNoCopy: bytes, count: Int(size), deallocator: .free)
}
