import PDFKit

// Replaces text inside a page's content stream, rather than drawing over it.
//
// PDFKit rewrites any page it saves into one regular form: a plain cross-reference table, embedded font
// subsets, and a Tm before each run. Only that form is read here. Anything else is refused.

struct TextProblem: LocalizedError {
    let errorDescription: String?
    init(_ reason: String) { errorDescription = reason }
}

struct TextStyle {
    var font: String?
    var scale: CGFloat = 1
    var color: NSColor?
}

indirect enum PDFNode {
    case number(Double), name(String), string([UInt8]), array([PDFNode]), dict([String: PDFNode]), ref(Int), word(String)

    var number: Double? { if case let .number(value) = self { return value }; return nil }
    var name: String? { if case let .name(value) = self { return value }; return nil }
    var string: [UInt8]? { if case let .string(value) = self { return value }; return nil }
    var array: [PDFNode]? { if case let .array(value) = self { return value }; return nil }
    var dict: [String: PDFNode]? { if case let .dict(value) = self { return value }; return nil }
    var ref: Int? { if case let .ref(value) = self { return value }; return nil }
    var word: String? { if case let .word(value) = self { return value }; return nil }

    var source: String {
        switch self {
        case let .number(value): return decimal(value)
        case let .name(value):
            return "/" + value.utf8.map { byte in
                let plain = byte > 32 && byte < 127 && !"()<>[]{}/%#".utf8.contains(byte)
                return plain ? String(UnicodeScalar(byte)) : String(format: "#%02X", byte)
            }.joined()
        case let .string(value): return "<" + value.map { String(format: "%02X", $0) }.joined() + ">"
        case let .array(value): return "[" + value.map(\.source).joined(separator: " ") + "]"
        case let .dict(value): return "<<" + value.map { PDFNode.name($0).source + " " + $1.source }.joined(separator: " ") + ">>"
        case let .ref(value): return "\(value) 0 R"
        case let .word(value): return value
        }
    }
}

// PDF numbers have no exponent form.
func decimal(_ value: Double) -> String {
    value == value.rounded() && abs(value) < 1e15 ? String(Int(value)) : String(format: "%.6f", value)
}

struct PDFLexer {
    let bytes: [UInt8]
    var at = 0

    private static let blanks = Set<UInt8>([0, 9, 10, 12, 13, 32])
    private static let delimiters = Set("()<>[]{}/%".utf8)

    mutating func skipBlanks() {
        while at < bytes.count {
            if bytes[at] == UInt8(ascii: "%") {
                while at < bytes.count, bytes[at] != 10, bytes[at] != 13 { at += 1 }
            } else if Self.blanks.contains(bytes[at]) { at += 1 } else { return }
        }
    }

    mutating func next() -> PDFNode? {
        skipBlanks()
        guard at < bytes.count else { return nil }
        let first = bytes[at]
        let second = at + 1 < bytes.count ? bytes[at + 1] : 0
        switch first {
        case UInt8(ascii: "["):
            at += 1
            return .array(items(until: "]"))
        case UInt8(ascii: "<") where second == first:
            at += 2
            let list = items(until: ">>")
            var result = [String: PDFNode]()
            for i in stride(from: 0, to: list.count - 1, by: 2) {
                if let key = list[i].name { result[key] = list[i + 1] }
            }
            return .dict(result)
        case UInt8(ascii: ">") where second == first:
            at += 2
            return .word(">>")
        case UInt8(ascii: "<"): return .string(hex())
        case UInt8(ascii: "("): return .string(literal())
        case UInt8(ascii: "/"):
            at += 1
            var name = [UInt8]()
            for byte in regular() { name.append(byte) }
            var text = String(decoding: name, as: UTF8.self)
            if text.contains("#") {
                let parts = text.components(separatedBy: "#")
                text = parts[0] + parts.dropFirst().map { part in
                    guard part.count >= 2, let code = UInt8(part.prefix(2), radix: 16) else { return "#" + part }
                    return String(UnicodeScalar(code)) + part.dropFirst(2)
                }.joined()
            }
            return .name(text)
        default:
            let word = regular()
            if word.isEmpty { at += 1; return .word(String(UnicodeScalar(first))) }
            let text = String(decoding: word, as: UTF8.self)
            if first < 58, let value = Double(text) { return .number(value) }
            return .word(text)
        }
    }

    private mutating func regular() -> ArraySlice<UInt8> {
        let start = at
        while at < bytes.count, !Self.blanks.contains(bytes[at]), !Self.delimiters.contains(bytes[at]) { at += 1 }
        return bytes[start..<at]
    }

    private mutating func items(until end: String) -> [PDFNode] {
        var list = [PDFNode]()
        while let item = next() {
            if item.word == end { break }
            if item.word == "R", list.count > 1, let number = list[list.count - 2].number {
                list.removeLast(2)
                list.append(.ref(Int(number)))
            } else { list.append(item) }
        }
        return list
    }

