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
