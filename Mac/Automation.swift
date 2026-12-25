import Foundation
import PDFKit

struct UsageError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

// Blood writes its text into this buffer. Escaping grows a byte to at most six.
private func blood(_ input: Int, _ call: (UnsafeMutablePointer<UInt8>, Int) -> Int64) throws -> [UInt8] {
    var out = [UInt8](repeating: 0, count: input * 6 + 4096)
    let count = out.withUnsafeMutableBufferPointer { call($0.baseAddress!, $0.count) }
    guard blood_last_trap_code() == 0 else { throw UsageError("Weaver could not read the request.") }
    return Array(out.prefix(Int(count)))
}

// Nil means the arguments ask for the MCP server.
private func parse(_ arguments: [String]) throws -> Operation? {
    let bytes: [UInt8] = arguments.flatMap { Array($0.utf8) + [0] }
    let result = try blood(bytes.count) { weaver_cli(bytes, bytes.count, $0, $1) }
    if result.first == UInt8(ascii: "@") { return nil }
    guard result.first == UInt8(ascii: ">") else { throw UsageError(String(decoding: result, as: UTF8.self)) }
    return try JSONDecoder().decode(Operation.self, from: Data(result.dropFirst()))
}

struct Operation: Decodable {
    enum Kind: String, Decodable { case combine, extract, split, rotate, compress, images, word }
    let operation: Kind
    let inputs: [String]
    let output: String
    let pages: [Int]?

    init(_ args: [String]) throws {
        self = try parse(["--cli"] + args)!
    }

    func run(directory: URL? = nil) throws -> String {
        func resolve(_ name: String) throws -> URL {
            let bytes = Array(name.utf8)
            let refusal = try blood(0) { weaver_name(bytes, bytes.count, directory != nil, $0, $1) }
            guard refusal.isEmpty else { throw UsageError(String(decoding: refusal, as: UTF8.self)) }
            guard let directory else { return URL(fileURLWithPath: name) }
            let url = directory.appendingPathComponent(name)
            guard (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true else {
                throw UsageError("Symbolic links are unavailable.")
            }
            return url
        }
        func read(_ url: URL) throws -> PDFDocument {
            guard let doc = PDFDocument(url: url), doc.pageCount > 0, !doc.isLocked,
                  doc.allowsDocumentAssembly else { throw FileProblem.unreadable(url.lastPathComponent) }
            opened.append(doc)
            return doc
        }
        var opened = [PDFDocument]()
        let destination = try resolve(output)
        let urls = try inputs.map(resolve)
        let kind = Array(operation.rawValue.utf8)
        let target = Array(destination.pathExtension.utf8)
        let extensions: [UInt8] = urls.flatMap { Array($0.pathExtension.utf8) + [0] }
        let regular = urls.map { UInt8((try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true ? 1 : 0) }
        var code: Int64 = 0
        let message = try blood(0) {
            code = weaver_files(kind, kind.count, target, target.count, FileManager.default.fileExists(atPath: destination.path),
                                extensions, extensions.count, regular, regular.count, pages != nil, $0, $1)
            return max(0, -code)
        }
        if code == 1 { throw FileProblem.invalidOutput }
        if code > 1 { throw FileProblem.unreadable(urls[Int(code) - 2].lastPathComponent) }
        guard message.isEmpty else { throw UsageError(String(decoding: message, as: UTF8.self)) }
        if operation == .word {
            let doc = try read(urls[0])
            guard doc.allowsCopying else { throw UsageError("This PDF does not allow its text to be copied.") }
            let result = try WordFile(try PDFOutput(doc).data)
            try result.write(to: destination)
            let pictured = result.pictured == 0 ? "" : ", \(result.pictured) kept as pictures"
            return "\(destination.lastPathComponent) · \(doc.pageCount) page\(doc.pageCount == 1 ? "" : "s")\(pictured), \(sizeLabel(result.data.count))" + opened.losses(in: nil)
        }
        let doc: PDFDocument
        switch operation {
        case .word: throw FileProblem.verification
        case .images: doc = try imagesToPDF(urls)
        case .compress: doc = try read(urls[0])
        case .extract, .rotate, .split, .combine:
            let source = try read(urls[0])
            let numbers = (pages ?? []).map(Int64.init)
            let refusal = try blood(0) {
                weaver_pages(kind, kind.count, UInt64(urls.count), numbers, numbers.count, UInt64(source.pageCount), $0, $1)
            }
            guard refusal.isEmpty else { throw UsageError(String(decoding: refusal, as: UTF8.self)) }
            var plan = Plan(count: source.pageCount)
            if operation == .combine {
                for url in urls.dropFirst() {
                    guard plan.append(try read(url)) else { throw FileProblem.unreadable(url.lastPathComponent) }
                }
            } else {
                let rows = IndexSet(pages!.map { $0 - 1 })
                if operation == .split {
                    guard let parts = plan.split(before: rows) else { throw FileProblem.verification }
                    return try writeParts(parts, of: source, to: destination) + opened.losses(in: nil)
                }
                if operation == .extract {
                    guard let subset = plan.extracting(rows) else { throw FileProblem.verification }
                    plan = subset
                } else {
                    for row in rows {
                        guard plan.apply(.rotate, at: row) else { throw FileProblem.verification }
                    }
                }
            }
            guard let rendered = plan.render(source) else { throw FileProblem.verification }
            doc = rendered
        }
        let result = try PDFOutput(doc, compress: operation == .compress)
        try result.write(to: destination)
        return "\(destination.lastPathComponent) · \(result.summary)" + opened.losses(in: result.data)
    }
}

enum LocalServer {
    static func serve(_ path: String) throws {
        let directory = URL(fileURLWithPath: path, isDirectory: true).resolvingSymlinksInPath()
        guard !path.isEmpty, try directory.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else {
            throw UsageError("Choose a directory for Weaver.")
        }
        while let line = readLine() {
            try autoreleasepool {
                guard var bytes = try respond(line, directory: directory) else { return }
                bytes.append(10)
                FileHandle.standardOutput.write(Data(bytes))
            }
        }
    }

    // Nil for a notification.
    static func respond(_ line: String, directory: URL) throws -> [UInt8]? {
        let request = Array(line.utf8)
        var reply = try blood(request.count) { weaver_mcp(request, request.count, $0, $1) }
        if reply.first == UInt8(ascii: ">") {
            let operation = try JSONDecoder().decode(Operation.self, from: Data(reply.dropFirst()))
            let text: [UInt8]
            var failed = false
            do {
                text = Array(try operation.run(directory: directory).utf8)
            } catch {
                text = Array(error.localizedDescription.utf8)
                failed = true
            }
            reply = try blood(request.count + text.count) {
                weaver_mcp_done(request, request.count, text, text.count, failed, $0, $1)
            }
        }
        return reply.isEmpty ? nil : reply
    }
}

func runAutomation(_ arguments: [String]) -> Never {
    do {
        if let operation = try parse(arguments) {
            print(try operation.run())
        } else {
            try LocalServer.serve(arguments[1])
        }
        exit(0)
    } catch {
        FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
        exit(1)
    }
}
