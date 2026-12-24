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
            text = widget.widgetStringValue ?? ""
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
    var fieldStops: [PDFAnnotation] { formWidgets.filter { !$0.isReadOnly && $0.shouldDisplay } }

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
    // Buttons sharing a name count as one field, so any chosen one is enough.
    var missingFields: [String] {
        let widgets = (0..<pageCount).flatMap { page(at: $0)?.formWidgets ?? [] }
        let filled = Set(widgets.filter(\.isFilledField).map { $0.fieldName ?? "" })
        var missing = [String]()
        for widget in widgets where widget.isRequiredField {
            let name = widget.fieldName ?? ""
            if !filled.contains(name), !missing.contains(name) { missing.append(name) }
        }
        return missing
    }

    // PDFKit writes a changed checkbox or radio button as off, with a string where a name belongs and only one
    // of its two drawings. Its own reader forgives that and others do not, so write those entries again.
    // `originals` holds the untouched page behind each page, which still has both drawings.
    func exportData(_ options: [PDFDocumentWriteOption: Any] = [:], originals: [PDFPage] = []) -> Data? {
        guard let data = dataRepresentation(options: options) else { return nil }
        let widgets = (0..<pageCount).map { page(at: $0)!.formWidgets }
        // Text boxes need a rewrite too: PDFKit leaves out the length of the fonts they embed.
        let drawsText = (0..<pageCount).contains { page(at: $0)!.annotations.contains { $0.type == "FreeText" } }
        guard drawsText || widgets.contains(where: { !$0.isEmpty }), var file = try? PageFile(data) else { return data }
        file.joinFieldsToPages()
        // PDFKit writes a text box's font and color as an escaped name. The format asks for a string.
        for (number, object) in file.objects {
            guard var node = object.head.dict, let look = node["DA"]?.name else { continue }
            node["DA"] = .string(Array(("/" + look.replacingOccurrences(of: "#20", with: " ")).utf8))
            file.objects[number]!.head = .dict(node)
        }
        for (row, number) in file.pages().enumerated() where widgets.indices.contains(row) {
            var untouched: PageFile?
            for button in widgets[row] where button.widgetFieldType == .button {
                guard let entry = file.button(at: button.bounds, page: number), var node = file.objects[entry]?.head.dict else { continue }
                let on = button.buttonWidgetState == .onState
                let state = PDFNode.name(on ? button.buttonWidgetStateString : "Off")
                let normal = file.resolve(node["AP"])?.dict?["N"]
                if let drawing = normal?.ref, file.objects[drawing]?.stream != nil {
                    if untouched == nil, originals.indices.contains(row) {
                        _ = originals[row].annotations.count
                        let single = PDFDocument()
                        if let copy = originals[row].copy() as? PDFPage { single.insert(copy, at: 0) }
                        untouched = single.dataRepresentation().flatMap { try? PageFile($0) }
                    }
                    var looks = [String: PDFNode]()
                    if let untouched, let twin = untouched.button(at: button.bounds, page: untouched.page) {
                        let drawings = untouched.resolve(untouched.resolve(untouched.objects[twin]?.head.dict?["AP"])?.dict?["N"])?.dict
                        looks = (drawings ?? [:]).compactMapValues { $0.ref.map { .ref(file.add($0, from: untouched)) } }
                    }
                    looks[state.name!] = normal
                    node["AP"] = .dict(["N": .dict(looks)])
                }
                node["AS"] = state
                node["V"] = nil
                // A group keeps its value on the shared parent. Otherwise each button repeats the group's value.
                let group = widgets[row].filter { $0.widgetFieldType == .button && $0.fieldName == button.fieldName }
                let value = PDFNode.name(group.first { $0.buttonWidgetState == .onState }?.buttonWidgetStateString ?? "Off")
                if let parent = node["Parent"]?.ref, var field = file.objects[parent]?.head.dict, node["T"] == nil {
                    field["V"] = value
                    file.objects[parent]!.head = .dict(field)
                } else { node["V"] = value }
                file.objects[entry]!.head = .dict(node)
            }
        }
        return file.data()
    }
}

extension PageFile {
    // For copied pages PDFKit lists duplicates of the widgets in the field tree, puts group flags on the buttons
    // and asks readers to redraw everything. Point the tree at the widgets on the page instead.
    mutating func joinFieldsToPages() {
        guard let formNode = objects[root]?.head.dict?["AcroForm"], var form = resolve(formNode)?.dict else { return }
        var shown = pages().flatMap { resolve(objects[$0]?.head.dict?["Annots"])?.array?.compactMap(\.ref) ?? [] }
            .filter { objects[$0]?.head.dict?["Subtype"]?.name == "Widget" }
        let onPage = Set(shown)
        func own(_ number: Int) -> Int {
            guard !onPage.contains(number), let copy = objects[number]?.head.dict, let rect = copy["Rect"]?.source else { return number }
            guard let i = shown.firstIndex(where: { candidate in
                let node = objects[candidate]?.head.dict
                return node?["Rect"]?.source == rect && node?["T"]?.source == copy["T"]?.source && node?["Parent"]?.ref == copy["Parent"]?.ref
            }) else { return number }
            return shown.remove(at: i)
        }
        let fields = (resolve(form["Fields"])?.array?.compactMap(\.ref) ?? []).map { field -> Int in
            guard var node = objects[field]?.head.dict, let kids = resolve(node["Kids"])?.array?.compactMap(\.ref) else { return own(field) }
            let mine = kids.map(own)
            node["Kids"] = .array(mine.map { .ref($0) })
            if node["Ff"] == nil, let flags = mine.compactMap({ objects[$0]?.head.dict?["Ff"] }).first { node["Ff"] = flags }
            objects[field]!.head = .dict(node)
            return field
        }
        form["Fields"] = .array(fields.map { .ref($0) })
        // The drawings PDFKit saved are current. Only a filled field without one still needs redrawing.
        if onPage.allSatisfy({ objects[$0]?.head.dict?["AP"] != nil || objects[$0]?.head.dict?["V"] == nil }) { form["NeedAppearances"] = nil }
        if let number = formNode.ref { objects[number]!.head = .dict(form) }
        else {
            var catalog = objects[root]!.head.dict!
            catalog["AcroForm"] = .dict(form)
            objects[root]!.head = .dict(catalog)
        }
    }

    func button(at bounds: CGRect, page: Int) -> Int? {
        let entries = resolve(objects[page]?.head.dict?["Annots"])?.array?.compactMap(\.ref) ?? []
        return entries.first { entry in
            guard let node = objects[entry]?.head.dict, (node["FT"] ?? resolve(node["Parent"])?.dict?["FT"])?.name == "Btn",
                  let rect = resolve(node["Rect"])?.array?.compactMap(\.number), rect.count == 4 else { return false }
            return abs(min(rect[0], rect[2]) - bounds.minX) < 0.5 && abs(min(rect[1], rect[3]) - bounds.minY) < 0.5
        }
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
