import PDFKit

// Notes and drawings must not carry the name on this Mac's account. Names already in a file belong to it.
func authorTests() throws {
    let source = PDFDocument(data: plainPDF(invoice))!
    let theirs = PDFAnnotation(bounds: CGRect(x: 300, y: 300, width: 20, height: 20), forType: .text, withProperties: nil)
    theirs.contents = "Please check"
    theirs.userName = "Reviewer Lim"
    source.page(at: 0)!.addAnnotation(theirs)
    let opened = PDFDocument(data: source.dataRepresentation()!)!
    let area = CGRect(x: 72, y: 400, width: 120, height: 24)
    for kind in [Markup.Kind.highlight, .underline, .strikeout, .note, .text, .pen, .box, .signature, .check] {
        var plan = Plan(count: 1)
        plan.marks[0] = [Markup(kind: kind, rect: area, color: .black, size: 2, text: "Hi", lines: [area], strokes: [[.zero, CGPoint(x: 1, y: 1)]])]
        let data = try PDFOutput(plan.render(opened)!, originals: plan.originals(in: opened)).data
        let file = try PageFile(data)
        let mine = [NSFullUserName(), NSUserName()].filter { !$0.isEmpty }
        // Apple keeps a second copy as base64 of a property list, so look inside those too.
        func names(_ node: PDFNode) -> [String] {
            switch node {
            case let .string(bytes):
                let unpacked = Data(base64Encoded: Data(bytes)).map { [UInt8]($0) } ?? []
                return [bytes, unpacked].flatMap { bytes in
                    mine.filter { name in [String.Encoding.utf8, .utf16BigEndian, .utf16LittleEndian].contains { Data(bytes).range(of: name.data(using: $0)!) != nil } }
                }
            case let .array(list): return list.flatMap(names)
            case let .dict(entries): return entries.values.flatMap(names)
            default: return []
            }
        }
        let found = file.objects.values.flatMap { names($0.head) }
        precondition(found.isEmpty, "\(kind.rawValue): the account name is in the file \(found.count) times")
        let saved = PDFDocument(data: data)!.page(at: 0)!.annotations
        precondition(saved.contains { $0.userName == "Reviewer Lim" }, "\(kind.rawValue): another person's name was removed")
        precondition(saved.filter { $0.type != "Popup" }.count == 2, "\(kind.rawValue): found \(saved.count) annotations")
    }
    print("PASS: exported marks leave out the account name and keep other people's")
}