    private mutating func hex() -> [UInt8] {
        at += 1
        var digits = [UInt8]()
        while at < bytes.count, bytes[at] != UInt8(ascii: ">") {
            if let digit = Character(UnicodeScalar(bytes[at])).hexDigitValue { digits.append(UInt8(digit)) }
            at += 1
        }
        at += 1
        if digits.count % 2 == 1 { digits.append(0) }
        return stride(from: 0, to: digits.count, by: 2).map { digits[$0] << 4 | digits[$0 + 1] }
    }

    private mutating func literal() -> [UInt8] {
        at += 1
        var result = [UInt8]()
        var depth = 1
        while at < bytes.count {
            let byte = bytes[at]
            at += 1
            switch byte {
            case UInt8(ascii: "("): depth += 1; result.append(byte)
            case UInt8(ascii: ")"):
                depth -= 1
                if depth == 0 { return result }
                result.append(byte)
            case UInt8(ascii: "\\"):
                guard at < bytes.count else { return result }
                let escaped = bytes[at]
                at += 1
                switch escaped {
                case UInt8(ascii: "n"): result.append(10)
                case UInt8(ascii: "r"): result.append(13)
                case UInt8(ascii: "t"): result.append(9)
                case UInt8(ascii: "b"): result.append(8)
                case UInt8(ascii: "f"): result.append(12)
                case 13: if at < bytes.count, bytes[at] == 10 { at += 1 }
                case 10: break
                case 48...55:
                    var value = Int(escaped) - 48
                    for _ in 0..<2 where at < bytes.count && (48...55).contains(bytes[at]) {
                        value = value * 8 + Int(bytes[at]) - 48
                        at += 1
                    }
                    result.append(UInt8(truncatingIfNeeded: value))
                default: result.append(escaped)
                }
            default: result.append(byte)
            }
        }
        return result
    }
}

// A file written by Quartz.
struct PageFile {
    struct Object { var head: PDFNode; var stream: [UInt8]? }
    var objects = [Int: Object]()
    let trailer: [String: PDFNode]
    let root: Int
    let page: Int                    // Any page. A file made for text editing has only one.

    init(_ data: Data) throws {
        let bytes = [UInt8](data)
        let problem = TextProblem("This page has a structure Weaver cannot edit.")
        guard let mark = data.range(of: Data("startxref".utf8), options: .backwards) else { throw problem }
        var lexer = PDFLexer(bytes: bytes, at: mark.upperBound)
        guard let table = lexer.next()?.number, Int(table) < bytes.count else { throw problem }
        lexer.at = Int(table)
        guard lexer.next()?.word == "xref" else { throw problem }
        var offsets = [Int: Int]()
        var trailer: [String: PDFNode]?
        while let item = lexer.next() {
            if item.word == "trailer" { trailer = lexer.next()?.dict; break }
            guard let first = item.number, let count = lexer.next()?.number else { throw problem }
            for i in 0..<Int(count) {
                guard let offset = lexer.next()?.number, lexer.next() != nil, let state = lexer.next()?.word else { throw problem }
                // Quartz lists numbers it reserved but never wrote at offset 0.
                if state == "n", offset > 0 { offsets[Int(first) + i] = Int(offset) }
            }
        }
        for (number, offset) in offsets {
            guard offset < bytes.count else { throw problem }
            lexer.at = offset
            guard lexer.next()?.number == Double(number), lexer.next() != nil, lexer.next()?.word == "obj",
                  let head = lexer.next() else { throw problem }
            var stream: [UInt8]?
            if lexer.next()?.word == "stream" {
                if bytes[lexer.at] == 13 { lexer.at += 1 }
                lexer.at += 1
                if let length = head.dict?["Length"]?.number, lexer.at + Int(length) <= bytes.count {
                    stream = Array(bytes[lexer.at..<(lexer.at + Int(length))])
                } else {
                    // PDFKit leaves out the length of fonts it embeds for filled fields.
                    guard let end = data.range(of: Data("\nendstream".utf8), in: lexer.at..<bytes.count) else { throw problem }
                    stream = Array(bytes[lexer.at..<end.lowerBound])
                }
            }
            objects[number] = Object(head: head, stream: stream)
        }
        guard let root = trailer?["Root"]?.ref,
              let page = objects.first(where: { $0.value.head.dict?["Type"]?.name == "Page" })?.key else { throw problem }
        self.trailer = trailer!
        self.root = root
        self.page = page
    }

    func resolve(_ node: PDFNode?) -> PDFNode? {
        guard let ref = node?.ref else { return node }
        return objects[ref]?.head
    }

    // Page object numbers in reading order.
    func pages() -> [Int] {
        var result = [Int]()
        func visit(_ number: Int) {
            guard let node = objects[number]?.head.dict else { return }
            if let kids = resolve(node["Kids"])?.array { kids.compactMap(\.ref).forEach(visit) } else { result.append(number) }
        }
        if let first = objects[root]?.head.dict?["Pages"]?.ref { visit(first) }
        return result
    }

