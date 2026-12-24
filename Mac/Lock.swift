import PDFKit

enum LockProblem: LocalizedError {
    case emptyPassword, unusablePassword, alreadyLocked, failed

    var errorDescription: String? {
        switch self {
        case .emptyPassword: return "Type a password."
        case .unusablePassword: return "This password has a character that PDF readers cannot accept. Try another one."
        case .alreadyLocked: return "This PDF already has a password."
        case .failed: return "Weaver could not lock this PDF. No file was written."
        }
    }
}

// The two forms of a password that readers look for.
func passwordForms(_ password: String) throws -> (standard: String, apple: String) {
    // SASLprep, which the PDF standard asks for: odd spaces become plain ones, invisible marks go, and
    // characters that look alike become the same.
    var scalars = String.UnicodeScalarView()
    for c in password.unicodeScalars {
        switch c.value {
        case 0xAD, 0x34F, 0x1806, 0x180B...0x180D, 0x200B...0x200D, 0x2060, 0xFE00...0xFE0F, 0xFEFF: continue
        default: scalars.append(c.properties.generalCategory == .spaceSeparator ? " " : c)
        }
    }
    let standard = String(scalars).precomposedStringWithCompatibilityMapping
    for c in standard.unicodeScalars {
        switch c.properties.generalCategory {
        case .control, .format, .lineSeparator, .paragraphSeparator, .privateUse, .surrogate, .unassigned: throw LockProblem.unusablePassword
        default: break
        }
    }
    // PDFKit, and so Preview, splits accents from their letters instead. It also repeats a character once for each
    // UTF-16 unit in it, so an emoji counts twice.
    let typed = password as NSString
    let parts = (0..<typed.length).map { typed.substring(with: typed.rangeOfComposedCharacterSequence(at: $0)) }
    let ignored = CharacterSet(charactersIn: "\u{AD}\u{34F}\u{1806}\u{180B}\u{180C}\u{180D}\u{200B}\u{200C}\u{200D}\u{2060}\u{FEFF}").union(CharacterSet(charactersIn: "\u{FE00}"..."\u{FE0F}"))
    let apple = parts.filter { !$0.unicodeScalars.allSatisfy(ignored.contains) }.joined().decomposedStringWithCompatibilityMapping
    guard !standard.isEmpty, !apple.isEmpty else { throw LockProblem.emptyPassword }
    return (standard, apple)
}

// A copy that needs the password to open. Works on finished bytes, since saving again would undo repairs to checkboxes.
func locked(_ data: Data, password: String) throws -> Data {
    guard let open = PDFDocument(data: data) else { throw LockProblem.failed }
    guard !open.isEncrypted else { throw LockProblem.alreadyLocked }
    let forms = try passwordForms(password)
    let owner = Array(forms.standard.utf8), user = Array(forms.apple.utf8)
    var random = [UInt8](repeating: 0, count: 64)
    guard SecRandomCopyBytes(kSecRandomDefault, random.count, &random) == errSecSuccess else { throw LockProblem.failed }
    var state: UInt32 = 0, count: UInt64 = 0
    let bytes = data.withUnsafeBytes {
        weaver_lock($0.bindMemory(to: UInt8.self).baseAddress, $0.count, owner, owner.count, user, user.count, random, random.count, &state, &count)
    }
    guard blood_last_trap_code() == 0, let bytes else { throw state == 2 ? LockProblem.alreadyLocked : .failed }
    let result = Data(bytesNoCopy: bytes, count: Int(count), deallocator: .free)
    guard count > 0, let check = PDFDocument(data: result), check.isLocked, !check.unlock(withPassword: ""), !check.unlock(withPassword: UUID().uuidString),
          check.unlock(withPassword: password), check.pageCount == open.pageCount else { throw LockProblem.failed }
    for i in 0..<open.pageCount {
        guard let before = open.page(at: i), let after = check.page(at: i), before.string == after.string,
              before.formValues == after.formValues else { throw LockProblem.failed }
    }
    return result
}
