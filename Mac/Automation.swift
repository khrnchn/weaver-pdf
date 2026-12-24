import Foundation
import PDFKit

struct UsageError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

struct Operation: Decodable {
    enum Kind: String, Decodable, CaseIterable { case combine, extract, split, rotate, compress, images }
    let operation: Kind
    let inputs: [String]
    let output: String
    let pages: [Int]?

    static let usage = """
    Weaver --cli combine --output new.pdf a.pdf b.pdf [...]
    Weaver --cli extract|rotate --output new.pdf --pages 1,3 input.pdf
    Weaver --cli split --output part.pdf --pages 3,5 input.pdf
    Weaver --cli compress --output new.pdf input.pdf
    Weaver --cli images --output new.pdf a.png [b.jpg ...]
    Weaver --mcp DIRECTORY
    """

    init(_ args: [String]) throws {
        guard args.count >= 4, let kind = Kind(rawValue: args[0]), args[1] == "--output" else {
            throw UsageError(Self.usage)
        }
        operation = kind
        output = args[2]
        if args[3] == "--pages" {
            guard args.count >= 6 else { throw UsageError(Self.usage) }
            pages = try args[4].split(separator: ",", omittingEmptySubsequences: false).map {
                guard let value = Int($0) else { throw UsageError("Invalid page number.") }
                return value
            }
            inputs = Array(args.dropFirst(5))
        } else {
            pages = nil
            inputs = Array(args.dropFirst(3))
        }
    }

