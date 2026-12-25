import PDFKit

enum Edit: Int32 { case earlier = -1, rotate, later, remove }

// A document made of copied pages, which remembers the page each one was copied from.
final class CopiedDocument: PDFDocument {
    // The file is kept because a page is of no use without it.
    var copies = [(copy: PDFPage, original: PDFPage, file: PDFDocument)]()

    // What the pages draw, taken from their own files instead of from PDFKit's redrawn copies.
    func carried(_ data: Data) -> Data {
        var files = [PDFDocument](), places = [UInt64]()
        for row in 0..<pageCount {
            guard copies.indices.contains(row), copies[row].copy === page(at: row), copies[row].original.document === copies[row].file else {
                places += [.max, 0]
                continue
            }
            let file = copies[row].file
            let k = files.firstIndex { $0 === file } ?? files.count
            if k == files.count { files.append(file) }
            places += [UInt64(k), UInt64(file.index(for: copies[row].original))]
        }
        var bytes = Data(), sizes = [UInt64]()
        // An encrypted file saves encrypted, so give those a password that Blood knows.
        let password = UUID().uuidString, letters = Array(password.utf8)
        for file in files {
            let options: [PDFDocumentWriteOption: Any] = file.isEncrypted ? [.ownerPasswordOption: password, .userPasswordOption: password] : [:]
            let whole = file.dataRepresentation(options: options) ?? Data()
            sizes.append(UInt64(whole.count))
            bytes += whole
        }
        var count: UInt64 = 0
        let result = data.withUnsafeBytes { data in
            bytes.withUnsafeBytes { bytes in
                weaver_carry(data.bindMemory(to: UInt8.self).baseAddress, data.count, bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count,
                             sizes, sizes.count, files.map { UInt64($0.pageCount) }, files.count, places, places.count, letters, letters.count, &count)
            }
        }
        guard blood_last_trap_code() == 0, let result else { return data }
        return Data(bytesNoCopy: result, count: Int(count), deallocator: .free)
    }
}

struct Plan {
    var pages: [UInt64]
    var selection = 0
    var marks = [UInt64: [Markup]]()
    // Changes to annotations already in a source page, by position. A null rect deletes one.
    var edits = [UInt64: [Int: CGRect]]()
    var forms = [UInt64: [FormValue]]()
    // One-page documents standing in for source pages whose own text was edited.
    var contents = [UInt64: PDFDocument]()
    var revision = UUID()
    var additions = [PDFDocument]()
    private var sourceCount: Int

    init(count: Int) {
        sourceCount = count
        pages = (0..<count).map { UInt64($0) * 4 }
    }

    mutating func append(_ document: PDFDocument) -> Bool {
        guard !document.isLocked, document.pageCount > 0, document.allowsDocumentAssembly else { return false }
        var entries = Array(repeating: UInt64(0), count: document.pageCount)
        let status = entries.withUnsafeMutableBufferPointer {
            weaver_append($0.baseAddress, $0.count, UInt64(sourceCount))
        }
        guard status == 0, blood_last_trap_code() == 0 else { return false }
        selection = pages.count
        pages += entries
        additions.append(document)
        sourceCount += entries.count
        return true
    }

    func extracting(_ selection: IndexSet) -> Plan? {
        guard !selection.isEmpty else { return nil }
        let rows = selection.map { UInt64($0) }
        var result = self
        result.selection = 0
        result.pages = Array(repeating: 0, count: rows.count)
        let status = result.pages.withUnsafeMutableBufferPointer {
            weaver_extract(pages, pages.count, rows, rows.count, $0.baseAddress, $0.count)
        }
        guard status == 0, blood_last_trap_code() == 0 else { return nil }
        return result
    }

    mutating func move(_ selected: IndexSet, to gap: Int) -> Bool {
        guard gap >= 0 else { return false }
        let rows = selected.map { UInt64($0) }
        var moved = pages
        let first = moved.withUnsafeMutableBufferPointer {
            weaver_move(pages, pages.count, rows, rows.count, UInt64(gap), $0.baseAddress, $0.count)
        }
        guard blood_last_trap_code() == 0, first >= 0, moved != pages else { return false }
        pages = moved
        selection = Int(first)
        return true
    }

    // Each start opens a new part. The first part always begins at the first page.
    func split(before starts: IndexSet) -> [Plan]? {
        guard let first = starts.first, let last = starts.last, first > 0, last < pages.count else { return nil }
        let edges = [0] + starts + [pages.count]
        let parts = zip(edges, edges.dropFirst()).compactMap { extracting(IndexSet(integersIn: $0..<$1)) }
        return parts.count == edges.count - 1 ? parts : nil
    }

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

    func sourcePage(_ row: Int, in source: PDFDocument) -> PDFPage? {
        if let edited = contents[pages[row] / 4] { return edited.page(at: 0) }
        var offset = Int(pages[row] / 4)
        for document in [source] + additions {
            if offset < document.pageCount { return document.page(at: offset) }
            offset -= document.pageCount
        }
        return nil
    }