    func decoded(_ node: PDFNode?) throws -> [UInt8] {
        guard let ref = node?.ref, let object = objects[ref], let stream = object.stream else {
            throw TextProblem("This page has no single content stream.")
        }
        let filter = resolve(object.head.dict?["Filter"])
        guard let filter else { return stream }
        // Foundation reads raw deflate data, so drop the two-byte zlib header.
        guard (filter.name ?? filter.array?.first?.name) == "FlateDecode", (filter.array?.count ?? 1) == 1,
              object.head.dict?["DecodeParms"] == nil, stream.count > 2 else {
            throw TextProblem("This page uses compression Weaver cannot edit.")
        }
        return [UInt8](try (Data(stream.dropFirst(2)) as NSData).decompressed(using: .zlib) as Data)
    }

    // Copy an object and everything it points to from another file.
    mutating func add(_ number: Int, from other: PageFile) -> Int {
        var numbers = [Int: Int]()
        func copy(_ node: PDFNode) -> PDFNode {
            switch node {
            case let .array(list): return .array(list.map(copy))
            case let .dict(entries): return .dict(entries.mapValues(copy))
            case let .ref(old):
                if let known = numbers[old] { return .ref(known) }
                let new = (objects.keys.max() ?? 0) + 1
                numbers[old] = new
                objects[new] = Object(head: .word("null"))
                if let object = other.objects[old] { objects[new] = Object(head: copy(object.head), stream: object.stream) }
                return .ref(new)
            default: return node
            }
        }
        return copy(.ref(number)).ref!
    }

    func data() -> Data {
        var result = Data("%PDF-1.7\n".utf8)
        var offsets = [Int: Int]()
        for (number, object) in objects.sorted(by: { $0.key < $1.key }) {
            offsets[number] = result.count
            var head = object.head
            if let stream = object.stream, case var .dict(entries) = head {
                entries["Length"] = .number(Double(stream.count))
                head = .dict(entries)
            }
            result += Data("\(number) 0 obj\n\(head.source)\n".utf8)
            if let stream = object.stream {
                result += Data("stream\n".utf8)
                result += stream
                result += Data("\nendstream\n".utf8)
            }
            result += Data("endobj\n".utf8)
        }
        let start = result.count
        let size = (objects.keys.max() ?? 0) + 1
        result += Data("xref\n0 \(size)\n0000000000 65535 f \n".utf8)
        for number in 1..<size {
            result += Data((offsets[number].map { String(format: "%010d 00000 n \n", $0) } ?? "0000000000 00000 f \n").utf8)
        }
        let ending = PDFNode.dict(trailer.merging(["Size": .number(Double(size))]) { $1 }).source
        result += Data("trailer\n\(ending)\nstartxref\n\(start)\n%%EOF\n".utf8)
        return result
    }
}

struct PageFont {
    var name = ""
    var flags = 0
    var wide = false
    var text = [Int: String]()
    var widths = [Int: Double]()     // In ems. Quartz gives glyphs missing from a subset a width of 0.
    var fallbackWidth = 0.0
    var codes = [String: Int]()

    init(_ node: PDFNode?, in file: PageFile) throws {
        guard let font = file.resolve(node)?.dict, let type = font["Subtype"]?.name else { return }
        name = String(font["BaseFont"]?.name?.split(separator: "+").last ?? "")
        var descriptor = font["FontDescriptor"]
        if type == "Type0" {
            guard font["Encoding"]?.name == "Identity-H",
                  let child = file.resolve(file.resolve(font["DescendantFonts"])?.array?.first)?.dict else { return }
            wide = true
            descriptor = child["FontDescriptor"]
            fallbackWidth = (child["DW"]?.number ?? 1000) / 1000
            let list = file.resolve(child["W"])?.array ?? []
            var i = 0
            while i + 1 < list.count, let first = list[i].number {
                if let run = list[i + 1].array {
                    for (k, width) in run.enumerated() { widths[Int(first) + k] = (width.number ?? 0) / 1000 }
                    i += 2
                } else if i + 2 < list.count, let last = list[i + 1].number, let width = list[i + 2].number, last >= first {
                    for code in Int(first)...Int(last) { widths[code] = width / 1000 }
                    i += 3
                } else { break }
            }
        } else if type != "Type3" {
            let first = Int(font["FirstChar"]?.number ?? 0)
            for (k, width) in (file.resolve(font["Widths"])?.array ?? []).enumerated() {
                widths[first + k] = (width.number ?? 0) / 1000
            }
            let encoding = file.resolve(font["Encoding"])
            let base = encoding?.name ?? encoding?.dict?["BaseEncoding"]?.name
            if encoding != nil {
                for code in 32...255 {
                    text[code] = String(bytes: [UInt8(code)], encoding: base == "WinAnsiEncoding" ? .windowsCP1252 : .macOSRoman)
                }
            }
            // Named exceptions are only trusted when a Unicode map below explains them.
            var code = 0
            for item in encoding?.dict?["Differences"]?.array ?? [] {
                if let number = item.number { code = Int(number) } else {
                    let name = item.name ?? ""
                    text[code] = name.count == 1 ? name : nil
                    code += 1
                }
            }
        }
        flags = Int(file.resolve(descriptor)?.dict?["Flags"]?.number ?? 0)
        if font["ToUnicode"] != nil { try readMap(file.decoded(font["ToUnicode"])) }
        for (code, string) in text.sorted(by: { $0.key > $1.key }) where (widths[code] ?? 0) > 0 { codes[string] = code }
    }

