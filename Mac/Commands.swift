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
        let recent = NSMenu()
        recent.delegate = desk
        file.addItem(withTitle: "Open Recent", action: nil, keyEquivalent: "").submenu = recent
        add(file, "Create PDF from Images…", #selector(importImages))
        add(file, "Copy an IC…", #selector(copyCard))
        add(file, "Append PDFs…", #selector(combine), "o", [.command, .shift])
        add(file, "Extract Selected Pages…", #selector(extract), "e", [.command, .shift])
        add(file, "Split Before Selected Pages…", #selector(splitCopy))
        add(file, "Compress a Copy…", #selector(compressCopy))
        add(file, "Export Copy…", #selector(exportCopy), "s")
        add(file, "Export to Word…", #selector(exportWord))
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
        add(edit, "Duplicate", #selector(duplicatePicked), "d")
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
        add(menu, "Insert Blank Page", #selector(addBlank))
        add(menu, "Add Page Numbers", #selector(addNumbers))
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
        add(menu, "Arrow", #selector(arrowTool))
        add(menu, "Line", #selector(lineTool))
        add(menu, "Rectangle", #selector(boxTool))
        add(menu, "Palang…", #selector(palangTool))
        menu.addItem(.separator())
        add(menu, "Check Mark", #selector(tick))
        add(menu, "Cross", #selector(cross))
        add(menu, "Today’s Date", #selector(dateTool))
        add(menu, "Signature…", #selector(sign))
        add(menu, "Image…", #selector(addImage))
        menu.addItem(.separator())
        add(menu, "Redact", #selector(redact), "r", [.command, .shift])
        add(menu, "Redact All Matches", #selector(redactMatches))
        menu.addItem(.separator())
        add(menu, "Add to All Pages", #selector(repeatPicked))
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
        if action == #selector(duplicatePicked) || action == #selector(repeatPicked) {
            return available(action) && view.picked.flatMap(mark)?.lines.isEmpty == true
                && (action == #selector(duplicatePicked) || plan.pages.count > 1)
        }
        return available(action)
    }

    // Commands that need more than an open document, by their bit in weaver_commands. The others have bit 1.
    static let commandBits: [Selector: UInt32] = [
        #selector(choose): 0, #selector(importImages): 0, #selector(copyCard): 0, #selector(recognize): 2, #selector(editTool): 3, #selector(redact): 3, #selector(redactMatches): 16,
        #selector(note): 4, #selector(sign): 4, #selector(addImage): 4, #selector(tick): 4, #selector(cross): 4, #selector(dateTool): 4,
        #selector(highlight): 4, #selector(underline): 4, #selector(strikeout): 4, #selector(textTool): 4,
        #selector(penTool): 4, #selector(arrowTool): 4, #selector(lineTool): 4, #selector(addNumbers): 4, #selector(addBlank): 10, #selector(boxTool): 4, #selector(palangTool): 4, #selector(deletePicked): 5, #selector(editPicked): 5,
        #selector(duplicatePicked): 5, #selector(repeatPicked): 5,
        #selector(undo): 6, #selector(menuUndo): 6, #selector(redo): 7, #selector(menuRedo): 7,
        #selector(earlier): 8, #selector(later): 9, #selector(combine): 10, #selector(extract): 10, #selector(rotate): 10,
        #selector(removePage): 11, #selector(printPages): 12, #selector(splitCopy): 13,
        #selector(previousPage): 14, #selector(firstPage): 14, #selector(nextPage): 15, #selector(lastPage): 15,
        #selector(previousMatch): 16, #selector(nextMatch): 16, #selector(larger): 17, #selector(smaller): 18]

    var allowedCommands: UInt32 {
        let rows = targets, files = [source].compactMap { $0 } + plan.additions
        var now = core_state_Situation(
            busy: progressSheet != nil, open: source != nil, assembly: source?.allowsDocumentAssembly == true,
            changes: files.allSatisfy(\.allowsDocumentChanges), comments: files.allSatisfy(\.allowsCommenting),
            printing: files.allSatisfy(\.allowsPrinting), picked: view.picked != nil, undo: !history.isEmpty,
            redo: !future.isEmpty, found: !matches.isEmpty, pages: UInt64(plan.pages.count), index: UInt64(index),
            selected: UInt64(rows.count), first: UInt64(rows.first!), last: UInt64(rows.last!),
            zoom: view.scaleFactor, smallest: Self.minScale, largest: Self.maxScale)
        // A trap returns zero, which allows nothing.
        return weaver_commands(&now)
    }

    func available(_ action: Selector) -> Bool { allowedCommands >> (Self.commandBits[action] ?? 1) & 1 == 1 }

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
