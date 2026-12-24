import Foundation

// A second reader for the files Quartz and Weaver write, so tests do not judge core/pdf.blood by its own reading.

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
