import PDFKit

// Ordinals are scoped to the source page. Two combined files can use the same field name.
struct FormValue: Equatable {
    let name: String?
    let type: PDFAnnotationWidgetSubtype
    let text: String
    let checked: Bool?

    init(_ widget: PDFAnnotation) {
        name = widget.fieldName
        type = widget.widgetFieldType
        if type == .button {
            checked = widget.buttonWidgetState == .onState
            text = ""
        } else {
            checked = nil
            // A field shows the whole value of a longer one with the same name, but can only store what fits its limit.
            let value = widget.widgetStringValue ?? "", limit = type == .text ? widget.maximumLength : 0
            text = limit > 0 ? String(value.prefix(limit)) : value
        }
    }

    func restore(_ widget: PDFAnnotation) -> Bool {
        guard widget.fieldName == name, widget.widgetFieldType == type else { return false }
        if self == FormValue(widget) { return true }
        if let checked { widget.buttonWidgetState = checked ? .onState : .offState }
        else { widget.widgetStringValue = text }
        return self == FormValue(widget)
    }
}

extension PDFPage {
    var formWidgets: [PDFAnnotation] {
        annotations.filter {
            $0.type == "Widget" && ($0.widgetFieldType == .text || $0.widgetFieldType == .choice ||
                ($0.widgetFieldType == .button && $0.widgetControlType != .pushButtonControl))
        }
    }

    var formValues: [FormValue] { formWidgets.map(FormValue.init) }

    // Fields a person can change, in the order the file lists them.
    var fieldStops: [PDFAnnotation] {
        let stops = formWidgets.filter { !$0.isReadOnly && $0.shouldDisplay }
        let buttons = stops.filter { $0.widgetFieldType == .button }, cells = buttons.map { core_Cell($0.bounds) }
        var hidden = [UInt8](repeating: 0, count: cells.count)
        weaver_covered(cells, cells.count, &hidden, hidden.count)
        guard blood_last_trap_code() == 0, hidden.contains(1) else { return stops }
        return stops.filter { stop in !zip(buttons, hidden).contains { $0 === stop && $1 == 1 } }
    }

    func restoreFields(_ values: [FormValue]) -> Bool {
        let fields = formWidgets
        guard values.count == fields.count else { return false }
        for (value, field) in zip(values, fields) where !value.restore(field) { return false }
        return formValues == values
    }
}

extension PDFAnnotation {
    // The second bit of the field flags. PDFKit has no property for it.
    var isRequiredField: Bool { ((value(forAnnotationKey: PDFAnnotationKey(rawValue: "/Ff")) as? Int) ?? 0) & 2 != 0 }
    var isFilledField: Bool {
        widgetFieldType == .button ? buttonWidgetState == .onState
            : widgetStringValue?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
    }
}

extension PDFDocument {
    var missingFields: [String] {
        let widgets = (0..<pageCount).flatMap { page(at: $0)?.formWidgets ?? [] }
        let (fields, text) = described(widgets.map { (0, $0) })
        var rows = [UInt64](repeating: 0, count: fields.count)
        let count = weaver_missing(fields, fields.count, text, text.count, &rows, rows.count)
        guard blood_last_trap_code() == 0 else { return [] }
        return rows.prefix(Int(count)).map { widgets[Int($0)].fieldName ?? "" }
    }

    // `originals` holds the untouched page behind each page. Cross-marks become part of the page unless `editable`.
    func exportData(shrink: [String] = [], originals: [PDFPage] = [], editable: Bool = false) -> Data? {
        // Until its page is redrawn, a redaction only covers. Never let one out like that.
        guard redactedPages.isEmpty else { return nil }
        let pages = (0..<pageCount).map { page(at: $0)! }
        let widgets = pages.enumerated().flatMap { row, page in page.formWidgets.map { (row, $0) } }
        // Fields with one name share a value on screen, but PDFKit saves the ones not typed in with an older value
        // and drawing. Setting the value again renews both. The field with the most room goes last, so it is not cut short.
        for (_, shared) in Dictionary(grouping: widgets.map(\.1).filter { $0.widgetFieldType != .button }, by: \.fieldName) where shared.count > 1 {
            let room = shared.map { ($0, $0.widgetStringValue, $0.maximumLength > 0 ? $0.maximumLength : Int.max) }.sorted { $0.2 < $1.2 }
            for (widget, value, _) in room where value != nil { widget.widgetStringValue = value }
        }
        // Saving unchecks the chosen button of some groups, unless it was set by hand.
        for (_, widget) in widgets where widget.widgetControlType == .radioButtonControl && widget.buttonWidgetState == .onState { widget.buttonWidgetState = .onState }
        guard var data = dataRepresentation() else { return nil }
        if let made = self as? CopiedDocument { data = made.carried(data) }
        let crossed = pages.map { $0.annotations.filter(\.isPalang).count }.reduce(0, +)
        if crossed > 0, !editable {
            if isEncrypted {
                // A file that opens without a password can still be encrypted. A document made of copied pages is not.
                // Copied annotations lose the entries Weaver adds, so make the marks again.
                guard let same = PDFDocument(data: data) else { return nil }
                var plan = Plan(count: pageCount)
                plan.marks = same.takePalangs()
                guard let plain = plan.render(same)?.dataRepresentation() else { return nil }
                data = plain
            }
            guard let burned = burnPalangs(data, count: crossed) else { return nil }
            data = burned
        }
        if !shrink.isEmpty {
            guard let smaller = shrunk(data, shrink) else { return nil }
            data = smaller
        }
        // Drawn text needs a rewrite too: PDFKit leaves out the length of the fonts it embeds.
        guard !widgets.isEmpty || crossed > 0 || pages.contains(where: { $0.annotations.contains { $0.type == "FreeText" } }) else { return data }
        let (fields, text) = described(widgets.filter { $0.1.widgetFieldType == .button })
        // PDFKit saves the label of a choice where the format wants its code.
        var choices = [core_Choice]()
        for (row, widget) in widgets where widget.widgetFieldType == .choice {
            guard let labels = widget.choices, let codes = widget.values, labels.count == codes.count, let value = widget.widgetStringValue,
                  let option = labels.firstIndex(of: value) else { continue }
            let corner = widget.page?.bounds(for: .mediaBox).origin ?? .zero
            choices.append(core_Choice(page: UInt64(row), x: widget.bounds.minX - corner.x, y: widget.bounds.minY - corner.y, option: UInt64(option)))
        }
        var singles = [UInt8](), sizes = [UInt64](repeating: 0, count: pageCount)
        for gathered in [false, true] {
            var state: UInt32 = 0, count: UInt64 = 0
            let result = data.withUnsafeBytes {
                weaver_fill($0.bindMemory(to: UInt8.self).baseAddress, $0.count, fields, fields.count, text, text.count, choices, choices.count,
                            singles, singles.count, &sizes, sizes.count, gathered, &state, &count)
            }
            guard blood_last_trap_code() == 0 else { return nil }
            if state == 2 { return data }
            if state == 0 { return result.map { Data(bytesNoCopy: $0, count: Int(count), deallocator: .free) } }
            for row in sizes.indices where sizes[row] > 0 {
                sizes[row] = 0
                guard originals.indices.contains(row) else { continue }
                _ = originals[row].annotations.count
                let single = PDFDocument()
                if let copy = originals[row].copy() as? PDFPage { single.insert(copy, at: 0) }
                guard let bytes = single.dataRepresentation() else { continue }
                sizes[row] = UInt64(bytes.count)
                singles += bytes
            }
        }
        return nil
    }