    private mutating func readMap(_ bytes: [UInt8]) {
        func value(_ bytes: [UInt8]) -> Int { bytes.reduce(0) { $0 << 8 | Int($1) } }
        func string(_ bytes: [UInt8], plus step: Int = 0) -> String {
            var units = stride(from: 0, to: bytes.count - 1, by: 2).map { UInt16(bytes[$0]) << 8 | UInt16(bytes[$0 + 1]) }
            if step > 0, let last = units.popLast() { units.append(last &+ UInt16(step)) }
            return String(decoding: units, as: UTF16.self)
        }
        var lexer = PDFLexer(bytes: bytes)
        var list = [PDFNode]()
        while let item = lexer.next() {
            switch item.word {
            case "beginbfchar", "beginbfrange": list = []
            case "endbfchar":
                for i in stride(from: 0, to: list.count - 1, by: 2) {
                    if let code = list[i].string, let to = list[i + 1].string { text[value(code)] = string(to) }
                }
            case "endbfrange":
                for i in stride(from: 0, to: list.count - 2, by: 3) {
                    guard let first = list[i].string.map(value), let last = list[i + 1].string.map(value),
                          last >= first, last - first < 65536 else { continue }
                    for code in first...last {
                        if let to = list[i + 2].string { text[code] = string(to, plus: code - first) }
                        else if let to = list[i + 2].array, to.indices.contains(code - first), let one = to[code - first].string {
                            text[code] = string(one)
                        }
                    }
                }
            default: list.append(item)
            }
        }
    }
}

// Text drawn by one operator, with x measured in text space from where that operator starts.
struct PageGlyph {
    let show: Int
    let code: Int
    let text: String
    let x: Double
    let width: Double
    let at: CGPoint
}

struct PageShow {
    let range: Range<Int>
    let font: String
    let size: Double
    let spacing: Double
    let wordSpacing: Double
    let stretch: Double
    let matrix: CGAffineTransform
    let end: Double
    let fill: String
    let hidden: Bool
    let alternate: Bool

    var scale: Double { hypot(matrix.a, matrix.b) }
    var direction: CGVector { CGVector(dx: matrix.a / scale, dy: matrix.b / scale) }
}

struct PageTextScan {
    var fonts = [String: PageFont]()
    var shows = [PageShow]()
    var glyphs = [PageGlyph]()
    var rules = PageRules()
    let content: [UInt8]
    let resources: [String: PDFNode]

