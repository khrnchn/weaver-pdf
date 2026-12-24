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

    func restoreFields(_ values: [FormValue]) -> Bool {
        let fields = formWidgets
        guard values.count == fields.count else { return false }
        for (value, field) in zip(values, fields) where !value.restore(field) { return false }
        return formValues == values
    }
}

extension Reader {
    // PDFKit edits native widgets on the displayed copy, outside Weaver's markup history.
    // Flush focus and collect only changed pages at document boundaries.
    func captureForms() {
        guard let source, let document = view.document, document.pageCount == plan.pages.count else { return }
        if let input = window.firstResponder as? NSView, input.isDescendant(of: view), input !== view {
            window.makeFirstResponder(view)
        }
        var changed = false
        for row in plan.pages.indices {
            guard let page = document.page(at: row) else { continue }
            let fields = page.formValues
            guard !fields.isEmpty else { continue }
            let id = plan.pages[row] / 4
            let previous = plan.forms[id] ?? plan.sourcePage(row, in: source)?.formValues
            if previous != fields {
                plan.forms[id] = fields
                changed = true
            }
        }
        if changed {
            plan.revision = UUID()
            window.isDocumentEdited = true
        }
    }
}
