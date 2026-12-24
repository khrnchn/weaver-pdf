import Foundation
import Security

// Only an explicit opt-in writes the user's ink. Keep it out of preferences and PDF metadata.
enum SignatureStore {
    typealias Drawing = [[CGPoint]]
    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "local.weaver.pdf.signature",
         kSecAttrAccount as String: "drawing",
         kSecAttrSynchronizable as String: false]
    }

    static func decode(_ data: Data) throws -> Drawing {
        let drawing = try JSONDecoder().decode(Drawing.self, from: data)
        guard drawing.contains(where: { $0.count > 1 }),
              drawing.allSatisfy({ $0.allSatisfy { (0...1).contains($0.x) && (0...1).contains($0.y) } }) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return drawing
    }

    static func load() throws -> Drawing? {
        var request = query
        request[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        try check(status)
        guard let bytes = item as? Data else { throw CocoaError(.fileReadCorruptFile) }
        return try decode(bytes)
    }

    static func save(_ drawing: Drawing) throws {
        let data = try JSONEncoder().encode(drawing)
        _ = try decode(data)
        let update = [kSecValueData as String: data]
        var item = query
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let status = SecItemAdd(item as CFDictionary, nil)
        if status == errSecDuplicateItem { try check(SecItemUpdate(query as CFDictionary, update as CFDictionary)) }
        else { try check(status) }
    }

    static func remove() throws {
        let status = SecItemDelete(query as CFDictionary)
        if status != errSecItemNotFound { try check(status) }
    }

    private static func check(_ status: OSStatus) throws {
        if status != errSecSuccess { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }
}
