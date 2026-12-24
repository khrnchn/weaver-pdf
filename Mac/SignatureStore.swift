import AppKit
import Security

struct Signature: Equatable, Codable {
    var strokes = [[CGPoint]]()
    var picture: CGImage?
    var shape: CGFloat             // Width over height.

    private enum Keys: CodingKey { case strokes, picture, shape }

    init(strokes: [[CGPoint]] = [], picture: CGImage? = nil, shape: CGFloat = 3) {
        self.strokes = strokes
        self.picture = picture
        self.shape = picture.map { CGFloat($0.width) / CGFloat($0.height) } ?? shape
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: Keys.self)
        strokes = try values.decode([[CGPoint]].self, forKey: .strokes)
        shape = try values.decode(CGFloat.self, forKey: .shape)
        if let data = try values.decodeIfPresent(Data.self, forKey: .picture) {
            guard let image = NSBitmapImageRep(data: data)?.cgImage else { throw CocoaError(.fileReadCorruptFile) }
            picture = image
        }
        guard shape.isFinite, shape > 0, picture != nil || strokes.contains(where: { $0.count > 1 }),
              strokes.allSatisfy({ $0.allSatisfy { (0...1).contains($0.x) && (0...1).contains($0.y) } }) else {
            throw CocoaError(.fileReadCorruptFile)
        }
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: Keys.self)
        try values.encode(strokes, forKey: .strokes)
        try values.encode(shape, forKey: .shape)
        try values.encodeIfPresent(picture.flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }, forKey: .picture)
    }
}

// Only an explicit opt-in writes the user's ink. Keep it out of preferences and PDF metadata.
enum SignatureStore {
    static let limit = 6
    static var service = "local.weaver.pdf.signature"
    private static func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account,
         kSecAttrSynchronizable as String: false]
    }

    private static func read(_ account: String) throws -> Data? {
        var request = query(account)
        request[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        try check(status)
        return item as? Data
    }

    // Up to version 0.1.1 there was one drawing, under a name of its own.
    static func load() throws -> [Signature] {
        if let data = try read("signatures") { return try JSONDecoder().decode([Signature].self, from: data) }
        guard let old = try read("drawing") else { return [] }
        return [Signature(strokes: try JSONDecoder().decode([[CGPoint]].self, from: old))]
    }

    static func save(_ signatures: [Signature]) throws {
        let data = try JSONEncoder().encode(signatures)
        _ = try JSONDecoder().decode([Signature].self, from: data)
        var item = query("signatures")
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let status = SecItemAdd(item as CFDictionary, nil)
        if status == errSecDuplicateItem {
            try check(SecItemUpdate(query("signatures") as CFDictionary, [kSecValueData as String: data] as CFDictionary))
        } else { try check(status) }
        // The new list holds the old drawing, unless it was just removed.
        let gone = SecItemDelete(query("drawing") as CFDictionary)
        if gone != errSecItemNotFound { try check(gone) }
    }

    static func removeAll() throws {
        for account in ["signatures", "drawing"] {
            let status = SecItemDelete(query(account) as CFDictionary)
            if status != errSecItemNotFound { try check(status) }
        }
    }

    private static func check(_ status: OSStatus) throws {
        if status != errSecSuccess { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }
}
