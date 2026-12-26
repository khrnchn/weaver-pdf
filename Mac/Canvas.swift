import PDFKit

enum Tool {
    case select, text, edit, highlight, underline, strikeout, note, pen, arrow, line, box, sign, tick, cross, date, redact, palang

    var kind: Markup.Kind? {
        switch self {
        case .select: return nil
        case .text, .edit, .date: return .text
        case .highlight: return .highlight
        case .underline: return .underline
        case .strikeout: return .strikeout
        case .note: return .note
        case .pen, .arrow, .line: return .pen
        case .box: return .box
        case .redact: return .redact
        case .palang: return .palang
        case .sign: return .signature
        case .tick, .cross: return .check
        }
    }

    var hint: String {
        switch self {
        case .select: return ""
        case .text: return "Click or drag to add text"
        case .edit: return "Click a line to retype it"
        case .highlight, .underline, .strikeout: return "Drag across text"
        case .note: return "Click to add a note"
        case .pen: return "Draw on the page"
        case .arrow: return "Drag to where it points · Shift keeps it straight"
        case .line: return "Drag a line · Shift keeps it straight"
        case .box: return "Drag a rectangle"
        case .palang: return "Drag over the card, or click it"
        case .redact: return "Drag over what to remove · Esc when done"
        case .tick, .cross: return "Click a box · Esc when done"
        case .date: return "Click a line or box for today’s date"
        case .sign: return "Click to sign · Esc to cancel"
        }
    }
}

// Something on the page that can be moved: a Weaver mark, or an annotation already in the file.
struct Pick: Equatable {
    enum Target: Equatable { case mark(UUID), original(Int) }
    var row: Int
    var target: Target
}

final class PageText: NSTextView {
    var finish: (() -> Void)?
    override func cancelOperation(_ sender: Any?) { finish?() }
}

final class Overlay: NSView {
    weak var canvas: DocumentView?
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === self ? nil : hit
    }
    override func draw(_ dirtyRect: NSRect) { canvas?.drawOverlay() }
}

final class DocumentView: PDFView, NSTextViewDelegate, NSPopoverDelegate {
    private enum Drag {
        case move(CGRect, NSPoint)
        case resize(CGRect, corner: Int32)
        case band(PDFPage, NSPoint)
        case ink(PDFPage, [CGPoint])
        case text(NSPoint)
    }
    private struct Session {
        var mark: Markup
        var row: Int
        var original: Markup?
        var covered: String?
        var line: CGRect?              // Bounds of the page text being replaced.
        var plain: Markup?             // How that text looked before any restyling.
        var minimumWidth: CGFloat?
        var imported: Pick?
        var restyled: Bool {
            guard let plain else { return false }
            return mark.font != plain.font || mark.size != plain.size || mark.color != plain.color
        }
    }

    weak var reader: Reader?
    let overlay = Overlay()
    private(set) var field: PageText?
    private var popover: NSPopover?
    private var session: Session?
    private var drag: Drag?
    private var pointer = NSPoint.zero
    private var draggedRect: CGRect?
    // PDFKit draws a new or moved annotation blurred at first, which flickers, so the overlay draws a mark while it moves.
    private(set) var lifted: (mark: Markup, page: PDFPage)?
    private var hoverPoint: NSPoint?
    private var hoverArea: NSTrackingArea?
    var picked: Pick? {
        didSet {
            overlay.needsDisplay = true
            if picked != oldValue { reader?.refresh() }
        }
    }
    var editingMark: Markup? { session?.mark }
    var replacing: Bool { session?.line != nil }

    var rules: (page: PDFPage, rules: PageRules)?
    private var typing: PDFAnnotation?
    var full: (text: NSTextView, string: String)? { didSet { overlay.needsDisplay = true } }
    private var fieldFocus: PDFAnnotation? { didSet { overlay.needsDisplay = true } }