    init(_ file: PageFile) throws {
        guard let page = file.objects[file.page]?.head.dict else { throw TextProblem("This page cannot be read.") }
        content = try file.decoded(page["Contents"])
        resources = file.resolve(page["Resources"])?.dict ?? [:]
        for (name, node) in file.resolve(resources["Font"])?.dict ?? [:] { fonts[name] = try PageFont(node, in: file) }
        let properties = file.resolve(resources["Properties"])?.dict ?? [:]

        struct State {
            var ctm = CGAffineTransform.identity
            var font = "", size = 0.0, spacing = 0.0, wordSpacing = 0.0, stretch = 1.0, rise = 0.0, mode = 0.0
            var space = "", fill = "0 g"
        }
        var state = State()
        var saved = [State]()
        var line = CGAffineTransform.identity
        var pen = CGAffineTransform.identity
        var alternates = [Bool]()
        var operands = [PDFNode]()
        var path = [[CGPoint]](), boxes = [CGRect]()
        var lexer = PDFLexer(bytes: content)
        lexer.skipBlanks()
        var start = lexer.at

        while let item = lexer.next() {
            guard let word = item.word, !["true", "false", "null"].contains(word) else { operands.append(item); continue }
            let numbers = operands.compactMap(\.number)
            let matrix = numbers.count == 6 ? CGAffineTransform(a: numbers[0], b: numbers[1], c: numbers[2],
                                                                d: numbers[3], tx: numbers[4], ty: numbers[5]) : .identity
            let raw = String(decoding: content[start..<lexer.at], as: UTF8.self)
            switch word {
            case "q": saved.append(state)
            case "Q": state = saved.popLast() ?? state
            case "cm": state.ctm = matrix.concatenating(state.ctm)
            case "m" where numbers.count == 2: path.append([CGPoint(x: numbers[0], y: numbers[1]).applying(state.ctm)])
            case "l" where numbers.count == 2 && !path.isEmpty:
                path[path.count - 1].append(CGPoint(x: numbers[0], y: numbers[1]).applying(state.ctm))
            case "h": if let first = path.last?.first { path[path.count - 1].append(first) }
            // Curves break the run of straight lines.
            case "c" where numbers.count == 6: path.append([CGPoint(x: numbers[4], y: numbers[5]).applying(state.ctm)])
            case "v", "y": if numbers.count == 4 { path.append([CGPoint(x: numbers[2], y: numbers[3]).applying(state.ctm)]) }
            case "re" where numbers.count == 4:
                boxes.append(CGRect(x: numbers[0], y: numbers[1], width: numbers[2], height: numbers[3]).applying(state.ctm))
            case "S", "s", "f", "F", "f*", "B", "B*", "b", "b*", "n":
                if word != "n" {
                    for run in path {
                        // A filled sliver is a rule too, so look at its outline as one box.
                        let xs = run.map(\.x), ys = run.map(\.y)
                        let box = CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
                        if run.count > 3, box.width < 3 || box.height < 3 { rules.add(box) }
                        else { for (a, b) in zip(run, run.dropFirst()) { rules.add(a, b) } }
                    }
                    boxes.forEach { rules.add($0) }
                }
                path = []
                boxes = []
            case "BT": line = .identity; pen = .identity
            case "Tm": line = matrix; pen = matrix
            case "Td":
                guard numbers.count == 2 else { break }
                line = CGAffineTransform(translationX: numbers[0], y: numbers[1]).concatenating(line)
                pen = line
            case "TD", "T*", "'", "\"": throw TextProblem("This page positions text in a way Weaver cannot edit.")
            case "Tf": state.font = operands.first?.name ?? ""; state.size = numbers.last ?? 0
            case "Tc": state.spacing = numbers.last ?? 0
            case "Tw": state.wordSpacing = numbers.last ?? 0
            case "Tz": state.stretch = (numbers.last ?? 100) / 100
            case "Ts": state.rise = numbers.last ?? 0
            case "Tr": state.mode = numbers.last ?? 0
            case "cs": state.space = raw; state.fill = raw
            case "sc", "scn": state.fill = state.space + " " + raw
            case "g", "rg", "k": state.fill = raw
            case "BMC": alternates.append(false)
            case "BDC":
                let entry = operands.last?.name.flatMap { file.resolve(properties[$0]) } ?? operands.last
                alternates.append(entry?.dict?["ActualText"] != nil)
            case "EMC": _ = alternates.popLast()
            case "ID":
                // Inline image bytes are not tokens. Skip to the EI that follows them.
                while lexer.at + 2 < content.count, !(content[lexer.at] <= 32 && content[lexer.at + 1] == 69
                    && content[lexer.at + 2] == 73 && (lexer.at + 3 >= content.count || content[lexer.at + 3] <= 32)) { lexer.at += 1 }
            case "Tj", "TJ":
                guard let font = fonts[state.font] else { break }
                var x = 0.0
                let placed = pen.concatenating(state.ctm)
                for part in word == "Tj" ? operands : operands.last?.array ?? [] {
                    if let number = part.number { x -= number / 1000 * state.size * state.stretch }
                    let bytes = part.string ?? []
                    let step = font.wide ? 2 : 1
                    for i in stride(from: 0, to: bytes.count - step + 1, by: step) {
                        let code = font.wide ? Int(bytes[i]) << 8 | Int(bytes[i + 1]) : Int(bytes[i])
                        let wordGap = code == 32 && !font.wide ? state.wordSpacing : 0
                        let width = ((font.widths[code] ?? font.fallbackWidth) * state.size + state.spacing + wordGap) * state.stretch
                        glyphs.append(PageGlyph(show: shows.count, code: code, text: font.text[code] ?? "", x: x, width: width,
                                                at: CGPoint(x: x, y: state.rise).applying(placed)))
                        x += width
                    }
                }
                shows.append(PageShow(range: start..<lexer.at, font: state.font, size: state.size, spacing: state.spacing,
                                      wordSpacing: state.wordSpacing, stretch: state.stretch, matrix: placed, end: x,
                                      fill: state.fill, hidden: state.mode >= 3, alternate: alternates.contains(true)))
                pen = CGAffineTransform(translationX: x, y: 0).concatenating(pen)
            default: break
            }
            operands = []
            lexer.skipBlanks()
            start = lexer.at
        }

        // Rows of underscores or dots are blanks to write on.
        var run = [PageGlyph]()
        for glyph in glyphs + [PageGlyph(show: -1, code: 0, text: "", x: 0, width: 0, at: .zero)] {
            let leader = !glyph.text.isEmpty && glyph.text.allSatisfy { "_.…".contains($0) }
            if leader, run.last.map({ abs($0.at.y - glyph.at.y) < 0.5 && glyph.at.x > $0.at.x }) ?? true { run.append(glyph); continue }
            if run.count > 3, let first = run.first, let last = run.last {
                rules.add(first.at, CGPoint(x: last.at.x + last.width * shows[last.show].scale, y: last.at.y))
            }
            run = leader ? [glyph] : []
        }
    }
}

extension String {
    // Compatibility forms make ligatures and their letters compare equal.
    var plainScalars: [Unicode.Scalar] { Array(precomposedStringWithCompatibilityMapping.unicodeScalars) }
    var visibleScalars: [Unicode.Scalar] { plainScalars.filter { !$0.properties.isWhitespace } }
}

