import PDFKit

final class ThumbnailCell: NSTableCellView {
    let preview = NSImageView()
    let number = NSTextField(labelWithString: "")

    override init(frame: NSRect) {
        super.init(frame: frame)
        preview.imageScaling = .scaleProportionallyUpOrDown
        preview.wantsLayer = true
        number.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        number.alignment = .center
        addSubview(preview)
        addSubview(number)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let size = preview.image?.size ?? NSSize(width: 1, height: 1)
        let ratio = min(88 / max(1, size.width), 107 / max(1, size.height))
        let width = ratio * size.width
        let height = ratio * size.height
        preview.frame = NSRect(x: (bounds.width - width) / 2, y: 25 + (107 - height) / 2,
                               width: width, height: height).integral
        number.frame = NSRect(x: 0, y: 4, width: bounds.width, height: 16)
        updateBorder()
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateBorder()
    }
    func updateBorder() {
        preview.layer?.borderWidth = emphasized ? 2 : 0.5
        preview.layer?.borderColor = (emphasized ? NSColor.ink : NSColor.separatorColor).cgColor
        number.textColor = emphasized ? .ink : .muted
    }
    var emphasized = false { didSet { updateBorder() } }
}

final class Rail: NSScrollView, NSTableViewDataSource, NSTableViewDelegate {
    let table = NSTableView()
    private var document: PDFDocument?
    private var syncing = false
    private let cache = NSCache<NSNumber, NSImage>()
    weak var reader: Reader?

    func configure(_ owner: Reader) {
        reader = owner
        drawsBackground = false
        hasVerticalScroller = true
        autohidesScrollers = true
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("Pages"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.backgroundColor = .clear
        table.rowHeight = 140
        table.intercellSpacing = .zero
        table.style = .plain
        table.selectionHighlightStyle = .none
        table.allowsMultipleSelection = true
        table.allowsEmptySelection = false
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.autoresizingMask = [.width]
        table.setAccessibilityLabel("Pages")
        table.toolTip = "Shift-click or ⌘-click pages to extract them together."
        table.dataSource = self
        table.delegate = self
        documentView = table
        cache.countLimit = 60
    }

    var selection: IndexSet { table.selectedRowIndexes }

    func display(_ pdf: PDFDocument?) {
        syncing = true
        document = pdf
        cache.removeAllObjects()
        table.reloadData()
        table.deselectAll(nil)
        syncing = false
    }

    func follow(_ index: Int) {
        guard !syncing, index < table.numberOfRows, !selection.contains(index) else { return }
        syncing = true
        table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        table.scrollRowToVisible(index)
        syncing = false
    }

    func numberOfRows(in tableView: NSTableView) -> Int { document?.pageCount ?? 0 }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let page = document?.page(at: row) else { return nil }
        let id = NSUserInterfaceItemIdentifier("Thumbnail")
        let cell = table.makeView(withIdentifier: id, owner: self) as? ThumbnailCell ?? ThumbnailCell(frame: .zero)
        cell.identifier = id
        let key = NSNumber(value: row)
        let image = cache.object(forKey: key) ?? page.thumbnail(of: NSSize(width: 176, height: 214), for: .cropBox)
        cache.setObject(image, forKey: key)
        cell.preview.image = image
        cell.number.stringValue = String(row + 1)
        cell.setAccessibilityLabel("Page \(row + 1)")
        cell.emphasized = selection.contains(row)
        cell.needsLayout = true
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        table.enumerateAvailableRowViews { row, index in
            (row.view(atColumn: 0) as? ThumbnailCell)?.emphasized = self.selection.contains(index)
        }
        guard !syncing, selection.count == 1, let row = selection.first,
              let page = document?.page(at: row) else { return }
        reader?.view.go(to: page)
    }
}
