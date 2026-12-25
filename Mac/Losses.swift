import PDFKit

extension PDFDocument {
    // PDFKit has no names for these, so read them from the file's own structure.
    var isSigned: Bool {
        guard let catalog = documentRef?.catalog else { return false }
        var form: CGPDFDictionaryRef?, list: CGPDFArrayRef?
        guard CGPDFDictionaryGetDictionary(catalog, "AcroForm", &form), let form, CGPDFDictionaryGetArray(form, "Fields", &list), let list else { return false }
        // A field can hold others, and a damaged file can hold itself.
        var waiting = [(list, false)], seen = Set<CGPDFDictionaryRef>()
        while let (list, parentSigns) = waiting.popLast() {
            for i in 0..<CGPDFArrayGetCount(list) {
                var field: CGPDFDictionaryRef?, type: UnsafePointer<CChar>?, value: CGPDFDictionaryRef?, kids: CGPDFArrayRef?
                guard CGPDFArrayGetDictionary(list, i, &field), let field, seen.insert(field).inserted else { continue }
                let named = CGPDFDictionaryGetName(field, "FT", &type)
                let signs = named ? String(cString: type!) == "Sig" : parentSigns
                if signs, CGPDFDictionaryGetDictionary(field, "V", &value) { return true }
                if CGPDFDictionaryGetArray(field, "Kids", &kids), let kids { waiting.append((kids, signs)) }
            }
        }
        return false
    }

    // Files listed for the whole document, and files pinned to a page.
    var attachedFiles: Int {
        var count = 0
        var names: CGPDFDictionaryRef?, tree: CGPDFDictionaryRef?
        if let catalog = documentRef?.catalog, CGPDFDictionaryGetDictionary(catalog, "Names", &names), let names,
           CGPDFDictionaryGetDictionary(names, "EmbeddedFiles", &tree), let tree {
            var waiting = [tree], seen = Set<CGPDFDictionaryRef>()
            while let node = waiting.popLast() {
                guard seen.insert(node).inserted else { continue }
                var list: CGPDFArrayRef?, kids: CGPDFArrayRef?
                if CGPDFDictionaryGetArray(node, "Names", &list), let list { count += CGPDFArrayGetCount(list) / 2 }
                if CGPDFDictionaryGetArray(node, "Kids", &kids), let kids {
                    for i in 0..<CGPDFArrayGetCount(kids) {
                        var kid: CGPDFDictionaryRef?
                        if CGPDFArrayGetDictionary(kids, i, &kid), let kid { waiting.append(kid) }
                    }
                }
            }
        }
        for i in 0..<pageCount { count += page(at: i)?.annotations.filter { $0.type == "FileAttachment" }.count ?? 0 }
        return count
    }
}

extension Reader {
    func losses(in copy: Data?) -> String { ([source].compactMap { $0 } + plan.additions).losses(in: copy) }
}

extension [PDFDocument] {
    // What these files have that a copy cannot keep. Without `copy`, count every attached file as lost.
    func losses(in copy: Data?) -> String {
        var text = ""
        if contains(where: \.isSigned) { text += "\nThis PDF is digitally signed. The signature will not be valid in the copy, so keep the original." }
        let lost = map(\.attachedFiles).reduce(0, +) - (copy.flatMap(PDFDocument.init(data:))?.attachedFiles ?? 0)
        if lost > 0 { text += "\n\(lost) attached file\(lost == 1 ? "" : "s") will not be in the copy." }
        return text
    }
}