extension PageFont {
    // The installed font closest to this one, for letters the embedded subset lacks.
    func installed() -> NSFont {
        if let font = NSFont(name: name, size: 100), !name.hasPrefix(".") { return font }
        let manager = NSFontManager.shared
        if name.hasPrefix(".") || name.hasPrefix("SF") {
            // Quartz names the system font after its variation axes, with the weight as 16.16 hex.
            let weight = name.range(of: "wght[0-9A-F]+", options: .regularExpression)
                .flatMap { Int(name[$0].dropFirst(4), radix: 16) }.map { $0 >> 16 } ?? (name.contains("Bold") ? 700 : 400)
            return .systemFont(ofSize: 100, weight: weight >= 700 ? .bold : weight >= 600 ? .semibold : weight >= 500 ? .medium
                               : weight <= 300 ? .light : .regular)
        }
        var font = NSFont(name: flags & 1 != 0 ? "Courier New" : flags & 2 != 0 ? "Times New Roman" : "Helvetica", size: 100)!
        if name.contains("Bold") || name.contains("Black") { font = manager.convert(font, toHaveTrait: .boldFontMask) }
        if flags & 64 != 0 || name.contains("Italic") || name.contains("Oblique") { font = manager.convert(font, toHaveTrait: .italicFontMask) }
        return font
    }
}

