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
        app.addItem(withTitle: "About Weaver", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: "Hide Weaver", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
            .keyEquivalentModifierMask = [.command, .option]
        app.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: "Quit Weaver", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let file = menu("File")
        add(file, "Open PDF…", #selector(choose), "o")
        add(file, "Create PDF from Images…", #selector(importImages))
        add(file, "Append PDFs…", #selector(combine), "o", [.command, .shift])
        add(file, "Extract Selected Pages…", #selector(extract), "e", [.command, .shift])
        add(file, "Split Before Selected Pages…", #selector(splitCopy))
        add(file, "Compress a Copy…", #selector(compressCopy))
        add(file, "Export Copy…", #selector(exportCopy), "s")
        file.addItem(.separator())
        add(file, "Print…", #selector(printPages), "p")
        file.addItem(.separator())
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
        display.addItem(.separator())
        display.addItem(withTitle: "Enter Full Screen", action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f")
            .keyEquivalentModifierMask = [.command, .control]
        let go = menu("Go")
        add(go, "Go to Page…", #selector(focusPage), "l")
        add(go, "Previous Page", #selector(previousPage), "[")
        add(go, "Next Page", #selector(nextPage), "]")
        add(go, "First Page", #selector(firstPage), "[", [.option, .command])
        add(go, "Last Page", #selector(lastPage), "]", [.option, .command])
        pageItems(menu("Pages"))
        markupItems(menu("Markup"))
        let windows = menu("Window")
        windows.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windows.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        NSApp.windowsMenu = windows
        NSApp.mainMenu = main
    }

    func add(_ menu: NSMenu, _ title: String, _ action: Selector, _ key: String = "",
             _ modifiers: NSEvent.ModifierFlags = .command) {
        let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
        item.target = self
        item.keyEquivalentModifierMask = modifiers
    }

    func zoomItems(_ menu: NSMenu) {
        add(menu, "Zoom In", #selector(larger), "+")
        // Accept ⌘= too, since + needs Shift on most keyboards.
        add(menu, "Zoom In", #selector(larger), "=")
        menu.items.last?.isHidden = true
        menu.items.last?.allowsKeyEquivalentWhenHidden = true
        add(menu, "Zoom Out", #selector(smaller), "-")
        add(menu, "Actual Size", #selector(actualSize), "1")
        add(menu, "Fit Page", #selector(fit), "0")
        add(menu, "Fit Width", #selector(fitWidth), "2")
    }

    func pageItems(_ menu: NSMenu) {
        add(menu, "Rotate Clockwise", #selector(rotate), "r")
        add(menu, "Move Page Earlier", #selector(earlier), "[", [.command, .shift])
        add(menu, "Move Page Later", #selector(later), "]", [.command, .shift])
        add(menu, "Remove Page", #selector(removePage), "\u{8}")
        menu.addItem(.separator())
        add(menu, "Recognize Text in Scans", #selector(recognize))
    }

    func markupItems(_ menu: NSMenu) {
        add(menu, "Edit Text", #selector(editTool), "t", [.command, .option])
        add(menu, "Text Box", #selector(textTool), "t", [.command, .shift])
        menu.addItem(.separator())
        add(menu, "Highlight", #selector(highlight), "h", [.command, .shift])
        add(menu, "Underline", #selector(underline), "u", [.command, .shift])
        add(menu, "Strikeout", #selector(strikeout))
        menu.addItem(.separator())
        add(menu, "Note", #selector(note), "n", [.command, .shift])
        add(menu, "Draw", #selector(penTool), "d", [.command, .shift])
        add(menu, "Rectangle", #selector(boxTool))
        menu.addItem(.separator())
        add(menu, "Check Mark", #selector(tick))
        add(menu, "Cross", #selector(cross))
        add(menu, "Today’s Date", #selector(dateTool))
        add(menu, "Signature…", #selector(sign))
        menu.addItem(.separator())
        add(menu, "Delete Annotation", #selector(deletePicked))
    }

    @objc func more() {
        let menu = NSMenu()
        for action in overflow { add(menu, buttons[action]!.title, action) }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: 50), in: buttons[#selector(more)])
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        guard let action = menuItem.action else { return false }
        if action == #selector(toggleRail) { menuItem.state = showRail ? .on : .off }
        let count = source == nil ? 1 : targets.count
        let pages = count == 1 ? "Page" : "\(count) Pages"
        switch action {
        case #selector(rotate): menuItem.title = count == 1 ? "Rotate Clockwise" : "Rotate \(pages) Clockwise"
        case #selector(earlier): menuItem.title = "Move \(pages) Earlier"
        case #selector(later): menuItem.title = "Move \(pages) Later"
        case #selector(removePage): menuItem.title = "Remove \(pages)"
        default: break
        }
        if window.firstResponder is NSTextView {
            if action == #selector(removePage) { return false }
            if action == #selector(menuUndo) { return window.firstResponder?.undoManager?.canUndo == true }
            if action == #selector(menuRedo) { return window.firstResponder?.undoManager?.canRedo == true }
        }
        return available(action)
    }

    func available(_ action: Selector) -> Bool {
        // A progress sheet stops clicks but not shortcuts, and its result belongs to the document as it was.
        if progressSheet != nil { return false }
        if action == #selector(choose) || action == #selector(importImages) { return true }
        guard let source else { return false }
        switch action {
        case #selector(recognize): return source.allowsDocumentChanges && plan.additions.allSatisfy(\.allowsDocumentChanges)
        case #selector(editTool) where !source.allowsDocumentChanges || !plan.additions.allSatisfy(\.allowsDocumentChanges):
            return false
        case #selector(note), #selector(sign), #selector(tick), #selector(cross), #selector(dateTool), #selector(highlight), #selector(underline), #selector(strikeout),
             #selector(textTool), #selector(editTool), #selector(penTool), #selector(boxTool):
            return source.allowsDocumentAssembly && source.allowsCommenting &&
                plan.additions.allSatisfy { $0.allowsCommenting }
        case #selector(deletePicked), #selector(editPicked): return view.picked != nil
        case #selector(undo), #selector(menuUndo): return !history.isEmpty
        case #selector(redo), #selector(menuRedo): return !future.isEmpty
        case #selector(earlier): return source.allowsDocumentAssembly && targets != IndexSet(integersIn: 0..<targets.count)
        case #selector(later):
            let count = plan.pages.count
            return source.allowsDocumentAssembly && targets != IndexSet(integersIn: (count - targets.count)..<count)
        case #selector(combine), #selector(extract), #selector(rotate): return source.allowsDocumentAssembly
        case #selector(removePage): return source.allowsDocumentAssembly && targets.count < plan.pages.count
        case #selector(printPages): return source.allowsPrinting && plan.additions.allSatisfy { $0.allowsPrinting }
        case #selector(splitCopy): return source.allowsDocumentAssembly && plan.pages.count > 1
        case #selector(previousPage), #selector(firstPage): return index > 0
        case #selector(nextPage), #selector(lastPage): return index + 1 < plan.pages.count
        case #selector(previousMatch), #selector(nextMatch): return !matches.isEmpty
        case #selector(larger): return view.scaleFactor < Self.maxScale
        case #selector(smaller): return view.scaleFactor > Self.minScale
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
        if fitMode == .page { applyFit() }
        refresh()
    }
    @objc func previousPage() { navigate(index - 1) }
    @objc func nextPage() { navigate(index + 1) }
    @objc func firstPage() { navigate(0) }
    @objc func lastPage() { navigate(plan.pages.count - 1) }
}