func bookmarkTests() throws {
    // Pages are told apart by width: 301, 302 and so on.
    func book(_ widths: [Int], _ title: String) -> PDFDocument {
        let made = PDFDocument()
        for width in widths {
            let page = PDFPage()
            page.setBounds(CGRect(x: 0, y: 0, width: width, height: 600), for: .mediaBox)
            made.insert(page, at: made.pageCount)
        }
        func entry(_ label: String, _ row: Int, _ parent: PDFOutline) -> PDFOutline {
            let item = PDFOutline()
            item.label = label
            item.destination = PDFDestination(page: made.page(at: row)!, at: CGPoint(x: 10, y: 500))
            parent.insertChild(item, at: parent.numberOfChildren)
            return item
        }
        let root = PDFOutline()
        let part = entry("\(title) one", 0, root)
        _ = entry("\(title) one, inside", 1, part)
        part.isOpen = true
        _ = entry("\(title) last", widths.count - 1, root)
        made.outlineRoot = root
        made.documentAttributes = [PDFDocumentAttribute.titleAttribute: title, PDFDocumentAttribute.authorAttribute: "Siti"]
        let link = PDFAnnotation(bounds: CGRect(x: 20, y: 20, width: 50, height: 20), forType: .link, withProperties: nil)
        link.destination = PDFDestination(page: made.page(at: 1)!, at: CGPoint(x: 0, y: 300))
        made.page(at: 0)!.addAnnotation(link)
        return PDFDocument(data: made.dataRepresentation()!)!
    }
    // Every bookmark as "label>page width", nested ones in brackets.
    func listed(_ item: PDFOutline?) -> String {
        guard let item else { return "none" }
        return (0..<item.numberOfChildren).map { i in
            let child = item.child(at: i)!
            let width = child.destination?.page.map { String(Int($0.bounds(for: .mediaBox).width)) } ?? "nowhere"
            return "\(child.label ?? "")>\(width)" + (child.numberOfChildren > 0 ? "[\(listed(child))]" : "")
        }.joined(separator: " ")
    }
    func expect(_ plan: Plan, _ source: PDFDocument, _ wanted: String, link: Int?, _ step: String) throws {
        let saved = PDFDocument(data: try PDFOutput(plan.render(source)!, originals: plan.originals(in: source)).data)!
        let found = listed(saved.outlineRoot)
        precondition(found == wanted, "\(step): bookmarks are \(found)")
        let title = saved.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String
        let author = saved.documentAttributes?[PDFDocumentAttribute.authorAttribute] as? String
        precondition(title == "Book" && author == "Siti", "\(step): title is \(title ?? "gone"), author \(author ?? "gone")")
        let links = (0..<saved.pageCount).flatMap { saved.page(at: $0)!.annotations }.filter { $0.type == "Link" }
        let target = links.first?.destination?.page.map { Int($0.bounds(for: .mediaBox).width) }
        precondition(target == link, "\(step): the link goes to \(target.map(String.init) ?? "nowhere")")
    }

    let source = book([301, 302, 303, 304], "Book")
    let whole = "Book one>301[Book one, inside>302] Book last>304"
    var plan = Plan(count: 4)
    precondition(plan.apply(.later, at: 0) && plan.apply(.rotate, at: 3))
    try expect(plan, source, whole, link: 302, "reordered")

    var marked = plan
    marked.marks[0] = [Markup(kind: .text, rect: CGRect(x: 50, y: 50, width: 80, height: 20), color: .black, text: "Hi")]
    try expect(marked, source, whole, link: 302, "with a text box")

    // A bookmark whose page is gone stays only to hold the ones under it.
    var fewer = Plan(count: 4)
    precondition(fewer.apply(.remove, at: 0))
    try expect(fewer, source, "Book one>nowhere[Book one, inside>302] Book last>304", link: nil, "first page removed")

    var joined = Plan(count: 4)
    precondition(joined.append(book([401, 402], "More")))
    try expect(joined, source, whole + " More one>401[More one, inside>402] More last>402", link: 302, "with a file added")

    try expect(Plan(count: 4).extracting(IndexSet(integer: 3))!, source, "Book last>304", link: nil, "one page extracted")
    try expect(Plan(count: 4).extracting(IndexSet(integer: 0))!, source, "Book one>301", link: nil, "link target left out")

    // A page with edited text is a separate one-page file.
    var edited = Plan(count: 4)
    let alone = PDFDocument()
    _ = source.page(at: 0)!.annotations.count
    alone.insert(source.page(at: 0)!.copy() as! PDFPage, at: 0)
    edited.contents[0] = PDFDocument(data: alone.dataRepresentation()!)!
    try expect(edited, source, whole, link: 302, "with edited text")
    if ProcessInfo.processInfo.environment["WEAVER_CAPTURE"] != nil {
        try PDFOutput(plan.render(source)!).data.write(to: URL(fileURLWithPath: ".build/Weaver-Bookmark-Check.pdf"))
    }
    precondition(listed(source.outlineRoot) == whole, "the source lost its bookmarks")
    let own = source.page(at: 0)!.annotations.first { $0.type == "Link" }?.destination?.page
    precondition(own === source.page(at: 1)!, "the source link was moved")
    print("PASS: bookmarks, links and document details survive reorder, rotate, remove, append and extract")
}
