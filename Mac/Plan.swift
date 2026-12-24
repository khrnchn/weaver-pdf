import PDFKit

enum Edit: Int32 { case earlier = -1, rotate, later, remove }

struct Plan {
    var pages: [UInt64]
    var selection = 0

    init(count: Int) { pages = (0..<count).map { UInt64($0) * 4 } }

    mutating func apply(_ edit: Edit, at index: Int) -> Bool {
        guard pages.indices.contains(index) else { return false }
        var copy = pages
        let result = copy.withUnsafeMutableBufferPointer {
            weaver_edit($0.baseAddress, $0.count, UInt64(index), edit.rawValue)
        }
        guard blood_last_trap_code() == 0, result >= 0 else { return false }
        if edit == .remove { copy.removeLast() }
        guard copy.indices.contains(Int(result)) else { return false }
        pages = copy
        selection = Int(result)
        return true
    }

    func render(_ source: PDFDocument) -> PDFDocument? {
        let output = PDFDocument()
        for entry in pages {
            guard let page = source.page(at: Int(entry / 4))?.copy() as? PDFPage else { return nil }
            output.insert(page, at: output.pageCount)
            if entry % 4 != 0 { page.rotation = (page.rotation + Int(entry % 4) * 90) % 360 }
        }
        return output
    }
}

func selfTest() throws {
    let source = PDFDocument()
    for width in [300, 400, 500] {
        let page = PDFPage()
        page.setBounds(CGRect(x: 0, y: 0, width: width, height: 600), for: .mediaBox)
        source.insert(page, at: source.pageCount)
    }
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".pdf")
    defer { try? FileManager.default.removeItem(at: url) }
    precondition(source.write(to: url))
    let original = try Data(contentsOf: url)
    let pdf = PDFDocument(url: url)!
    var plan = Plan(count: pdf.pageCount)
    precondition(plan.apply(.earlier, at: 1))
    precondition(plan.apply(.rotate, at: 0))
    precondition(plan.apply(.remove, at: 2))
    let output = plan.render(pdf)!
    let saved = PDFDocument(data: output.dataRepresentation()!)!
    precondition(saved.pageCount == 2 && saved.page(at: 0)!.rotation == 90)
    precondition(saved.page(at: 0)!.bounds(for: .mediaBox).width == 400)
    precondition(saved.page(at: 1)!.bounds(for: .mediaBox).width == 300)
    let thumbnail = saved.page(at: 0)!.thumbnail(of: NSSize(width: 120, height: 120), for: .mediaBox)
    precondition(thumbnail.tiffRepresentation != nil)
    let after = try Data(contentsOf: url)
    precondition(original == after && pdf.page(at: 1)!.rotation == 0)
    print("PASS: PDFKit → Blood edits → PDF export → reopen → thumbnail, original unchanged")
}