extension PDFPage {
    // Return a one-page document where `old`, found within `bounds`, reads `new`. Neither page nor file changes.
    // Throws when the result would be anything other than that single change.
    func replacing(_ old: String, in bounds: CGRect, with new: String, style: TextStyle? = nil) throws -> PDFDocument {
        _ = annotations.count
        let single = PDFDocument()
        guard let copy = copy() as? PDFPage else { throw TextProblem("This page cannot be copied.") }
        single.insert(copy, at: 0)
        guard let normal = single.dataRepresentation(), let before = PDFDocument(data: normal)?.page(at: 0)?.string else {
            throw TextProblem("This page cannot be read.")
        }
        var file = try PageFile(normal)
        let scan = try PageTextScan(file)
        let crop = self.bounds(for: .cropBox)

        // Find the glyphs of this line and put them in reading order.
        let area = bounds.insetBy(dx: -1, dy: -1)
        var line = scan.glyphs.filter { glyph in
            let show = scan.shows[glyph.show]
            return area.contains(CGPoint(x: glyph.x + glyph.width / 2, y: show.size * 0.25)
                .applying(show.matrix))
        }
        guard let first = line.first else {
            throw TextProblem("This text is part of an image or a reusable graphic.")
        }
        let direction = scan.shows[first.show].direction
        func along(_ point: CGPoint) -> Double { point.x * direction.dx + point.y * direction.dy }
        func across(_ point: CGPoint) -> Double { point.y * direction.dx - point.x * direction.dy }
        func end(_ glyph: PageGlyph) -> Double { along(glyph.at) + glyph.width * scan.shows[glyph.show].scale }
        for show in Set(line.map(\.show)).map({ scan.shows[$0] }) {
            guard !show.hidden else { throw TextProblem("This is the hidden text layer of a scan.") }
            guard !show.alternate else { throw TextProblem("This text carries a separate copy for accessibility.") }
            guard show.direction.dx * direction.dx + show.direction.dy * direction.dy > 0.9999 else {
                throw TextProblem("This line turns partway.")
            }
        }
        guard !file.objects.values.contains(where: { $0.head.dict?["ActualText"] != nil }) else {
            throw TextProblem("This text carries a separate copy for accessibility.")
        }
        line = line.enumerated().sorted { (along($0.element.at), $0.offset) < (along($1.element.at), $1.offset) }.map(\.element)

        // Pair each character with its glyph. PDFKit reports spaces for gaps that hold no glyph.
        let was = Array(old), now = Array(new.replacingOccurrences(of: "\n", with: " "))
        let rightToLeft = (old + new).unicodeScalars.contains { (0x590...0x8FF).contains($0.value) || (0xFB1D...0xFEFC).contains($0.value) }
        guard !rightToLeft else { throw TextProblem("Right-to-left text cannot be edited yet.") }
        let wanted = was.enumerated().flatMap { i, c in String(c).plainScalars.map { ($0, i) } }
        let drawn = line.enumerated().flatMap { i, g in g.text.plainScalars.map { ($0, i) } }
        var span = [ClosedRange<Int>?](repeating: nil, count: line.count)
        var i = 0, j = 0
        while i < wanted.count || j < drawn.count {
            let blankWanted = i < wanted.count && wanted[i].0.properties.isWhitespace
            let blankDrawn = j < drawn.count && drawn[j].0.properties.isWhitespace
            if i < wanted.count, j < drawn.count, wanted[i].0 == drawn[j].0 || (blankWanted && blankDrawn) {
                let known = span[drawn[j].1]
                span[drawn[j].1] = (known?.lowerBound ?? wanted[i].1)...wanted[i].1
                i += 1
                j += 1
            } else if blankWanted { i += 1 } else if blankDrawn { j += 1 } else {
                throw TextProblem("The letters on this line do not match its searchable text.")
            }
        }
        guard line.allSatisfy({ !$0.text.isEmpty }) else { throw TextProblem("Some letters on this line have no Unicode value.") }

        // Only touch what changed, so untouched letters keep their exact positions.
        var from = 0, to = was.count
        if style == nil {
            while from < min(was.count, now.count), was[from] == now[from] { from += 1 }
            while to > from, now.count - (was.count - to) > from, was[to - 1] == now[now.count - (was.count - to) - 1] { to -= 1 }
        }
        func keepLigaturesWhole() {
            for case let chars? in span where chars.count > 1 {
                if chars.contains(from) { from = chars.lowerBound }
                if chars.contains(to), chars.lowerBound < to { to = chars.upperBound + 1 }
            }
        }
        keepLigaturesWhole()
        var middle: [Character] { Array(now[from..<(now.count - (was.count - to))]) }
        func glyph(from character: Int) -> Int { span.firstIndex { ($0?.lowerBound ?? -1) >= character } ?? line.count }
        let host = line[min(line.count - 1, from < to && glyph(from: from) < line.count ? glyph(from: from) : max(0, glyph(from: from) - 1))].show
        let show = scan.shows[host]
        guard let font = scan.fonts[show.font], show.size != 0, show.scale > 0, show.stretch != 0 else {
            throw TextProblem("This line uses a font Weaver cannot read.")
        }

        // Lay out the new letters in the text space of the operator that will draw them.
        struct Piece { var font: String; var size: Double; var code: [UInt8]; var x: Double; var width: Double; var isNew = true }
        var pieces = [Piece]()
        var length = 0.0
        let size = show.size * Double(style?.scale ?? 1)
        let native = style?.font == nil && middle.allSatisfy { $0.isWhitespace || font.codes[String($0)] != nil }
        if native {
            for character in middle {
                guard let code = font.codes[character.isWhitespace ? " " : String(character)] else { length += size * 0.25 * show.stretch; continue }
                let gap = code == 32 && !font.wide ? show.wordSpacing : 0
                let width = (font.widths[code]! * size + show.spacing + gap) * show.stretch
                pieces.append(Piece(font: show.font, size: size, code: font.wide ? [UInt8(code >> 8), UInt8(code & 255)] : [UInt8(code)],
                                    x: length, width: width))
                length += width
            }
        } else {
            // Redraw whole words in an installed font, so one word never mixes two.
            while from > 0, !was[from - 1].isWhitespace { from -= 1 }
            while to < was.count, !was[to].isWhitespace { to += 1 }
            keepLigaturesWhole()
            let chosen = style?.font.flatMap { NSFont(name: $0, size: 100) } ?? font.installed()
            let text = CTLineCreateWithAttributedString(NSAttributedString(string: String(middle), attributes: [.font: chosen]))
            for run in CTLineGetGlyphRuns(text) as! [CTRun] {
                let attributes = CTRunGetAttributes(run) as! [NSAttributedString.Key: Any]
                if (attributes[.font] as? NSFont)?.fontName == "LastResort" { throw TextProblem("No installed font has every letter you typed.") }
            }
            let wide = CTLineGetTypographicBounds(text, nil, nil, nil)
            let data = NSMutableData()
            var box = CGRect(x: 0, y: 0, width: wide + 200, height: 300)
            let context = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &box, nil)!
            context.beginPDFPage(nil)
            context.textPosition = CGPoint(x: 100, y: 100)
            CTLineDraw(text, context)
            context.endPDFPage()
            context.closePDF()
            let sample = try PageFile(data as Data)
            let drawing = try PageTextScan(sample)
            guard drawing.glyphs.map(\.text).joined().visibleScalars.sorted() == String(middle).visibleScalars.sorted() else {
                throw TextProblem("No installed font can draw this text searchably.")
            }
            var names = [String: String]()
            var fonts = file.resolve(scan.resources["Font"])?.dict ?? [:]
            for name in Set(drawing.shows.map(\.font)) {
                var n = 1
                while fonts["Wv\(n)"] != nil { n += 1 }
                names[name] = "Wv\(n)"
                guard let source = sample.resolve(drawing.resources["Font"])?.dict?[name]?.ref else {
                    throw TextProblem("No installed font can draw this text searchably.")
                }
                fonts["Wv\(n)"] = .ref(file.add(source, from: sample))
            }
            var resources = scan.resources
            resources["Font"] = .dict(fonts)
            var page = file.objects[file.page]!.head.dict!
            page["Resources"] = .dict(resources)
            file.objects[file.page]!.head = .dict(page)
            for (i, glyph) in drawing.glyphs.enumerated() {
                let source = drawing.shows[glyph.show]
                let drawn = drawing.fonts[source.font]!
                let ratio = size / 100
                let own = size * source.size * source.scale / 100
                let gap = glyph.code == 32 && !drawn.wide ? show.wordSpacing : 0
                pieces.append(Piece(font: names[source.font]!, size: own,
                                    code: drawn.wide ? [UInt8(glyph.code >> 8), UInt8(glyph.code & 255)] : [UInt8(glyph.code)],
                                    x: ((glyph.at.x - 100) * ratio + Double(i) * show.spacing) * show.stretch,
                                    width: ((drawn.widths[glyph.code] ?? drawn.fallbackWidth) * own + show.spacing + gap) * show.stretch))
            }
            length = wide * size / 100 * show.stretch + Double(drawing.glyphs.count) * show.spacing * show.stretch
        }