    // Rows and widgets as Blood reads them, with every name and state in one text.
    private func described(_ widgets: [(Int, PDFAnnotation)]) -> ([core_Field], [UInt8]) {
        var fields = [core_Field](), text = [UInt8]()
        for (row, widget) in widgets {
            // Blood compares bytes, so give letters with accents one form.
            let name = widget.fieldName?.precomposedStringWithCanonicalMapping.utf8
            let state = widget.widgetFieldType == .button ? widget.buttonWidgetStateString : ""
            text += Array(name ?? "".utf8) + state.utf8
            // Saving a copied page moves its corner to zero, so measure from there.
            let corner = widget.page?.bounds(for: .mediaBox).origin ?? .zero
            fields.append(core_Field(page: UInt64(row), x: widget.bounds.minX - corner.x, y: widget.bounds.minY - corner.y, name: name.map { Int64($0.count) } ?? -1,
                                     state: UInt64(state.utf8.count), filled: widget.isFilledField, required: widget.isRequiredField))
        }
        return (fields, text)
    }
}

extension Reader {
    var missingFields: [String] { view.document?.missingFields ?? [] }

    @objc func fieldTyped(_ note: Notification) {
        guard let text = note.object as? NSView, text !== view.field, let pages = view.documentView, text.isDescendant(of: pages),
              let page = view.page(for: view.convert(NSPoint(x: text.bounds.midX, y: text.bounds.midY), from: text), nearest: true),
              let row = view.document?.index(for: page) else { return }
        // PDFKit stores only what fits the field's limit but keeps showing the rest.
        let middle = view.convert(view.convert(NSPoint(x: text.bounds.midX, y: text.bounds.midY), from: text), to: page)
        if let typing = text as? NSTextView, !typing.hasMarkedText(),
           let limit = page.annotations.first(where: { $0.widgetFieldType == .text && $0.bounds.contains(middle) })?.maximumLength,
           limit > 0, typing.string.count > limit {
            typing.string = String(typing.string.prefix(limit))
            NSSound.beep()
        }
        captureForms(row: row)
        view.overlay.needsDisplay = true
    }

    // PDFKit edits native widgets on the displayed copy, outside Weaver's markup history.
    // Flush focus and collect only changed pages at document boundaries.
    // With a row, look at that page only and leave the field being typed in alone.
    func captureForms(row: Int? = nil) {
        guard let source, let document = view.document, document.pageCount == plan.pages.count else { return }
        if row == nil, let input = window.firstResponder as? NSView, input.isDescendant(of: view), input !== view {
            window.makeFirstResponder(view)
        }
        var changed = false
        for row in row.map({ $0..<($0 + 1) }) ?? plan.pages.indices {
            guard let page = document.page(at: row) else { continue }
            let fields = page.formValues
            guard !fields.isEmpty else { continue }
            let id = plan.pages[row] / 4
            let previous = plan.forms[id] ?? plan.sourcePage(row, in: source)?.formValues
            if previous != fields {
                plan.forms[id] = fields
                staleThumbnails.insert(row)
                changed = true
            }
        }
        if changed {
            // Typing changes the page with every key, so wait for a pause.
            NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(redrawThumbnails), object: nil)
            perform(#selector(redrawThumbnails), with: nil, afterDelay: 0.3, inModes: [.common])
            plan.revision = UUID()
            window.isDocumentEdited = true
        }
    }

    @objc func redrawThumbnails() {
        rail.redraw(staleThumbnails.intersection(IndexSet(integersIn: 0..<rail.table.numberOfRows)))
        staleThumbnails.removeAll()
    }
}
