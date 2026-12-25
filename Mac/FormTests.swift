import PDFKit

// A hand-written AcroForm: a required name shown twice, a comb ID, a checkbox, a radio group and a dropdown.
func plainForm() -> Data {
    func box(_ color: String, _ extra: String = "") -> String {
        let body = "\(color) RG 1 1 16 16 re S \(extra)"
        return "<</Type/XObject/Subtype/Form/BBox[0 0 18 18]/Length \(body.utf8.count)>>\nstream\n\(body)\nendstream"
    }
    let page = "BT /F1 18 Tf 72 720 Td (Application) Tj /F1 11 Tf 0 -44 Td (Name) Tj 0 -40 Td (ID) Tj 0 -40 Td (Agree) Tj 0 -40 Td (Size) Tj 0 -40 Td (State) Tj 0 -40 Td (Name again) Tj ET"
    let widget = "/Type/Annot/Subtype/Widget/P 5 0 R/F 4"
    let objects = [
        "<</Type/Catalog/Pages 2 0 R/AcroForm<</Fields[7 0 R 10 0 R 11 0 R 14 0 R 17 0 R]/DR<</Font<</Helv 3 0 R>>>>/DA(/Helv 12 Tf 0 g)>>>>",
        "<</Type/Pages/Kids[5 0 R]/Count 1>>",
        "<</Type/Font/Subtype/Type1/BaseFont/Helvetica/Encoding/WinAnsiEncoding>>",
        "<</Length \(page.utf8.count)>>\nstream\n\(page)\nendstream",
        "<</Type/Page/Parent 2 0 R/MediaBox[0 0 612 792]/Resources<</Font<</F1 3 0 R>>>>/Contents 4 0 R/Annots[8 0 R 10 0 R 11 0 R 15 0 R 16 0 R 17 0 R 9 0 R]>>",
        box("0 0 0"),
        "<</FT/Tx/T(Name)/Ff 2/DA(/Helv 12 Tf 0 g)/Kids[8 0 R 9 0 R]>>",
        "<<\(widget)/Parent 7 0 R/Rect[150 668 350 692]>>",
        "<<\(widget)/Parent 7 0 R/Rect[150 468 350 492]>>",
        "<<\(widget)/FT/Tx/T(ID)/Ff 16777216/MaxLen 6/DA(/Helv 12 Tf 0 g)/Rect[150 628 270 652]>>",
        "<<\(widget)/FT/Btn/T(Agree)/V/Off/AS/Off/Rect[150 590 168 608]/AP<</N<</Yes 12 0 R/Off 6 0 R>>>>>>",
        box("0 0 0", "4 4 m 14 14 l 4 14 m 14 4 l S"),
        "null",
        "<</FT/Btn/Ff 49152/T(Size)/V/Off/Kids[15 0 R 16 0 R]>>",
        "<<\(widget)/Parent 14 0 R/AS/Off/Rect[150 550 168 568]/AP<</N<</Small 12 0 R/Off 6 0 R>>>>>>",
        "<<\(widget)/Parent 14 0 R/AS/Off/Rect[200 550 218 568]/AP<</N<</Large 12 0 R/Off 6 0 R>>>>>>",
        "<<\(widget)/FT/Ch/Ff 131072/T(State)/Opt[(Perak)(Johor)(Sabah)]/DA(/Helv 12 Tf 0 g)/Rect[150 508 270 532]>>",
    ]
    var file = "%PDF-1.6\n"
    var offsets = [Int]()
    for (i, object) in objects.enumerated() {
        offsets.append(file.utf8.count)
        file += "\(i + 1) 0 obj\n\(object)\nendobj\n"
    }
    let start = file.utf8.count
    file += "xref\n0 \(objects.count + 1)\n0000000000 65535 f \n" + offsets.map { String(format: "%010d 00000 n \n", $0) }.joined()
    file += "trailer\n<</Size \(objects.count + 1)/Root 1 0 R>>\nstartxref\n\(start)\n%%EOF\n"
    return Data(file.utf8)
}

extension Reader {
    func typed(_ text: String) {
        for character in text { window.sendEvent(key(String(character), code: character == " " ? 49 : 0, modifiers: [])) }
    }