        // Where the change starts and ends along the line, before and after.
        let a = glyph(from: from), b = max(a, glyph(from: to))
        func gapBefore(_ character: Int) -> Bool {
            character > 0 && character <= was.count && was[character - 1].isWhitespace && !span.contains { $0?.contains(character - 1) == true }
        }
        let start = a < line.count && (a < b || a == 0 || gapBefore(from)) ? along(line[a].at) : end(line[a - 1])
        let oldEnd = b < line.count && gapBefore(to) ? along(line[b].at) : b > a ? end(line[b - 1]) : start
        let newEnd = start + length * show.scale
        let shift = newEnd - oldEnd

        // Words that follow move along. A wide gap means another column, which stays put.
        let em = show.size * show.scale
        var moving = b, reach = oldEnd
        for k in b..<max(b, line.count) where line[k].text.visibleScalars.isEmpty == false {
            if along(line[k].at) - reach > em * 1.2 { break }
            reach = end(line[k])
            moving = k + 1
        }
        let right = (moving > b ? reach : oldEnd) + shift
        if !middle.isEmpty || moving > b {
            let baseline = across(first.at)
            let edge = CGPoint(x: right * direction.dx - baseline * direction.dy, y: right * direction.dy + baseline * direction.dx)
            guard crop.insetBy(dx: -1, dy: -1).contains(edge) else { throw TextProblem("The new text runs off the page.") }
            let own = Set(line[..<moving].map { [$0.at.x, $0.at.y] })
            let blocked = scan.glyphs.contains { other in
                let d = scan.shows[other.show].direction
                return d.dx * direction.dx + d.dy * direction.dy > 0.9999 && !other.text.visibleScalars.isEmpty
                    && !own.contains([other.at.x, other.at.y]) && abs(across(other.at) - baseline) < em * 0.5
                    && along(other.at) > reach - 1 && along(other.at) < right + em * 0.1
            }
            guard !blocked else { throw TextProblem("The new text would run into the text beside it.") }
        }

        // Rewrite each affected operator. The pen always ends where it used to, so later operators do not move.
        var content = scan.content
        let affected = Set(line[a..<moving].map(\.show) + [host])
        let paint = style?.color?.usingColorSpace(.sRGB)
        for index in affected.sorted(by: >) {
            let op = scan.shows[index]
            let origin = along(CGPoint(x: 0, y: 0).applying(op.matrix))
            let opFont = scan.fonts[op.font]!
            var row = [Piece]()
            var added = index != host
            func addNew() {
                guard !added else { return }
                added = true
                row += pieces.map { var piece = $0; piece.x += (start - origin) / op.scale; return piece }
            }
            for item in scan.glyphs where item.show == index {
                let k = line.firstIndex { $0.show == index && $0.x == item.x && $0.code == item.code }
                if let k, k >= b { addNew() }
                if let k, k >= a, k < b { continue }
                let moved = k.map { $0 >= b && $0 < moving } == true
                row.append(Piece(font: op.font, size: op.size,
                                 code: opFont.wide ? [UInt8(item.code >> 8), UInt8(item.code & 255)] : [UInt8(item.code)],
                                 x: item.x + (moved ? shift / op.scale : 0), width: item.width, isNew: false))
            }
            addNew()
            var output = "", pen = 0.0, open = false
            var current = (font: op.font, size: op.size, painted: false)
            func close() { if open { output += "] TJ "; open = false } }
            func move(to x: Double) {
                let step = -(x - pen) * 1000 / (current.size * op.stretch)
                if !open { output += "["; open = true }
                if abs(step) > 0.001 { output += decimal(step) + " " }
                pen = x
            }
            func set(_ font: String, _ size: Double, _ painted: Bool) {
                if font != current.font || size != current.size { close(); output += "/\(font) \(decimal(size)) Tf " }
                if painted != current.painted, let paint {
                    close()
                    output += painted ? "\(decimal(paint.redComponent)) \(decimal(paint.greenComponent)) \(decimal(paint.blueComponent)) rg "
                        : op.fill + " "
                }
                current = (font, size, painted)
            }
            for piece in row {
                set(piece.font, piece.size, piece.isNew && paint != nil)
                move(to: piece.x)
                output += PDFNode.string(piece.code).source + " "
                pen += piece.width
            }
            set(op.font, op.size, false)
            move(to: op.end)
            close()
            content.replaceSubrange(op.range, with: Array(output.utf8))
        }
        let stream = file.objects[file.page]!.head.dict!["Contents"]!.ref!
        file.objects[stream] = PageFile.Object(head: .dict([:]), stream: content)

        // Accept the result only if the page gained and lost exactly the letters asked for.
        guard let result = PDFDocument(data: file.data()), let after = result.page(at: 0)?.string else {
            throw TextProblem("The edited page could not be reopened.")
        }
        guard (before + new).visibleScalars.sorted() == (after + old).visibleScalars.sorted(),
              new.visibleScalars.isEmpty || String(String.UnicodeScalarView(after.visibleScalars))
                .contains(String(String.UnicodeScalarView(new.visibleScalars))) else {
            throw TextProblem("The edited page did not read back correctly.")
        }
        return result
    }
}
