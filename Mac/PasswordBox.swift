import AppKit

// Under the save panel: an offer to lock the copy. Typed twice, since nobody can recover it.
final class PasswordBox: NSView {
    let use = NSButton(checkboxWithTitle: "Require a password to open", target: nil, action: nil)
    let first = NSSecureTextField(), second = NSSecureTextField()

    init(on: Bool, width: CGFloat) {
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: 44))
        widthAnchor.constraint(equalToConstant: width).isActive = true
        heightAnchor.constraint(equalToConstant: 44).isActive = true
        use.state = on ? .on : .off
        use.target = self
        use.action = #selector(change)
        use.frame = NSRect(x: 14, y: 12, width: 200, height: 20)
        for (i, field) in [first, second].enumerated() {
            field.placeholderString = ["Password", "Repeat it"][i]
            field.setAccessibilityLabel(["Password", "Repeat the password"][i])
            field.frame = NSRect(x: width - 226 + CGFloat(i) * 108, y: 10, width: 102, height: 24)
            addSubview(field)
        }
        first.nextKeyView = second
        addSubview(use)
        change()
    }
    required init?(coder: NSCoder) { fatalError() }

    @objc func change() {
        for field in [first, second] { field.isHidden = use.state == .off }
        if use.state == .on { window?.makeFirstResponder(first) }
    }

    var password: String? { use.state == .on ? first.stringValue : nil }
    var problem: String? {
        guard let password else { return nil }
        if password.isEmpty { return "Type a password, or turn off “\(use.title)”." }
        return password == second.stringValue ? nil : "The two passwords are different. Type them again."
    }
}