    // Every step here goes through the window as a real click or key press.
    func fillTest() {
        let bytes = plainForm()
        let original = PDFDocument(data: bytes)!
        load(original, URL(fileURLWithPath: "Form.pdf"))
        fit()
        settle()
        func tab(back: Bool = false) {
            window.sendEvent(back ? key("\u{19}", code: 48, modifiers: .shift) : key("\t", code: 48, modifiers: []))
            settle(0.03)
        }
        func values(_ document: PDFDocument, _ row: Int = 0) -> [String] {
            document.page(at: row)!.formValues.map { "\($0.name!)=\($0.checked.map { $0 ? "on" : "off" } ?? $0.text)" }
        }
        let filled = ["Name=Siti Aminah", "ID=901231", "Agree=on", "Size=off", "Size=on", "State=Johor", "Name=Siti Aminah"]

        let bare = view.document!.page(at: 0)!, upper = PDFAnnotation(bounds: CGRect(x: 150.4, y: 589.7, width: 18, height: 18), forType: .widget, withProperties: nil)
        upper.widgetFieldType = .button
        upper.widgetControlType = .checkBoxControl
        upper.fieldName = "Upper"
        bare.addAnnotation(upper)
        let reached = bare.fieldStops.compactMap(\.fieldName)
        check(reached.contains("Upper") && !reached.contains("Agree"), "Tab stops at \(reached), where one box covers another")
        bare.removeAnnotation(upper)

        check(missingFields == ["Name"], "required fields left are \(missingFields)")
        window.makeFirstResponder(view)
        tab()
        typed("Siti")
        settle(0.03)
        check(window.isDocumentEdited, "typing in a field left the document clean")
        check(values(view.document!)[6] == "Name=Siti" && missingFields.isEmpty, "a repeated name did not follow: \(values(view.document!))")
        capture("form-typing")
        tab()
        typed("9012319")
        settle(0.03)
        let shown = (window.firstResponder as? NSTextView)?.string
        check(shown == "901231", "a six letter field shows \(shown ?? "nothing")")
        tab()
        check(view.focusedField?.fieldName == "Agree", "Tab skipped the checkbox for \(view.focusedField?.fieldName ?? "nothing")")
        capture("form-checkbox-focus")
        typed(" ")
        settle(0.03)
        check(values(view.document!)[2] == "Agree=on", "Space did not check the box")
        tab()
        typed(" ")
        tab()
        typed(" ")
        settle(0.03)
        check(Array(values(view.document!)[3...4]) == ["Size=off", "Size=on"], "radio buttons read \(values(view.document!)[3...4])")
        tab()
        check(view.focusedField?.fieldName == "State", "Tab skipped the dropdown")
        let menu = view.choiceMenu()!
        check(menu.items.map(\.title) == ["Perak", "Johor", "Sabah"], "dropdown offers \(menu.items.map(\.title))")
        menu.performActionForItem(at: 1)
        tab()
        typed(" Aminah")
        settle(0.03)
        check(values(view.document!)[0] == "Name=Siti Aminah" || values(view.document!)[0] == "Name= Aminah",
              "the last field typed \(values(view.document!)[0])")
        for _ in 0..<6 { tab(back: true) }
        check(view.focusedField?.bounds.minY == 668, "Shift-Tab ended on \(view.focusedField?.fieldName ?? "nothing")")
        window.sendEvent(key("a", code: 0))
        (window.firstResponder as? NSTextView)?.selectAll(nil)
        typed("Siti Aminah")
        // Still typing: every way out has to include the field that has focus.
        captureForms()
        check(values(view.document!) == filled, "the form holds \(values(view.document!))")

        func reopened(_ document: PDFDocument, _ step: String) -> PDFDocument {
            do {
                let data = try PDFOutput(document, originals: plan.originals(in: source!)).data
                // PDFKit forgives broken button entries, so read them the way other apps do.
                let file = try PageFile(data)
                let entries = file.resolve(file.objects[file.pages()[0]]?.head.dict?["Annots"])!.array!.compactMap { file.resolve($0)?.dict }
                for button in document.page(at: 0)!.formWidgets where button.widgetFieldType == .button {
                    let node = entries.first {
                        let rect = file.resolve($0["Rect"])!.array!.map { $0.number! }
                        return abs(min(rect[0], rect[2]) - button.bounds.minX) < 0.5 && abs(min(rect[1], rect[3]) - button.bounds.minY) < 0.5
                    }!
                    let on = button.buttonWidgetState == .onState
                    let looks = file.resolve(file.resolve(node["AP"])?.dict?["N"])?.dict ?? [:]
                    check(node["AS"]?.name == (on ? button.buttonWidgetStateString : "Off"), "\(step): \(button.fieldName!) is shown as \(node["AS"]?.source ?? "nothing")")
                    check(Set(looks.keys) == ["Off", button.buttonWidgetStateString], "\(step): \(button.fieldName!) kept drawings \(looks.keys)")
                    let value = (node["V"] ?? file.resolve(node["Parent"])?.dict?["V"])?.name
                    check(!on || value == button.buttonWidgetStateString, "\(step): \(button.fieldName!) has value \(value ?? "nil")")
                }
                let form = file.resolve(file.objects[file.root]?.head.dict?["AcroForm"])?.dict ?? [:]
                let shown = Set(file.resolve(file.objects[file.pages()[0]]?.head.dict?["Annots"])?.array?.compactMap(\.ref) ?? [])
                let fields = file.resolve(form["Fields"])?.array?.compactMap(\.ref) ?? []
                let ends = fields.flatMap { file.resolve(file.objects[$0]?.head.dict?["Kids"])?.array?.compactMap(\.ref) ?? [$0] }
                check(Set(ends) == shown, "\(step): the field list points at \(ends), the page shows \(shown)")
                check(form["NeedAppearances"] == nil, "\(step): readers are told to redraw the fields")
                let size = fields.compactMap { file.objects[$0]?.head.dict }.first { $0["T"]?.string == Array("Size".utf8) }
                check(size?["Ff"]?.number == 49152, "\(step): the radio group has flags \(size?["Ff"]?.source ?? "none")")
                return PDFDocument(data: data)!
            }
            catch { check(false, "\(step) cannot be exported: \(error.localizedDescription)"); return document }
        }
        check(values(reopened(view.document!, "a filled form")) == filled, "export lost values")
        check(values(reopened(plan.extracting(IndexSet(integer: 0))!.render(source!)!, "an extracted page")) == filled, "extraction lost values")
        rotate()
        settle()
        check(values(reopened(view.document!, "a rotated form")) == filled, "rotating lost values")
        if ProcessInfo.processInfo.environment["WEAVER_CAPTURE"] != nil {
            try! PDFOutput(view.document!).data.write(to: URL(fileURLWithPath: ".build/Weaver-Form-Check.pdf"))
        }
        // A form that arrives filled in keeps its values too, though nobody typed anything this time.
        let arrived = reopened(view.document!, "a rotated form")
        let copied = Plan(count: 1).render(arrived)!
        check(values(copied) == filled, "copying a filled page gives \(values(copied))")
        undo()
        settle()

        // Page edits rebuild the document, so check that the group and the repeated name still act as one.
        press(CGPoint(x: 159, y: 559))
        press(CGPoint(x: 200, y: 480))
        settle()
        (window.firstResponder as? NSTextView)?.selectAll(nil)
        typed("Mei")
        captureForms()
        let again = values(view.document!)
        check(again[3...4] == ["Size=on", "Size=off"] && again[0] == "Name=Mei" && again[6] == "Name=Mei", "after a page edit the form holds \(again)")
        check(values(reopened(view.document!, "an edited form")) == again, "second export lost values")
        check(values(original)[0] == "Name=" && values(original)[4] == "Size=off", "filling changed the source")

        load(PDFDocument(data: bytes)!, URL(fileURLWithPath: "Form.pdf"))
        window.makeFirstResponder(view)
        for _ in 0..<8 { tab() }
        check(view.focusedField == nil && !((window.firstResponder as? NSView)?.isDescendant(of: view) ?? false), "Tab cannot leave the form")
        window.isDocumentEdited = false
        print("PASS: form typing, Tab, Space, radios, dropdown, required and repeated fields through export and page edits")
    }
}