    func run(directory: URL? = nil) throws -> String {
        // MCP accepts plain file names in one explicitly chosen directory.
        func resolve(_ name: String) throws -> URL {
            guard !name.isEmpty, !name.contains("\0") else { throw UsageError("Invalid file name.") }
            guard let directory else { return URL(fileURLWithPath: name) }
            guard !name.contains("/"), !name.hasPrefix(".") else { throw UsageError("Use a file name in the selected directory.") }
            let url = directory.appendingPathComponent(name)
            guard (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true else {
                throw UsageError("Symbolic links are unavailable.")
            }
            return url
        }
        func read(_ url: URL) throws -> PDFDocument {
            guard let doc = PDFDocument(url: url), doc.pageCount > 0, !doc.isLocked,
                  doc.allowsDocumentAssembly else { throw FileProblem.unreadable(url.lastPathComponent) }
            return doc
        }
        let destination = try resolve(output)
        let urls = try inputs.map(resolve)
        guard let first = urls.first, destination.pathExtension.lowercased() == "pdf",
              !FileManager.default.fileExists(atPath: destination.path) else { throw FileProblem.invalidOutput }
        for url in urls {
            let allowed = operation == .images ? ["png", "jpg", "jpeg", "heic", "tif", "tiff"] : ["pdf"]
            guard allowed.contains(url.pathExtension.lowercased()),
                  (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else {
                throw FileProblem.unreadable(url.lastPathComponent)
            }
        }
        if ![.extract, .rotate, .split].contains(operation) && pages != nil { throw UsageError("Unexpected page list.") }
        if operation != .combine && operation != .images && urls.count != 1 { throw UsageError("Expected one input.") }
        let doc: PDFDocument
        switch operation {
        case .images: doc = try imagesToPDF(urls)
        case .compress: doc = try read(first)
        case .extract, .rotate, .split, .combine:
            let source = try read(first)
            var plan = Plan(count: source.pageCount)
            if operation == .combine {
                guard urls.count > 1 else { throw UsageError("Combine needs two or more PDFs.") }
                for url in urls.dropFirst() {
                    guard plan.append(try read(url)) else { throw FileProblem.unreadable(url.lastPathComponent) }
                }
            } else {
                guard let pages, !pages.isEmpty, pages.allSatisfy({ $0 > 0 && $0 <= source.pageCount }),
                      Set(pages).count == pages.count else { throw UsageError("Choose distinct page numbers in range.") }
                let rows = IndexSet(pages.map { $0 - 1 })
                if operation == .split {
                    guard let parts = plan.split(before: rows) else {
                        throw UsageError("Choose starting pages after page 1.")
                    }
                    return try writeParts(parts, of: source, to: destination)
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
        return "\(destination.lastPathComponent) · \(result.summary)"
    }
}

enum LocalServer {
    typealias JSON = [String: Any]
    static let tool: JSON = [
        "name": "weaver_pdf",
        "description": "Create a new PDF in the chosen directory. Plain filenames only. Pages are one-based, extracted in document order. Rotate turns selected pages clockwise. Split starts a new file at each listed page and writes output-1.pdf, output-2.pdf and so on. Compression is lossy.",
        "inputSchema": [
            "type": "object", "required": ["operation", "inputs", "output"], "additionalProperties": false,
            "properties": [
                "operation": ["type": "string", "enum": Operation.Kind.allCases.map(\.rawValue)],
                "inputs": ["type": "array", "items": ["type": "string"], "minItems": 1],
                "output": ["type": "string"],
                "pages": ["type": "array", "items": ["type": "integer", "minimum": 1], "uniqueItems": true]
            ] as JSON
        ] as JSON
    ]

    static func serve(_ path: String) throws {
        let directory = URL(fileURLWithPath: path, isDirectory: true).resolvingSymlinksInPath()
        guard !path.isEmpty, try directory.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else {
            throw UsageError("Choose a directory for Weaver.")
        }
        while let line = readLine() {
            try autoreleasepool {
                guard let reply = respond(line, directory: directory) else { return }
                var bytes = try JSONSerialization.data(withJSONObject: reply)
                bytes.append(10)
                FileHandle.standardOutput.write(bytes)
            }
        }
    }

    static func respond(_ line: String, directory: URL) -> JSON? {
        var reply: JSON = ["jsonrpc": "2.0", "id": NSNull()]
        func failure(_ code: Int, _ message: String) -> JSON {
            reply["error"] = ["code": code, "message": message] as JSON
            return reply
        }
        guard let value = try? JSONSerialization.jsonObject(with: Data(line.utf8)) else {
            return failure(-32700, "Parse error")
        }
        guard let request = value as? JSON, request["jsonrpc"] as? String == "2.0",
              let method = request["method"] as? String else { return failure(-32600, "Invalid request") }
        guard let id = request["id"] else { return nil }
        guard id is String || id is Int else { return failure(-32600, "Invalid id") }
        reply["id"] = id
        let params = request["params"] as? JSON
        switch method {
        case "initialize":
            let version = params?["protocolVersion"] as? String ?? ""
            let supported = ["2024-11-05", "2025-03-26", "2025-06-18", "2025-11-25"]
            reply["result"] = ["protocolVersion": supported.contains(version) ? version : supported.last!,
                               "capabilities": ["tools": JSON()],
                               "serverInfo": ["name": "weaver", "version": "0.1.0"]] as JSON
        case "ping": reply["result"] = JSON()
        case "tools/list": reply["result"] = ["tools": [tool]]
        case "tools/call":
            guard params?["name"] as? String == "weaver_pdf", let args = params?["arguments"] as? JSON,
                  Set(args.keys).isSubset(of: ["operation","inputs","output","pages"]),
                  let data = try? JSONSerialization.data(withJSONObject: args),
                  let operation = try? JSONDecoder().decode(Operation.self, from: data) else {
                return failure(-32602, "Invalid tool or arguments")
            }
            do {
                let output = try operation.run(directory: directory)
                reply["result"] = ["content": [["type": "text", "text": output]]]
            } catch {
                reply["result"] = ["isError": true, "content": [["type": "text", "text": error.localizedDescription]]] as JSON
            }
        default: return failure(-32601, "Method not found")
        }
        return reply
    }
}

func runAutomation(_ arguments: [String]) -> Never {
    do {
        if arguments.first == "--mcp" {
            guard arguments.count == 2 else { throw UsageError(Operation.usage) }
            try LocalServer.serve(arguments[1])
        } else {
            print(try Operation(Array(arguments.dropFirst())).run())
        }
        exit(0)
    } catch {
        FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
        exit(1)
    }
}
