import PDFKit

extension Reader: NSMenuItemValidation {
    func installMenus() {
        let main = NSMenu()
        func menu(_ title: String) -> NSMenu {
            let result = NSMenu(title: title)
            main.addItem(withTitle: "", action: nil, keyEquivalent: "").submenu = result
            return result
        }
        let app = menu("Weaver")
        app.addItem(withTitle: "Quit Weaver", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let file = menu("File")
        add(file, "Open PDF…", #selector(choose), "o")
        add(file, "Create PDF from Images…", #selector(importImages))
        add(file, "Append PDFs…", #selector(combine), "o", [.command, .shift])
        add(file, "Extract Selected Pages…", #selector(extract), "e", [.command, .shift])
        add(file, "Export Compressed Copy…", #selector(compressCopy))
        add(file, "Export Copy…", #selector(exportCopy), "s")
        file.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        let edit = menu("Edit")
        add(edit, "Undo", #selector(menuUndo), "z")
        add(edit, "Redo", #selector(menuRedo), "z", [.shift, .command])
        edit.addItem(.separator())
        for (title, action, key) in [("Cut", #selector(NSText.cut(_:)), "x"),
                                     ("Copy", #selector(NSText.copy(_:)), "c"),
                                     ("Paste", #selector(NSText.paste(_:)), "v"),
                                     ("Select All", #selector(NSText.selectAll(_:)), "a")] {
            edit.addItem(withTitle: title, action: action, keyEquivalent: key)
        }
        edit.addItem(.separator())
        add(edit, "Find…", #selector(find), "f")
        add(edit, "Find Next", #selector(nextMatch), "g")
        add(edit, "Find Previous", #selector(previousMatch), "g", [.shift, .command])
        let display = menu("View")
        add(display, "Thumbnails", #selector(toggleRail), "1", [.command, .option])
        zoomItems(display)
        let go = menu("Go")
        add(go, "Go to Page…", #selector(focusPage), "l")
        add(go, "Previous Page", #selector(previousPage), "[")
        add(go, "Next Page", #selector(nextPage), "]")
        add(go, "First Page", #selector(firstPage), "[", [.option, .command])
        add(go, "Last Page", #selector(lastPage), "]", [.option, .command])
        pageItems(menu("Pages"))
        markupItems(menu("Markup"))
        NSApp.mainMenu = main
    }

    func add(_ menu: NSMenu, _ title: String, _ action: Selector, _ key: String = "",
             _ modifiers: NSEvent.ModifierFlags = .command) {
        let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
        item.target = self
        item.keyEquivalentModifierMask = modifiers
    }

    func zoomItems(_ menu: NSMenu) {
        add(menu, "Zoom In", #selector(larger), "=")
        add(menu, "Zoom Out", #selector(smaller), "-")
        add(menu, "Fit Page", #selector(fit), "0")
    }

    func pageItems(_ menu: NSMenu) {
        add(menu, "Rotate Clockwise", #selector(rotate), "r")
        add(menu, "Move Page Earlier", #selector(earlier), "[", [.command, .shift])
        add(menu, "Move Page Later", #selector(later), "]", [.command, .shift])
        add(menu, "Remove Page", #selector(removePage), "\u{8}")
    }

    @objc func more() {
        let menu = NSMenu()
        add(menu, "Export Compressed Copy…", #selector(compressCopy))
        add(menu, "Append PDFs…", #selector(combine))
        add(menu, "Extract Selected Pages…", #selector(extract))
        menu.addItem(.separator())
        pageItems(menu)
        menu.addItem(.separator())
        markupItems(menu)
        if buttons[#selector(undo)]!.isHidden {
            menu.addItem(.separator())
            add(menu, "Undo", #selector(undo), "z")
            add(menu, "Redo", #selector(redo), "z", [.command, .shift])
        }
        if scale.isHidden {
            menu.addItem(.separator())
            zoomItems(menu)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: 31), in: buttons[#selector(more)])
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        guard let action = menuItem.action else { return false }
        if action == #selector(toggleRail) { menuItem.state = showRail ? .on : .off }
        if window.firstResponder is NSTextView {
            if action == #selector(removePage) { return false }
            if action == #selector(menuUndo) { return window.firstResponder?.undoManager?.canUndo == true }
            if action == #selector(menuRedo) { return window.firstResponder?.undoManager?.canRedo == true }
        }
        return available(action)
    }

    func available(_ action: Selector) -> Bool {
        if action == #selector(choose) || action == #selector(importImages) { return true }
        guard let source else { return false }
        switch action {
        case #selector(markupMenu), #selector(note), #selector(sign), #selector(highlight):
            let allowed = source.allowsDocumentAssembly && source.allowsCommenting &&
                plan.additions.allSatisfy { $0.allowsCommenting }
            return allowed && (action != #selector(highlight) || view.currentSelection?.string?.isEmpty == false)
        case #selector(undo), #selector(menuUndo): return !history.isEmpty
        case #selector(redo), #selector(menuRedo): return !future.isEmpty
        case #selector(earlier): return source.allowsDocumentAssembly && index > 0
        case #selector(later): return source.allowsDocumentAssembly && index + 1 < plan.pages.count
        case #selector(combine), #selector(extract), #selector(rotate): return source.allowsDocumentAssembly
        case #selector(removePage): return source.allowsDocumentAssembly && plan.pages.count > 1
        case #selector(previousPage), #selector(firstPage): return index > 0
        case #selector(nextPage), #selector(lastPage): return index + 1 < plan.pages.count
        case #selector(previousMatch), #selector(nextMatch): return !matches.isEmpty
        case #selector(larger): return view.canZoomIn
        case #selector(smaller): return view.canZoomOut
        default: return true
        }
    }

    @objc func toggleRail() { showRail.toggle(); refresh() }
    @objc func focusPage() { pageField.selectText(nil) }
    @objc func jump() {
        guard let page = Int(pageField.stringValue), page > 0, page <= plan.pages.count else {
            NSSound.beep()
            focusPage()
            return
        }
        navigate(page - 1)
    }
    func navigate(_ number: Int) {
        guard let page = view.document?.page(at: number) else { return }
        window.makeFirstResponder(view)
        view.go(to: page)
        refresh()
    }
    @objc func previousPage() { navigate(index - 1) }
    @objc func nextPage() { navigate(index + 1) }
    @objc func firstPage() { navigate(0) }
    @objc func lastPage() { navigate(plan.pages.count - 1) }
}