    func originals(in source: PDFDocument) -> [PDFPage] { pages.indices.compactMap { sourcePage($0, in: source) } }

    func render(_ source: PDFDocument) -> PDFDocument? {
        let output = CopiedDocument()
        var links = [(copy: PDFAnnotation, target: PDFDestination)]()
        for (row, entry) in pages.enumerated() {
            // Load the original's annotations before copying. Until then a copy shares their storage,
            // and marks added to the copy would leak into the original.
            guard let original = sourcePage(row, in: source) else { return nil }
            _ = original.annotations.count
            // Links resolve lazily and share that too. Read them from the file itself, since a page
            // with edited text stands alone and cannot see the others.
            var untouched = self
            untouched.contents = [:]
            let targets = untouched.sourcePage(row, in: source)?.annotations.filter { $0.type == "Link" }.map(\.destination) ?? []
            guard let page = original.copy() as? PDFPage else { return nil }
            output.insert(page, at: output.pageCount)
            guard let file = original.document else { return nil }
            output.copies.append((page, original, file))
            for (copy, target) in zip(page.annotations.filter { $0.type == "Link" }, targets) {
                if let target { links.append((copy, target)) }
            }
            if entry % 4 != 0 { page.rotation = (page.rotation + Int(entry % 4) * 90) % 360 }
            // PDFKit may move Popup annotations next to their parent while copying.
            // Only count selectable originals in both the source and the copy.
            let originals = page.annotations.filter { $0.type != "Popup" && !($0 is MarkAnnotation) }
            for (i, rect) in edits[entry / 4] ?? [:] where originals.indices.contains(i) {
                if !rect.isNull { originals[i].bounds = rect; continue }
                if let popup = originals[i].popup { page.removeAnnotation(popup) }
                page.removeAnnotation(originals[i])
            }
            // A copy can show a choice's code instead of its label, or check the wrong button.
            if let fields = forms[entry / 4] { guard page.restoreFields(fields) else { return nil } } else { _ = page.restoreFields(original.formValues) }
            for mark in marks[entry / 4] ?? [] { page.addAnnotation(mark.annotation()) }
        }
        output.documentAttributes = source.documentAttributes
        return restoreTargets(in: output, from: source, links: links) ? output : nil
    }

    // Copied pages bring no bookmarks, and their links still point into the file they came from.
    private func restoreTargets(in output: PDFDocument, from source: PDFDocument, links: [(copy: PDFAnnotation, target: PDFDestination)]) -> Bool {
        let files = [source] + additions
        var items = [PDFOutline](), parents = [Int64](), originals = [Int64]()
        var starts = [0]
        for file in files { starts.append(starts.last! + file.pageCount) }
        func original(_ target: PDFDestination?, in file: Int) -> Int64 {
            guard let page = target?.page else { return -1 }
            let i = files[file].index(for: page)
            return i < files[file].pageCount ? Int64(starts[file] + i) : -1
        }
        for (k, file) in files.enumerated() {
            guard let top = file.outlineRoot else { continue }
            func add(under item: PDFOutline, _ parent: Int) {
                for i in 0..<item.numberOfChildren {
                    guard let child = item.child(at: i) else { continue }
                    items.append(child)
                    parents.append(Int64(parent))
                    originals.append(child.action is PDFActionURL ? -2 : original(child.destination, in: k))
                }
            }
            var next = items.count
            add(under: top, -1)
            while next < items.count {
                add(under: items[next], next)
                next += 1
            }
        }
        for link in links {
            parents.append(-1)
            originals.append(files.lastIndex { $0 === link.target.page?.document }.map { original(link.target, in: $0) } ?? -1)
        }
        var rows = Array(repeating: Int64(0), count: originals.count)
        let status = weaver_targets(pages, pages.count, parents, parents.count, originals, originals.count, &rows, rows.count)
        guard status == 0, blood_last_trap_code() == 0 else { return false }

        func moved(_ old: PDFDestination, to row: Int64) -> PDFDestination {
            let new = PDFDestination(page: output.page(at: Int(row))!, at: old.point)
            new.zoom = old.zoom
            return new
        }
        let root = PDFOutline(), made = items.map { _ in PDFOutline() }
        for (i, item) in items.enumerated() where rows[i] != -2 {
            made[i].label = item.label
            if originals[i] == -2 { made[i].action = item.action }
            else if rows[i] >= 0 { made[i].destination = moved(item.destination!, to: rows[i]) }
            let parent = parents[i] < 0 ? root : made[Int(parents[i])]
            parent.insertChild(made[i], at: parent.numberOfChildren)
        }
        for (i, item) in items.enumerated() where rows[i] != -2 { made[i].isOpen = item.isOpen }
        for (link, row) in zip(links, rows.dropFirst(items.count)) where row >= 0 {
            link.copy.action = PDFActionGoTo(destination: moved(link.target, to: row))
        }
        if root.numberOfChildren > 0 { output.outlineRoot = root }
        return true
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
