import PDFKit

// A file of plain objects, numbered from 1. The first is the catalog.
func rawPDF(_ objects: [String]) -> Data {
    var file = "%PDF-1.6\n", offsets = [Int]()
    for (i, object) in objects.enumerated() {
        offsets.append(file.utf8.count)
        file += "\(i + 1) 0 obj\n\(object)\nendobj\n"
    }
    let start = file.utf8.count
    file += "xref\n0 \(objects.count + 1)\n0000000000 65535 f \n" + offsets.map { String(format: "%010d 00000 n \n", $0) }.joined()
    return Data((file + "trailer\n<</Size \(objects.count + 1)/Root 1 0 R>>\nstartxref\n\(start)\n%%EOF\n").utf8)
}

extension Reader {
    // One field shown on two pages, where the second place holds only six letters.
    func repeatedFieldTest() {
        let widget = "/Type/Annot/Subtype/Widget/F 4/Parent 6 0 R/DA(/Helv 12 Tf 0 g)/Rect[100 600 400 624]"
        let page = "<</Type/Page/Parent 2 0 R/MediaBox[0 0 612 792]/Annots"
        let bytes = rawPDF(["<</Type/Catalog/Pages 2 0 R/AcroForm<</Fields[6 0 R]/DR<</Font<</Helv 5 0 R>>>>/DA(/Helv 12 Tf 0 g)>>>>",
                            "<</Type/Pages/Kids[3 0 R 4 0 R]/Count 2>>", page + "[7 0 R]>>", page + "[8 0 R]>>",
                            "<</Type/Font/Subtype/Type1/BaseFont/Helvetica/Encoding/WinAnsiEncoding>>",
                            "<</FT/Tx/T(Name)/Kids[7 0 R 8 0 R]>>", "<<\(widget)>>", "<<\(widget)/MaxLen 6>>"])
        load(PDFDocument(data: bytes)!, URL(fileURLWithPath: "Repeated.pdf"))
        settle()
        func fill(_ text: String, _ row: Int) {
            navigate(row)
            settle()
            press(CGPoint(x: 200, y: 612), row: row)
            (window.firstResponder as? NSTextView)?.selectAll(nil)
            if text.isEmpty { window.sendEvent(key("\u{7f}", code: 51, modifiers: [])) } else { typed(text) }
            settle(0.03)
            captureForms()
        }
        func saves(_ expected: [String], _ step: String) {
            do {
                let output = try PDFOutput(view.document!, originals: plan.originals(in: source!)).data
                let file = try PageFile(output)
                let saved = file.pages().map { page -> String in
                    let annots = file.resolve(file.objects[page]?.head.dict?["Annots"])?.array ?? []
                    let node = annots.first.flatMap { file.resolve($0)?.dict } ?? [:]
                    let value = node["V"] ?? file.resolve(node["Parent"])?.dict?["V"]
                    return String(decoding: value?.string ?? [], as: UTF8.self)
                }
                check(saved == expected, "\(step): the pages hold \(saved)")
            } catch { check(false, "\(step) cannot be exported: \(error.localizedDescription)") }
        }
        fill("Ali", 0)
        fill("Mei", 1)
        fill("Siti Aminah", 0)
        saves(["Siti Aminah", "Siti A"], "a value longer than one of its places")
        rotate()
        settle()
        check(plan.pages == [1, 4], "a page with a repeated field cannot be turned")
        fill("", 1)
        saves(["", ""], "a cleared value")
        window.isDocumentEdited = false
        print("PASS: a field repeated across pages keeps its newest value, whatever fits each place")
    }
}

extension Reader {
    // Fields that may not scroll hold only what fits their width. Digits are wider than some letters.
    func fullFieldTest() {
        let widget = "/Type/Annot/Subtype/Widget/F 4/FT/Tx/Ff 8388608/DA(/Helv 12 Tf 0 g)"
        load(PDFDocument(data: rawPDF(["<</Type/Catalog/Pages 2 0 R/AcroForm<</Fields[5 0 R 6 0 R]/DR<</Font<</Helv 4 0 R>>>>/DA(/Helv 12 Tf 0 g)>>>>",
                                       "<</Type/Pages/Kids[3 0 R]/Count 1>>", "<</Type/Page/Parent 2 0 R/MediaBox[0 0 612 792]/Annots[5 0 R 6 0 R]>>",
                                       "<</Type/Font/Subtype/Type1/BaseFont/Helvetica/Encoding/WinAnsiEncoding>>",
                                       "<<\(widget)/T(Phone)/Rect[100 600 140 624]>>", "<<\(widget)/T(Wide)/Rect[100 500 400 524]>>"]))!, URL(fileURLWithPath: "Full.pdf"))
        settle()
        press(CGPoint(x: 120, y: 612))
        typed("9012341111i")
        settle(0.05)
        guard let text = window.firstResponder as? NSTextView else { check(false, "the narrow field did not open"); return }
        let kept = text.string
        check(!kept.isEmpty && kept.count < 10 && "9012341111i".hasPrefix(kept), "a full field holds \(kept)")
        check(view.full != nil, "nothing says that the field is full")
        capture("full-field")
        window.sendEvent(key("\u{7f}", code: 51, modifiers: []))
        window.sendEvent(key("i", code: 34, modifiers: []))
        settle(0.03)
        check(text.string == String(kept.dropLast()) + "i", "after Delete the field holds \(text.string)")
        press(CGPoint(x: 200, y: 512))
        typed("9012341111i")
        settle(0.05)
        captureForms()
        check(view.document!.page(at: 0)!.formValues.map(\.text).last == "9012341111i", "a wide field lost letters")
        print("PASS: a full field says so and never skips letters")
    }
}
