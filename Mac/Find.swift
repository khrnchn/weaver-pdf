import PDFKit

extension Reader: NSSearchFieldDelegate, PDFDocumentDelegate {
    @objc func find() {
        view.finishEditing()
        finding = true
        refresh()
        root.layoutSubtreeIfNeeded()
        search.selectText(nil)
    }

    @objc func closeFind() {
        finding = false
        search.stringValue = ""
        resetSearch()
        window.makeFirstResponder(view)
        refresh()
    }

    func resetSearch() {
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(runSearch), object: nil)
        pendingQuery = nil
        searching = false
        resumeMatch = nil
        view.document?.cancelFindString()
        matches.removeAll()
        match = 0
        resultLabel.stringValue = ""
        view.highlightedSelections = nil
        view.clearSelection()
    }

    func controlTextDidChange(_ notification: Notification) {
        guard notification.object as? NSSearchField === search else { return }
        resetSearch()
        refresh()
        perform(#selector(runSearch), with: nil, afterDelay: 0.16)
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        if notification.object as? NSTextField === pageField { pageField.integerValue = index + 1 }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            if control === search { closeFind() }
            else { window.makeFirstResponder(view); refresh() }
            return true
        }
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            if control === pageField { jump() } else { submitSearch() }
            return true
        }
        return false
    }

    @objc func submitSearch() {
        if search.stringValue.isEmpty { resetSearch(); refresh() }
        else if !matches.isEmpty {
            if NSApp.currentEvent?.modifierFlags.contains(.shift) == true { previousMatch() }
            else { nextMatch() }
        } else if !searching { runSearch() }
    }

    @objc func runSearch() {
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(runSearch), object: nil)
        guard finding, let document = view.document, !search.stringValue.isEmpty else { return }
        resultLabel.stringValue = "Searching…"
        if document.isFinding {
            pendingQuery = search.stringValue
            return
        }
        pendingQuery = nil
        searching = true
        document.beginFindString(search.stringValue, withOptions: .caseInsensitive)
    }

    func didMatchString(_ instance: PDFSelection) {
        guard searching, instance.pages.first?.document === view.document else { return }
        matches.append(instance)
        if matches.count == 1 && resumeMatch == nil { showMatch() }
    }

    @objc func searchEnded(_ note: Notification) {
        guard let document = note.object as? PDFDocument, document === view.document else { return }
        if pendingQuery != nil {
            perform(#selector(runSearch), with: nil, afterDelay: 0)
        } else if searching {
            searching = false
            if let (row, place) = resumeMatch {
                resumeMatch = nil
                let rows = matches.map { UInt64($0.pages.first.map(document.index(for:)) ?? 0) }
                match = max(0, Int(weaver_match(rows, rows.count, UInt64(row), UInt64(place))))
                showMatch(scroll: false)
            } else { showMatch() }
        }
    }

    func showMatch(scroll: Bool = true) {
        defer { refresh() }
        guard !matches.isEmpty else { resultLabel.stringValue = "No matches"; return }
        resultLabel.stringValue = "\(match + 1) of \(matches.count)"
        let selection = matches[match]
        selection.color = NSColor.systemYellow.withAlphaComponent(0.5)
        view.highlightedSelections = [selection]
        view.setCurrentSelection(selection, animate: false)
        if scroll { view.scrollSelectionToVisible(nil) }
    }

    @objc func previousMatch() { advance(-1) }
    @objc func nextMatch() { advance(1) }
    func advance(_ step: Int) {
        guard !matches.isEmpty else { return }
        match = (match + step + matches.count) % matches.count
        showMatch()
    }
}