    func installOverlay() {
        overlay.canvas = self
        overlay.frame = bounds
        overlay.autoresizingMask = [.width, .height]
        addSubview(overlay)
        let beforeCommit = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, 1_999_999) { [weak self] _, _ in
            self?.sharpenMarks()
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), beforeCommit, .commonModes)
        NotificationCenter.default.addObserver(self, selector: #selector(moved),
                                               name: NSView.boundsDidChangeNotification, object: nil)
    }

    // PDFKit draws each annotation in a layer of its own at one pixel per point, then stretches it with the zoom.
    // Runs just before Core Animation shows a frame, since PDFKit makes these layers whenever it likes.
    func sharpenMarks() {
        guard let layer, let window else { return }
        let page = scaleFactor * window.backingScaleFactor
        func visit(_ layer: CALayer) {
            if String(describing: type(of: layer)) == "PDFPageLayerAnnotationEffect" {
                // Hold back page-sized marks at high zoom to about 64 MB each.
                let area = max(1, layer.bounds.width * layer.bounds.height)
                let scale = max(1, min(page, sqrt(16_000_000 / area)))
                if abs(layer.contentsScale - scale) > 0.01 {
                    layer.contentsScale = scale
                    layer.setNeedsDisplay()
                }
                return
            }
            layer.sublayers?.forEach(visit)
        }
        visit(layer)
    }

    func trackStamp(_ enabled: Bool) {
        if let hoverArea { removeTrackingArea(hoverArea) }
        hoverArea = nil
        hoverPoint = nil
        if enabled, let window {
            let area = NSTrackingArea(rect: .zero, options: [.inVisibleRect, .activeInKeyWindow,
                                      .mouseEnteredAndExited, .mouseMoved], owner: self)
            addTrackingArea(area)
            hoverArea = area
            hoverPoint = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        }
        overlay.needsDisplay = true
    }

    override func mouseEntered(with event: NSEvent) {
        guard let hoverArea, event.trackingArea === hoverArea else { super.mouseEntered(with: event); return }
        mouseMoved(with: event)
    }

    override func mouseMoved(with event: NSEvent) {
        guard hoverArea != nil else {
            super.mouseMoved(with: event)
            if reader?.tool == .select { cursor(at: convert(event.locationInWindow, from: nil))?.set() }
            return
        }
        hoverPoint = convert(event.locationInWindow, from: nil)
        overlay.needsDisplay = true
        (stampPreview == nil ? NSCursor.arrow : NSCursor.crosshair).set()
    }

    override func mouseExited(with event: NSEvent) {
        guard let hoverArea, event.trackingArea === hoverArea else { super.mouseExited(with: event); return }
        hoverPoint = nil
        overlay.needsDisplay = true
    }

    var stampPreview: (PDFPage, Markup)? {
        guard let point = hoverPoint, bounds.contains(point),
              let page = page(for: point, nearest: false), let mark = stampMark(at: point, on: page) else { return nil }
        return (page, mark)
    }

    @objc func moved(_ note: Notification) {
        // Only the page's scroll view. The text editor's own views also post this while laying out.
        guard let clip = note.object as? NSClipView, clip === documentView?.enclosingScrollView?.contentView else { return }
        placeField()
        overlay.needsDisplay = true
    }

    // MARK: Picking

    func originals(on page: PDFPage) -> [PDFAnnotation] {
        page.annotations.filter { !($0 is MarkAnnotation) && $0.type != "Popup" }
    }

    // Deleted annotations are missing from the live page, so match by order among those that remain.
    private func position(of annotation: PDFAnnotation, row: Int, page: PDFPage) -> Int? {
        guard let reader, let order = originals(on: page).firstIndex(where: { $0 === annotation }) else { return nil }
        let remaining = reader.originalPositions(row)
        return remaining.indices.contains(order) ? remaining[order] : nil
    }

    func annotation(for pick: Pick) -> PDFAnnotation? {
        guard let reader, let page = document?.page(at: pick.row) else { return nil }
        switch pick.target {
        case let .mark(id): return page.annotations.first { ($0 as? MarkAnnotation)?.mark?.id == id }
        case let .original(i):
            let list = originals(on: page)
            guard let order = reader.originalPositions(pick.row).firstIndex(of: i), list.indices.contains(order) else { return nil }
            return list[order]
        }
    }

    func hit(_ point: NSPoint, textMarks: Bool = false) -> Pick? {
        guard let reader, reader.available(#selector(Reader.note)), let document,
              let page = page(for: point, nearest: false) else { return nil }
        let p = convert(point, to: page)
        let row = document.index(for: page)
        let slack = 4 / scaleFactor
        for item in page.annotations.reversed() {
            let near = item.bounds.insetBy(dx: -slack, dy: -slack)
            guard near.contains(p) else { continue }
            // Its trimmed edges lie over the lines next to it.
            if let mark = (item as? MarkAnnotation)?.mark, mark.trimTop + mark.trimBottom > 0, !mark.fillArea(item.bounds).contains(p) { continue }
            let type = item.type ?? ""
            if ["Highlight", "Underline", "StrikeOut"].contains(type) != textMarks { continue }
            // An unfilled rectangle should not block the page content inside it.
            if type == "Square", item.interiorColor == nil, picked.flatMap(annotation) !== item,
               item.bounds.insetBy(dx: 6 / scaleFactor, dy: 6 / scaleFactor).contains(p) { continue }
            if let mark = (item as? MarkAnnotation)?.mark, mark.kind == .palang, picked.flatMap(annotation) !== item, !mark.palangHolds(p, slack: slack) { continue }
            if let mark = (item as? MarkAnnotation)?.mark { return Pick(row: row, target: .mark(mark.id)) }
            guard textMarks || ["Text", "FreeText", "Ink", "Square", "Circle", "Stamp"].contains(type),
                  let i = position(of: item, row: row, page: page) else { continue }
            return Pick(row: row, target: .original(i))
        }
        return nil
    }

    // The corner of the picked mark whose handle is under a point.
    func corner(at point: NSPoint) -> Int32? {
        guard let picked, let frame = pickedFrame, reader?.mark(picked)?.resizable == true else { return nil }
        let corner = weaver_handle(core_Cell(frame), point.x, point.y)
        return blood_last_trap_code() == 0 && corner >= 0 ? corner : nil
    }

    func cursor(at point: NSPoint) -> NSCursor? {
        if let corner = corner(at: point) {
            let places: [NSCursor.FrameResizePosition] = [.bottomLeft, .bottomRight, .topRight, .topLeft]
            return .frameResize(position: places[Int(corner)], directions: .all)
        }
        return hit(point) == nil ? nil : .openHand
    }

    // Dragging with Option leaves the original and moves a copy.
    private func copies(_ event: NSEvent) -> Bool {
        event.modifierFlags.contains(.option) && picked.flatMap { reader?.mark($0) }?.lines.isEmpty == true
    }

    var pickedInSight: Bool { pickedFrame.map { bounds.contains(CGPoint(x: $0.midX, y: $0.midY)) } ?? false }

    private var pickedFrame: CGRect? {
        guard let picked, let page = document?.page(at: picked.row), let item = annotation(for: picked) else { return nil }
        // Ink annotations are larger than their mark, to hold the line's thickness.
        return convert(draggedRect ?? (item as? MarkAnnotation)?.mark?.rect ?? item.bounds, from: page)
    }

    // MARK: Mouse

    override func mouseDown(with event: NSEvent) {
        guard let reader else { super.mouseDown(with: event); return }
        finishEditing()
        fieldFocus = nil
        window?.makeFirstResponder(self)
        let point = convert(event.locationInWindow, from: nil)
        pointer = point
        if reader.tool == .select {
            if let corner = corner(at: point), let frame = pickedFrame {
                drag = .resize(frame, corner: corner)
                cursor(at: point)?.set()
                return
            }
            if let pick = hit(point) {
                picked = pick
                if event.clickCount == 2 { editPicked() } else if let frame = pickedFrame {
                    drag = .move(frame, point)
                    NSCursor.closedHand.set()
                }
                return
            }
            picked = nil
            trackText(event, from: point)
            return
        }
        guard let page = page(for: point, nearest: false) else { return }
        // Reopen text added earlier instead of stacking another box on it.
        if reader.tool == .edit || reader.tool == .text, let pick = hit(point),
           annotation(for: pick)?.type == "FreeText" {
            picked = pick
            editPicked()
            return
        }
        switch reader.tool {
        case .select: break
        case .highlight, .underline, .strikeout: trackText(event, from: point)
        case .text, .box, .redact, .palang: drag = .band(page, point)
        case .pen, .arrow, .line: drag = .ink(page, [convert(point, to: page)])
        case .edit: retype(at: point, on: page)
        case .note: addNote(at: point, on: page)
        case .date:
            var (mark, _) = placed(newText(on: page), at: point, on: page)
            mark.text = reader.today(boxes: mark.cells)
            if mark.cells == 0 { mark.rect = placed(mark, at: point, on: page).0.rect }
            reader.insert(mark, row: document!.index(for: page))
        case .tick, .cross:
            if let mark = stampMark(at: point, on: page) { reader.insert(mark, row: document!.index(for: page), pick: false) }
        case .sign:
            if let mark = stampMark(at: point, on: page) {
                reader.insert(mark, row: document!.index(for: page))
            }
        }
    }

    // PDFView may track the whole drag inside mouseDown or deliver separate events. Handle both.
    private func trackText(_ event: NSEvent, from point: NSPoint) {
        drag = .text(point)
        super.mouseDown(with: event)
        // With the button already up, PDFView has consumed the mouse-up and none will arrive here.
        if NSEvent.pressedMouseButtons & 1 == 0 || currentSelection?.string?.isEmpty == false { finishText() }
    }

    private func finishText() {
        guard case let .text(start)? = drag else { return }
        drag = nil
        guard let reader else { return }
        if currentSelection?.string?.isEmpty == false {
            if let kind = reader.tool.kind { reader.markText(kind) }
        } else if reader.tool == .select, let pick = hit(start, textMarks: true) {
            picked = pick
        }
        if let page = page(for: start, nearest: false), let row = document?.index(for: page),
           page.formWidgets.contains(where: { $0.bounds.contains(convert(start, to: page)) }) { reader.captureForms(row: row) }
        reader.refresh()
    }

    override func mouseDragged(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        pointer = point
        switch drag {
        case nil: super.mouseDragged(with: event)
        case .text: super.mouseDragged(with: event)
        case .band: break
        case let .ink(page, points):
            let here = convert(point, to: page)
            if let reader, reader.tool != .pen {
                var out = [Double](repeating: 0, count: 10)
                let used = weaver_arrow(points[0].x, points[0].y, here.x, here.y, reader.size(.pen), reader.tool == .arrow, event.modifierFlags.contains(.shift), &out, out.count)
                guard blood_last_trap_code() == 0, used > 0 else { return }
                drag = .ink(page, stride(from: 0, to: Int(used), by: 2).map { CGPoint(x: out[$0], y: out[$0 + 1]) })
            } else { drag = .ink(page, points + [here]) }
        case let .move(frame, start):
            guard hypot(point.x - start.x, point.y - start.y) > 2 || draggedRect != nil else { return }
            (copies(event) ? NSCursor.dragCopy : NSCursor.closedHand).set()
            preview(frame.offsetBy(dx: point.x - start.x, dy: point.y - start.y))
        case let .resize(frame, corner):
            let keep = picked.flatMap { reader?.mark($0) }?.keepsShape == true
            let next = weaver_resize(core_Cell(frame), corner, point.x, point.y, keep)
            guard blood_last_trap_code() == 0 else { return }
            preview(CGRect(next))
        }
        overlay.needsDisplay = true
    }

    private func preview(_ frame: CGRect) {
        guard let picked, let page = document?.page(at: picked.row), let item = annotation(for: picked) else { return }
        let rect = convert(frame, to: page)
        draggedRect = rect
        if var mark = (item as? MarkAnnotation)?.mark {
            mark.rect = rect
            lifted = (mark, page)
            guard item.shouldDisplay else { return }
            item.shouldDisplay = false
        } else { item.bounds = rect }
        annotationsChanged(on: page)
    }

    override func mouseUp(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        pointer = point
        guard let reader, let drag else { super.mouseUp(with: event); return }
        if case .text = drag {
            super.mouseUp(with: event)
            finishText()
            return
        }
        self.drag = nil
        defer { overlay.needsDisplay = true }
        switch drag {
        case .text: break
        case .move, .resize:
            guard let picked, let rect = draggedRect, let page = document?.page(at: picked.row) else { return }
            draggedRect = nil
            var destination = picked.row
            var final = rect
            if case .move = drag, case .mark = picked.target, let other = self.page(for: point, nearest: false), other !== page {
                final = convert(convert(rect, from: page), to: other)
                destination = document!.index(for: other)
            }
            if case .move = drag, copies(event), var mark = reader.mark(picked) {
                reader.sync(picked.row)
                mark.id = UUID()
                mark.rect = reader.clamped(final, to: document!.page(at: destination)!)
                reader.insert(mark, row: destination)
            } else { reader.setRect(picked, final, on: destination) }
            lifted = nil
            cursor(at: point)?.set()
        case let .band(page, start):
            let frame = CGRect(x: min(start.x, point.x), y: min(start.y, point.y),
                               width: abs(point.x - start.x), height: abs(point.y - start.y))
            let dragged = frame.width > 12 && frame.height > 12
            if reader.tool == .box || reader.tool == .redact {
                guard reader.tool == .redact ? frame.width > 3 && frame.height > 3 : dragged else { return }
                var mark = reader.newMark(reader.tool.kind!, rect: convert(frame, to: page))
                mark.rect = mark.rect.intersection(page.bounds(for: .cropBox))
                reader.insert(mark, row: document!.index(for: page), pick: mark.kind == .box)
            } else if reader.tool == .palang {
                let crop = page.bounds(for: .cropBox), turn = (page.rotation % 360 + 360) % 360, p = convert(start, to: page)
                var mark = reader.newMark(.palang, rect: dragged ? convert(frame, to: page).intersection(crop) : CGRect(weaver_card(p.x, p.y, core_Cell(crop), Int32(turn))))
                guard blood_last_trap_code() == 0 else { return }
                mark.turn = turn
                mark.text = reader.purpose
                reader.insert(mark, row: document!.index(for: page))
            } else { addText(dragged ? frame : nil, at: start, on: page) }
        case let .ink(page, drawn):
            guard drawn.count > 1 else { return }
            var points = reader.tool == .pen ? smoothed(drawn) : drawn
            let frame = points.withUnsafeMutableBytes { weaver_drawn($0.baseAddress!.assumingMemoryBound(to: Double.self), $0.count / 8) }
            guard blood_last_trap_code() == 0 else { return }
            var mark = reader.newMark(.pen, rect: CGRect(frame))
            // PDFKit rounds a stroke's corners, which bends an arrow. Pairs of points stay straight.
            mark.strokes = reader.tool == .arrow ? zip(points, points.dropFirst()).map { [$0, $1] } : [points]
            reader.insert(mark, row: document!.index(for: page), pick: false)
        }
    }

    override func setCursorFor(_ area: PDFAreaOfInterest) {
        guard let reader, let window else { super.setCursorFor(area); return }
        let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        switch reader.tool {
        case .select: if let cursor = cursor(at: point) { cursor.set() } else { super.setCursorFor(area) }
        case .highlight, .underline, .strikeout, .edit: NSCursor.iBeam.set()
        default: NSCursor.crosshair.set()
        }
    }

    override func scrollWheel(with event: NSEvent) {
        guard event.modifierFlags.contains(.command) else { super.scrollWheel(with: event); return }
        reader?.zoom(to: scaleFactor * pow(1.01, event.scrollingDeltaY), at: convert(event.locationInWindow, from: nil))
    }

    override func magnify(with event: NSEvent) {
        reader?.zoom(to: scaleFactor * (1 + event.magnification), at: convert(event.locationInWindow, from: nil))
    }

    // MARK: Keyboard

    override func keyDown(with event: NSEvent) {
        guard let reader else { super.keyDown(with: event); return }
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if event.keyCode == 53 {
            if picked != nil { picked = nil }
            else if reader.tool != .select { reader.use(.select) }
            else if reader.finding { reader.closeFind() }
            return
        }
        if let picked {
            let steps: [UInt16: CGPoint] = [123: CGPoint(x: -1, y: 0), 124: CGPoint(x: 1, y: 0),
                                            125: CGPoint(x: 0, y: -1), 126: CGPoint(x: 0, y: 1)]
            if event.keyCode == 51 || event.keyCode == 117, flags.isEmpty { reader.deletePicked(); return }
            if event.keyCode == 36 { editPicked(); return }
            if let step = steps[event.keyCode], flags.isSubset(of: .shift),
               let page = document?.page(at: picked.row), let frame = pickedFrame {
                let distance = (flags == .shift ? 10 : 1) * scaleFactor
                reader.setRect(picked, convert(frame.offsetBy(dx: step.x * distance, dy: step.y * distance), to: page),
                               on: picked.row)
                return
            }
        }
        guard flags.isEmpty else { super.keyDown(with: event); return }
        switch event.keyCode {
        case 123, 116: reader.previousPage()
        case 124, 121: reader.nextPage()
        case 115: reader.firstPage()
        case 119: reader.lastPage()
        default: super.keyDown(with: event)
        }
    }

    // MARK: Form fields

    // The text field being typed in, or the button or list that Tab reached.
    var focusedField: PDFAnnotation? {
        guard let input = window?.firstResponder as? NSView, input !== self, let pages = documentView,
              input.isDescendant(of: pages) else { return window?.firstResponder === self ? fieldFocus : nil }
        let point = convert(NSPoint(x: input.bounds.midX, y: input.bounds.midY), from: input)
        guard let page = page(for: point, nearest: true) else { return nil }
        return page.formWidgets.first { $0.bounds.contains(convert(point, to: page)) }
    }

    func leaveField() { fieldFocus = nil }

    func formKey(_ event: NSEvent) -> Bool {
        guard let reader, reader.tool == .select, field == nil, document != nil,
              event.modifierFlags.isDisjoint(with: [.command, .control, .option]) else { return false }
        // PDFKit closes the field being typed in when it first shows another page. Open it again.
        if let window, window.firstResponder === window, let typing, let page = typing.page, page.document === document,
           bounds.contains(convert(typing.bounds, from: page)) {
            press(typing)
            (window.firstResponder as? NSTextView)?.moveToEndOfDocument(nil)
        }
        let current = focusedField
        typing = current?.widgetFieldType == .text ? current : nil
        guard current != nil || window?.firstResponder === self else { return false }
        if event.keyCode == 48 { return moveField(from: current, by: event.modifierFlags.contains(.shift) ? -1 : 1) }
        guard let current, current === fieldFocus else { return false }
        switch event.keyCode {
        case 53: fieldFocus = nil
        case 36, 49, 125:
            if current.widgetFieldType == .choice {
                choiceMenu()?.popUp(positioning: nil, at: convert(current.bounds, from: current.page!).origin, in: self)
            } else if event.keyCode != 125 { press(current) } else { return false }
        default: return false
        }
        return true
    }

    private func moveField(from current: PDFAnnotation?, by step: Int) -> Bool {
        guard let document, let reader else { return false }
        var row = current?.page.map(document.index(for:)) ?? reader.index
        var stops = document.page(at: row)?.fieldStops ?? []
        var next = current.flatMap { field in stops.firstIndex { $0 === field } }.map { $0 + step } ?? (step > 0 ? 0 : stops.count - 1)
        while !stops.indices.contains(next) {
            row += step
            guard let page = document.page(at: max(0, row)), row >= 0 else {
                guard current != nil else { return false }
                fieldFocus = nil
                window?.makeFirstResponder(self)
                if step > 0 { window?.selectKeyView(following: self) } else { window?.selectKeyView(preceding: self) }
                return true
            }
            stops = page.fieldStops
            next = step > 0 ? 0 : stops.count - 1
        }
        let field = stops[next], page = document.page(at: row)!
        window?.makeFirstResponder(self)
        picked = nil
        if !bounds.insetBy(dx: 0, dy: 20).contains(convert(field.bounds, from: page)) {
            go(to: field.bounds.insetBy(dx: 0, dy: -60), on: page)
        }
        typing = field.widgetFieldType == .text ? field : nil
        if field.widgetFieldType == .text { fieldFocus = nil; press(field) } else {
            fieldFocus = field
            NSAccessibility.post(element: self, notification: .announcementRequested, userInfo: [
                .announcement: "\(field.fieldName ?? "Field"), \(field.isFilledField ? "filled" : "empty")",
                .priority: NSAccessibilityPriorityLevel.high.rawValue])
        }
        return true
    }

    // Let PDFKit act on a field as if it were clicked, so groups and repeated names stay in step.
    private func press(_ field: PDFAnnotation) {
        guard let page = field.page, let window else { return }
        let place = convert(convert(CGPoint(x: field.bounds.midX, y: field.bounds.midY), from: page), to: nil)
        func event(_ type: NSEvent.EventType) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: place, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        // PDFView may collect the mouse-up itself while handling the mouse-down.
        NSApp.postEvent(event(.leftMouseUp), atStart: true)
        super.mouseDown(with: event(.leftMouseDown))
        if let up = NSApp.nextEvent(matching: .leftMouseUp, until: nil, inMode: .default, dequeue: true) { super.mouseUp(with: up) }
        reader?.captureForms(row: document!.index(for: page))
        overlay.needsDisplay = true
    }

    func choiceMenu() -> NSMenu? {
        guard let field = focusedField, field.widgetFieldType == .choice else { return nil }
        let menu = NSMenu()
        for choice in field.choices ?? [] {
            let item = menu.addItem(withTitle: choice, action: #selector(choose), keyEquivalent: "")
            item.target = self
            item.state = field.widgetStringValue == choice ? .on : .off
        }
        return menu
    }

    @objc private func choose(_ item: NSMenuItem) {
        guard let field = focusedField, let page = field.page else { return }
        field.widgetStringValue = item.title
        annotationsChanged(on: page)
        reader?.captureForms(row: document!.index(for: page))
        overlay.needsDisplay = true
    }

    // MARK: Adding and editing

    private func addText(_ frame: CGRect?, at point: NSPoint, on page: PDFPage) {
        var mark = newText(on: page)
        var minimum: CGFloat?
        if let frame { mark.rect = convert(frame, to: page) } else { (mark, minimum) = placed(mark, at: point, on: page) }
        begin(Session(mark: mark, row: document!.index(for: page), minimumWidth: minimum))
    }

    private func retype(at point: NSPoint, on page: PDFPage) {
        guard let reader, let line = page.selectionForLine(at: convert(point, to: page)),
              let text = line.string?.trimmingCharacters(in: .newlines), !text.isEmpty else { NSSound.beep(); return }
        let bounds = line.bounds(for: page)
        let style = line.attributedString?.attributes(at: 0, effectiveRange: nil) ?? [:]
        let font = style[.font] as? NSFont
        var mark = reader.newMark(.text, rect: bounds.insetBy(dx: -Markup.textInset, dy: -Markup.textInset))
        mark.turn = (page.rotation % 360 + 360) % 360
        mark.text = text
        mark.size = font?.pointSize ?? max(6, bounds.height / 1.2)
        mark.font = font?.fontName ?? "Helvetica"
        mark.color = (style[.foregroundColor] as? NSColor)?.usingColorSpace(.sRGB) ?? .black
        mark.fill = paperColor(beside: bounds, on: page)
        var width = mark.turn % 180 == 0 ? mark.rect.width : mark.rect.height
        // The words of a scan are part of its picture, so new ones go on top and must look like them.
        let row = document!.index(for: page)
        if let source = reader.source, let own = reader.plan.sourcePage(row, in: source) {
            do { _ = try own.replacing(text, in: bounds, with: "") }
            catch where error.localizedDescription == TextProblem.hidden {
                if let look = own.scannedLook(text, at: bounds, serif: mark.font.contains("Times")), mark.turn == 0, let font = NSFont(name: look.font, size: look.size) {
                    (mark.font, mark.size) = (look.font, look.size)
                    width = look.ink.width + Markup.textInset * 2
                    let top = look.base + NSLayoutManager().defaultBaselineOffset(for: font) + Markup.textInset, height = mark.textSize(width: 100_000).height
                    mark.rect = CGRect(x: look.ink.minX - Markup.textInset, y: top - height, width: width, height: height)
                    mark.trimTop = max(0, top - look.ink.maxY - 1) / look.size
                    mark.trimBottom = max(0, look.ink.minY - 1 - mark.rect.minY) / look.size
                }
            } catch {}
        }
        begin(Session(mark: mark, row: document!.index(for: page), covered: text, line: bounds, plain: mark, minimumWidth: width))
    }

    private func paperColor(beside rect: CGRect, on page: PDFPage) -> NSColor {
        guard let copy = page.copy() as? PDFPage else { return .white }
        copy.rotation = 0
        let box = copy.bounds(for: .cropBox)
        let ratio = min(1, 1024 / max(1, box.width, box.height))
        let image = copy.thumbnail(of: CGSize(width: box.width * ratio, height: box.height * ratio), for: .cropBox)
        guard let data = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: data) else { return .white }
        let x = Int((rect.minX - 3 - box.minX) / box.width * CGFloat(bitmap.pixelsWide))
        let y = Int((box.maxY - rect.midY) / box.height * CGFloat(bitmap.pixelsHigh))
        return bitmap.colorAt(x: min(max(0, x), bitmap.pixelsWide - 1), y: min(max(0, y), bitmap.pixelsHigh - 1))?
            .usingColorSpace(.sRGB) ?? .white
    }

    private func addNote(at point: NSPoint, on page: PDFPage) {
        guard let reader else { return }
        let p = convert(point, to: page)
        let mark = reader.newMark(.note, rect: reader.clamped(CGRect(x: p.x - 12, y: p.y - 12, width: 24, height: 24), to: page))
        begin(Session(mark: mark, row: document!.index(for: page)))
    }

    private func stampMark(at point: NSPoint, on page: PDFPage) -> Markup? {
        guard let reader else { return nil }
        let turn = (page.rotation % 360 + 360) % 360
        let strokes = reader.tool == .tick ? Reader.tickStrokes : reader.tool == .cross ? Reader.crossStrokes : reader.signature?.strokes ?? []
        let picture = reader.tool == .sign ? reader.signature?.picture : nil
        guard !strokes.isEmpty || picture != nil else { return nil }
        let p = convert(point, to: page), signing = reader.tool == .sign
        let rules = signing ? PageRules() : lines(on: page) ?? PageRules()
        let frame = weaver_stamp(rules.level, rules.level.count, rules.upright, rules.upright.count, p.x, p.y,
                                 core_Cell(page.bounds(for: .cropBox)), Int32(turn),
                                 signing ? reader.signature?.shape ?? 3 : 0)
        guard blood_last_trap_code() == 0 else { return nil }
        var mark = reader.newMark(signing ? .signature : .check, rect: CGRect(frame))
        mark.strokes = strokes
        mark.picture = picture
        if picture != nil { mark.turn = turn }
        for i in strokes.indices {
            let status = mark.strokes[i].withUnsafeMutableBytes {
                weaver_turn($0.baseAddress?.assumingMemoryBound(to: Double.self), $0.count / 8, Int32(turn))
            }
            guard status == 0, blood_last_trap_code() == 0 else { return nil }
        }
        return mark
    }

    func editPicked() {
        guard let picked, let reader else { return }
        if let mark = reader.mark(picked) {
            if mark.kind == .palang { reader.editPalang(picked, mark); return }
            guard mark.kind == .text || mark.kind == .note else { return }
            begin(Session(mark: mark, row: picked.row, original: mark))
        } else if let item = annotation(for: picked), ["Text", "FreeText"].contains(item.type ?? "") {
            let kind: Markup.Kind = item.type == "Text" ? .note : .text
            var mark = reader.newMark(kind, rect: item.bounds)
            mark.text = item.contents ?? ""
            mark.size = item.font?.pointSize ?? 12
            mark.font = item.font?.fontName ?? "Helvetica"
            mark.color = kind == .note ? item.color : (item.fontColor ?? .black)
            if kind == .text && item.color.alphaComponent > 0 { mark.fill = item.color }
            mark.turn = item.page?.rotation ?? 0
            item.shouldDisplay = false
            begin(Session(mark: mark, row: picked.row, original: mark, imported: picked))
        }
    }

    private func begin(_ value: Session) {
        finishEditing()
        guard let page = document?.page(at: value.row) else { return }
        picked = nil
        session = value
        if value.mark.kind == .note {
            if value.original == nil { page.addAnnotation(value.mark.annotation()); annotationsChanged(on: page) }
            showPopover(value.mark.text, editable: true, row: value.row, rect: value.mark.rect)
            return
        }
        for item in page.annotations where (item as? MarkAnnotation)?.mark?.id == value.mark.id { page.removeAnnotation(item) }
        annotationsChanged(on: page)
        let text = PageText(frame: .zero)
        text.isRichText = false
        text.allowsUndo = true
        text.delegate = self
        text.finish = { [weak self] in self?.finishEditing() }
        text.textContainer?.lineFragmentPadding = 0
        text.isVerticallyResizable = false
        text.drawsBackground = value.mark.fill != nil && value.mark.trimTop + value.mark.trimBottom == 0
        text.backgroundColor = value.mark.fill ?? .clear
        text.string = value.mark.text
        text.setAccessibilityLabel("Text on page")
        overlay.addSubview(text)
        field = text
        grow()
        window?.makeFirstResponder(text)
        if value.covered == nil { text.setSelectedRange(NSRange(location: (text.string as NSString).length, length: 0)) }
        else { text.selectAll(nil) }
        reader?.refresh()
    }

    private func showPopover(_ string: String, editable: Bool, row: Int, rect: CGRect) {
        guard let page = document?.page(at: row) else { return }
        let text = PageText(frame: NSRect(x: 0, y: 0, width: 230, height: 110))
        text.isRichText = false
        text.allowsUndo = true
        text.isEditable = editable
        text.font = .systemFont(ofSize: 13)
        text.textContainerInset = NSSize(width: 8, height: 10)
        text.drawsBackground = false
        text.string = string
        text.autoresizingMask = [.width]
        text.finish = { [weak self] in self?.finishEditing() }
        text.setAccessibilityLabel("Note text")
        let scroll = NSScrollView(frame: text.frame)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = text
        let controller = NSViewController()
        controller.view = scroll
        let popover = NSPopover()
        popover.contentViewController = controller
        popover.behavior = .transient
        popover.animates = false
        popover.delegate = self
        self.popover = popover
        field = text
        popover.show(relativeTo: convert(rect, from: page), of: self, preferredEdge: .maxX)
        text.window?.makeFirstResponder(text)
    }

    func popoverDidClose(_ notification: Notification) {
        if notification.object as? NSPopover === popover { finishEditing() }
    }

    func textView(_ textView: NSTextView, shouldChangeTextIn range: NSRange, replacementString text: String?) -> Bool {
        guard let cells = session?.mark.cells, cells > 0, let text else { return true }
        let count = (textView.string as NSString).replacingCharacters(in: range, with: text).count
        guard count > cells || text.contains("\n") else { return true }
        if count > cells { NSSound.beep() }
        return false
    }

    // Page text and character boxes are a single line, so Return finishes them. Text boxes still take new lines.
    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard session?.line != nil || (session?.mark.cells ?? 0) > 0, selector == #selector(NSResponder.insertNewline(_:)) else { return false }
        finishEditing()
        return true
    }

    func textDidChange(_ notification: Notification) {
        guard let field, session != nil else { return }
        session!.mark.text = field.string
        grow()
    }

    // Keep the upper left corner still while the box grows with its text.
    private func grow() {
        guard var value = session, value.mark.kind == .text, let page = document?.page(at: value.row) else { return }
        if value.mark.cells > 0 { placeField(); return }
        let frame = convert(value.mark.rect, from: page)
        let edge = convert(page.bounds(for: .cropBox), from: page).maxX
        var width = frame.width / scaleFactor
        if let least = value.minimumWidth {
            width = max(least, min(value.mark.textSize(width: 100_000).width, max(least, (edge - frame.minX) / scaleFactor)))
        }
        let needed = value.mark.textSize(width: width).height
        let height = value.minimumWidth == nil ? max(needed, frame.height / scaleFactor) : needed
        value.mark.rect = convert(CGRect(x: frame.minX, y: frame.maxY - height * scaleFactor,
                                         width: width * scaleFactor, height: height * scaleFactor), to: page)
        session = value
        placeField()
    }

    func placeField() {
        guard popover == nil, let field, let value = session, let page = document?.page(at: value.row) else { return }
        let style = value.mark.attributes(scale: scaleFactor)
        field.font = style[.font] as? NSFont
        field.textColor = value.mark.color
        field.insertionPointColor = value.mark.color
        field.textContainerInset = NSSize(width: Markup.textInset * scaleFactor, height: Markup.textInset * scaleFactor)
        field.frame = convert(value.mark.rect, from: page)
        if value.mark.cells > 0, let storage = field.textStorage {
            // Show each character in its box while typing. A fixed-width font makes the spacing exact.
            let font = NSFont.monospacedSystemFont(ofSize: value.mark.size * scaleFactor, weight: .regular)
            let step = field.frame.width / CGFloat(value.mark.cells), letter = font.maximumAdvancement.width
            let look: [NSAttributedString.Key: Any] = [.font: font, .kern: step - letter, .foregroundColor: value.mark.color]
            storage.setAttributes(look, range: NSRange(location: 0, length: storage.length))
            field.typingAttributes = look
            field.textContainer?.widthTracksTextView = false
            field.textContainer?.size = NSSize(width: 100_000, height: 100_000)
            field.textContainerInset = NSSize(width: (step - letter) / 2, height: max(0, (field.frame.height - font.ascender + font.descender) / 2))
        }
        overlay.needsDisplay = true
    }

    func restyle(_ change: (inout Markup) -> Void) {
        guard session != nil else { return }
        change(&session!.mark)
        grow()
        placeField()
    }

    func finishEditing() {
        guard let text = field else { return }
        // Pasting or setting a field programmatically can finish before textDidChange runs.
        if session?.mark.kind == .text, session?.mark.text != text.string {
            session?.mark.text = text.string
            grow()
        }
        let value = session
        let open = popover
        field = nil
        session = nil
        popover = nil
        open?.close()
        if text.window === window, window?.firstResponder === text { window?.makeFirstResponder(self) }
        text.removeFromSuperview()
        overlay.needsDisplay = true
        guard let reader, var value else { return }
        value.mark.text = text.string
        let blank = text.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let pick = Pick(row: value.row, target: .mark(value.mark.id))
        if let imported = value.imported, case let .original(position) = imported.target {
            let item = annotation(for: imported)
            item?.shouldDisplay = true
            if let page = item?.page { annotationsChanged(on: page) }
            if value.original != value.mark {
                var next = reader.plan
                let id = next.pages[value.row] / 4
                next.edits[id, default: [:]][position] = .null
                if !blank { next.marks[id, default: []].append(value.mark) }
                next.selection = value.row
                reader.commit(next)
                if !blank { picked = pick }
            }
        } else if let original = value.original {
            if blank { picked = pick; reader.deletePicked() }
            else if original == value.mark { reader.sync(value.row) }
            else { reader.replace(pick, with: value.mark) }
        } else if (blank && value.covered == nil) || (value.covered == text.string && !value.restyled) {
            reader.sync(value.row)
        } else if let line = value.line, let old = value.covered, let plain = value.plain {
            let style = value.restyled ? TextStyle(font: value.mark.font == plain.font ? nil : value.mark.font,
                                                   scale: value.mark.size / plain.size,
                                                   color: value.mark.color == plain.color ? nil : value.mark.color) : nil
            if let problem = reader.replaceText(old, in: line, with: blank ? "" : text.string, style: style, row: value.row) {
                // Keep the typing as a cover, and say so, rather than lose it.
                if value.mark.trimTop + value.mark.trimBottom > 0, value.mark.size == plain.size {
                    // Words added to a full line make it a little smaller before they pass the margin.
                    let room = plain.rect.width, needs = value.mark.textSize(width: 100_000).width
                    if needs > room {
                        value.mark.size = plain.size * max(0.88, room / needs)
                        let offsets = [plain, value.mark].map { NSLayoutManager().defaultBaselineOffset(for: $0.attributes()[.font] as! NSFont) }
                        let top = plain.rect.maxY - offsets[0] + offsets[1], size = value.mark.textSize(width: 100_000)
                        // The fill still has to hide the old, larger words.
                        value.mark.trimTop = max(0, plain.trimTop * plain.size - offsets[0] + offsets[1]) / value.mark.size
                        value.mark.trimBottom = max(0, plain.rect.minY + plain.trimBottom * plain.size - top + size.height) / value.mark.size
                        value.mark.rect = CGRect(x: plain.rect.minX, y: top - size.height, width: max(room, size.width), height: size.height)
                    }
                }
                reader.insert(value.mark, row: value.row)
                reader.coverReasons[value.mark.id] = problem.localizedDescription
                reader.refresh()
            }
        } else {
            reader.insert(value.mark, row: value.row)
        }
        // Retyping stays on so several lines can be fixed in a row.
        if reader.tool != .edit { reader.tool = .select }
        reader.refresh()
    }

    // MARK: Drawing

    func drawOverlay() {
        if let full, full.text === window?.firstResponder, full.text.string == full.string {
            let words = NSAttributedString(string: "Field is full. The last letters were not added.",
                                           attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .medium), .foregroundColor: NSColor.white])
            let area = convert(full.text.bounds, from: full.text), size = words.size()
            let place = CGPoint(x: min(max(area.minX, 8), bounds.maxX - size.width - 20), y: area.minY - size.height - 12)
            Reader.palette[1].setFill()
            NSBezierPath(roundedRect: CGRect(x: place.x, y: place.y, width: size.width + 12, height: size.height + 6), xRadius: 5, yRadius: 5).fill()
            words.draw(at: CGPoint(x: place.x + 6, y: place.y + 3))
        }
        if let lifted, let context = NSGraphicsContext.current?.cgContext {
            let origin = convert(CGPoint.zero, from: lifted.page), x = convert(CGPoint(x: 1, y: 0), from: lifted.page), y = convert(CGPoint(x: 0, y: 1), from: lifted.page)
            context.saveGState()
            context.concatenate(CGAffineTransform(a: x.x - origin.x, b: x.y - origin.y, c: y.x - origin.x, d: y.y - origin.y, tx: origin.x, ty: origin.y))
            if lifted.mark.kind == .note {
                // Note icons stay upright on turned pages.
                context.translateBy(x: lifted.mark.rect.midX, y: lifted.mark.rect.midY)
                context.rotate(by: CGFloat(lifted.page.rotation) * .pi / 180)
                context.translateBy(x: -lifted.mark.rect.midX, y: -lifted.mark.rect.midY)
            }
            lifted.mark.annotation().draw(with: .cropBox, in: context)
            context.restoreGState()
        }
        if let (page, mark) = stampPreview {
            if let picture = mark.picture, let context = NSGraphicsContext.current?.cgContext {
                // Upright on screen, whichever way the page is turned.
                context.saveGState()
                context.setAlpha(0.85)
                context.draw(picture, in: convert(mark.rect, from: page))
                context.restoreGState()
            }
            mark.color.withAlphaComponent(0.85).setStroke()
            for stroke in mark.strokes where stroke.count > 1 {
                let path = NSBezierPath()
                path.lineWidth = mark.size * scaleFactor
                path.lineCapStyle = .round
                path.lineJoinStyle = .round
                for (index, point) in stroke.enumerated() {
                    let p = CGPoint(x: mark.rect.minX + point.x * mark.rect.width,
                                    y: mark.rect.minY + point.y * mark.rect.height)
                    let location = convert(p, from: page)
                    if index == 0 { path.move(to: location) } else { path.line(to: location) }
                }
                path.stroke()
            }
        }
        for page in reader?.tool == .select ? visiblePages : [] {
            let widgets = page.formWidgets
            for item in widgets where item.isRequiredField && !item.isFilledField
                && !widgets.contains(where: { $0.fieldName == item.fieldName && $0.isFilledField }) {
                NSColor.systemRed.setStroke()
                NSBezierPath(rect: convert(item.bounds, from: page)).stroke()
            }
        }
        NSColor.ink.setStroke()
        if let fieldFocus, let page = fieldFocus.page, window?.firstResponder === self {
            let ring = NSBezierPath(rect: convert(fieldFocus.bounds, from: page).insetBy(dx: -3, dy: -3))
            ring.lineWidth = 2
            ring.stroke()
        }
        if let field, popover == nil {
            if let mark = session?.mark, let fill = mark.fill, mark.trimTop + mark.trimBottom > 0, !field.drawsBackground {
                fill.setFill()
                mark.fillArea(field.frame, scale: scaleFactor).fill()
            }
            NSBezierPath(rect: field.frame.insetBy(dx: -1.5, dy: -1.5)).stroke()
        }
        if let frame = pickedFrame {
            let outline = frame.insetBy(dx: -3, dy: -3)
            NSBezierPath(rect: outline).stroke()
            if let picked, reader?.mark(picked)?.resizable == true {
                for (x, y) in [(outline.minX, outline.minY), (outline.maxX, outline.minY), (outline.maxX, outline.maxY), (outline.minX, outline.maxY)] {
                    let handle = NSBezierPath(ovalIn: CGRect(x: x - 4, y: y - 4, width: 8, height: 8))
                    NSColor.white.setFill()
                    handle.fill()
                    handle.lineWidth = 1.5
                    handle.stroke()
                }
            }
        }
        switch drag {
        case let .band(_, start)?:
            let band = NSBezierPath(rect: CGRect(x: min(start.x, pointer.x), y: min(start.y, pointer.y),
                                                 width: abs(start.x - pointer.x), height: abs(start.y - pointer.y)))
            band.setLineDash([4, 3], count: 2, phase: 0)
            band.stroke()
        case let .ink(page, points)?:
            guard let reader, points.count > 1 else { return }
            let path = NSBezierPath()
            path.lineWidth = reader.size(.pen) * scaleFactor
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            path.move(to: convert(points[0], from: page))
            for p in points.dropFirst() { path.line(to: convert(p, from: page)) }
            reader.color(.pen).setStroke()
            path.stroke()
        default: break
        }
    }
}
