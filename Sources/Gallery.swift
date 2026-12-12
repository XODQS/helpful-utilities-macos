// SPDX-FileCopyrightText: 2026 Helpful Utilities contributors
// SPDX-License-Identifier: GPL-2.0-only

import AppKit

private final class WindowTile: NSView {
    private let thumbnail = NSImageView()
    private let fallback = NSImageView()
    private let icon = NSImageView()
    private let title = NSTextField(labelWithString: "")
    private let detail = hint("")
    private var item: SwitchWindow?
    private var selected = false
    private var hovered = false
    private var tracking: NSTrackingArea?
    var choose: (() -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 15
        layer?.cornerCurve = .continuous
        thumbnail.wantsLayer = true
        thumbnail.layer?.cornerRadius = 9
        thumbnail.layer?.masksToBounds = true
        for image in [thumbnail, fallback, icon] {
            image.imageScaling = .scaleProportionallyUpOrDown
            addSubview(image)
        }
        title.font = .systemFont(ofSize: 13, weight: .semibold)
        detail.font = .systemFont(ofSize: 11)
        for label in [title, detail] {
            label.alignment = .natural
            label.lineBreakMode = .byTruncatingTail
            label.maximumNumberOfLines = 1
            addSubview(label)
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        style()
    }

    required init?(coder: NSCoder) { nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { choose?() }
    }
    override func accessibilityPerformPress() -> Bool { choose?(); return true }

    override func layout() {
        super.layout()
        let width = max(50, bounds.width)
        thumbnail.frame = NSRect(x: 8, y: 46, width: width - 16, height: max(0, bounds.height - 54))
        fallback.frame = NSRect(x: width / 2 - 22, y: thumbnail.frame.midY - 22, width: 44, height: 44)
        icon.frame = NSRect(x: 10, y: 11, width: 26, height: 26)
        title.frame = NSRect(x: 41, y: 23, width: width - 50, height: 17)
        detail.frame = NSRect(x: 41, y: 7, width: width - 50, height: 15)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) { hovered = true; style() }
    override func mouseExited(with event: NSEvent) { hovered = false; style() }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); style() }

    private func style() {
        let accent = NSColor.controlAccentColor
        let fill = selected ? accent.withAlphaComponent(0.16) : NSColor.labelColor.withAlphaComponent(hovered ? 0.1 : 0.04)
        layer?.backgroundColor = fill.cgColor
        layer?.borderColor = (selected ? accent : NSColor.separatorColor).cgColor
        layer?.borderWidth = selected ? 2.5 : 0.5
        thumbnail.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.055).cgColor
    }

    func highlight(_ value: Bool) {
        if selected == value { return }
        selected = value
        setAccessibilitySelected(value)
        style()
    }

    func bind(_ value: SwitchWindow, appIcon: NSImage?, previews: Bool) {
        let same = item?.representsSameWindow(as: value) == true && item?.minimized == value.minimized
        item = value
        if !same || !previews { thumbnail.image = nil }
        fallback.isHidden = thumbnail.image != nil
        icon.image = appIcon
        fallback.image = appIcon
        title.stringValue = value.target.name
        if value.minimized { detail.stringValue = "نافذة مصغّرة" }
        else if value.element != nil { detail.stringValue = value.title }
        else if !same || !previews { detail.stringValue = previews ? "جارٍ تحميل المعاينة…" : "تطبيق" }
        toolTip = value.title
        setAccessibilityLabel(value.target.name + "، " + value.title)
    }

    func setImage(_ image: CGImage?) {
        guard let item else { return }
        if let image {
            thumbnail.image = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
            fallback.isHidden = true
        }
        if item.element == nil && !item.minimized {
            detail.stringValue = image == nil ? "لا تتوفر معاينة" : "النافذة الأمامية"
        }
    }

    func clear() {
        item = nil
        title.stringValue = ""
        detail.stringValue = ""
        toolTip = nil
        setAccessibilityLabel(nil)
        thumbnail.image = nil
        fallback.image = nil
        icon.image = nil
        choose = nil
        hovered = false
        isHidden = true
    }
}

/// A fixed pool of reusable tiles for the keyboard strip and the menu's window grid.
final class WindowGallery: NSView {
    private let columns: Int
    private let rows: Int
    private var tiles: [WindowTile] = []
    private var icons: [pid_t: NSImage] = [:]
    private var session: AnyObject?
    private var indices: [Int] = []
    private var previous: [SwitchWindow] = []
    private var showingPreviews = false
    var onPick: ((Int) -> Void)?
    var capacity: Int { columns * rows }

    init(columns: Int, rows: Int) {
        self.columns = columns
        self.rows = rows
        super.init(frame: .zero)
        for _ in 0..<capacity {
            let tile = WindowTile(frame: .zero)
            tile.isHidden = true
            tiles.append(tile)
            addSubview(tile)
        }
    }

    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        let gap: CGFloat = 9
        let across = rows == 1 ? max(1, indices.count) : columns
        let width = (bounds.width + gap) / CGFloat(across) - gap
        let height = (bounds.height + gap) / CGFloat(rows) - gap
        for i in indices.indices {
            tiles[i].frame = CGRect(x: CGFloat(i % across) * (width + gap), y: CGFloat(i / across) * (height + gap),
                                    width: max(0, width), height: max(0, height)).integral
        }
    }

    func show(_ items: [SwitchWindow], start: Int, selected: Int, previews: Bool) {
        let visible = Array(items.indices.dropFirst(start).prefix(capacity))
        let same = showingPreviews == previews && indices == visible && zip(previous, visible).allSatisfy { old, index in
            let item = items[index]
            return old.representsSameWindow(as: item) && old.title == item.title &&
                old.bounds == item.bounds && old.minimized == item.minimized
        }
        for (slot, index) in visible.enumerated() { tiles[slot].highlight(index == selected) }
        if same { return }
        if !previews && showingPreviews {
            if #available(macOS 14, *) { (session as? PreviewSession)?.invalidate() }
            session = nil
        }
        showingPreviews = previews
        indices = visible
        previous = visible.map { items[$0] }
        for slot in tiles.indices {
            guard slot < visible.count else { tiles[slot].clear(); continue }
            let index = visible[slot]
            let item = items[index]
            let pid = item.target.pid
            if icons[pid] == nil {
                icons[pid] = NSRunningApplication(processIdentifier: pid)?.icon ?? symbol("macwindow", size: 28)
            }
            let tile = tiles[slot]
            tile.bind(item, appIcon: icons[pid], previews: previews)
            tile.isHidden = false
            tile.choose = { [weak self] in self?.onPick?(index) }
        }
        needsLayout = true
        guard previews, #available(macOS 14, *) else { return }
        if session == nil { session = PreviewSession() }
        let priority = visible.indices.sorted { abs(visible[$0] - selected) < abs(visible[$1] - selected) }
        let jobs = priority.map { ($0, items[visible[$0]]) }
        (session as? PreviewSession)?.display(jobs) { [weak self] slot, image in
            guard let self else { return }
            self.tiles[slot].setImage(image)
        }
    }

    func clear() {
        if #available(macOS 14, *) { (session as? PreviewSession)?.invalidate() }
        session = nil
        showingPreviews = false
        indices.removeAll()
        previous.removeAll()
        icons.removeAll()
        for tile in tiles { tile.clear() }
    }
}

final class WindowPane: NSView, NSSearchFieldDelegate {
    let search = NSSearchField()
    private let gallery = WindowGallery(columns: 3, rows: 2)
    private let footer = hint("")
    private let empty = hint("لا توجد نوافذ مطابقة")
    private let enable = NSButton(title: "تفعيل المعاينات", target: nil, action: nil)
    var onEnable: (() -> Void)?
    private let back = NSButton()
    private let next = NSButton()
    private var all: [SwitchWindow] = []
    private var filtered: [SwitchWindow] = []
    private var selected = 0
    private var previews = false
    var onChoose: ((SwitchWindow) -> Void)?
    var onDismiss: (() -> Void)?

    init() {
        super.init(frame: .zero)
        search.placeholderString = "ابحث باسم التطبيق أو النافذة"
        search.delegate = self
        search.sendsSearchStringImmediately = true
        gallery.onPick = { [weak self] index in self?.choose(index) }
        for (button, image, label) in [(back, "chevron.left", "الصفحة السابقة"), (next, "chevron.right", "الصفحة التالية")] {
            button.image = symbol(image)
            button.title = ""
            button.imagePosition = .imageOnly
            button.bezelStyle = .texturedRounded
            button.toolTip = label
            button.setAccessibilityLabel(label)
            button.target = self
            button.action = #selector(page(_:))
        }
        enable.target = self
        enable.action = #selector(enablePreviews)
        let bar = row([back, next, enable, NSView(), footer])
        bar.alignment = .centerY
        fill(column([search, gallery, bar], insets: 14), in: self)
        empty.alignment = .center
        empty.translatesAutoresizingMaskIntoConstraints = false
        addSubview(empty)
        NSLayoutConstraint.activate([empty.centerXAnchor.constraint(equalTo: centerXAnchor),
                                     empty.centerYAnchor.constraint(equalTo: centerYAnchor)])
    }

    required init?(coder: NSCoder) { nil }

    @objc private func enablePreviews() { onEnable?() }

    func start(_ items: [SwitchWindow], previews: Bool, offerEnable: Bool) {
        enable.isHidden = !offerEnable
        stop()
        self.previews = previews
        search.stringValue = ""
        update(items)
    }

    func update(_ items: [SwitchWindow]) {
        all = items
        filter(preserve: true)
    }

    func stop() {
        gallery.clear()
        all.removeAll()
        filtered.removeAll()
        selected = 0
    }

    private func filter(preserve: Bool) {
        let old = preserve && filtered.indices.contains(selected) ? filtered[selected] : nil
        let query = search.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        filtered = all.filter { query.isEmpty || $0.title.localizedStandardContains(query) ||
                                $0.target.name.localizedStandardContains(query) }
        selected = 0
        if let old {
            selected = filtered.firstIndex { $0.representsSameWindow(as: old) }
                ?? filtered.firstIndex { $0.target.pid == old.target.pid } ?? 0
        }
        render()
    }

    private func render() {
        let size = gallery.capacity
        let start = selected / size * size
        let end = min(start + size, filtered.count)
        empty.isHidden = !filtered.isEmpty
        back.isEnabled = start > 0
        next.isEnabled = end < filtered.count
        footer.stringValue = filtered.isEmpty ? "" : "\(start + 1)–\(end) من \(filtered.count)   ·   ↵ لفتح المحدد"
        gallery.show(filtered, start: start, selected: selected, previews: previews)
    }

    func controlTextDidChange(_ notification: Notification) { filter(preserve: false) }

    private func choose(_ index: Int) {
        if filtered.indices.contains(index) { onChoose?(filtered[index]) }
    }

    @objc private func page(_ sender: NSButton) {
        let page = selected / gallery.capacity + (sender === next ? 1 : -1)
        selected = max(0, min(filtered.count - 1, page * gallery.capacity))
        render()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)): choose(selected); return true
        case #selector(NSResponder.cancelOperation(_:)): onDismiss?(); return true
        case #selector(NSResponder.moveUp(_:)): selected -= 3
        case #selector(NSResponder.moveDown(_:)): selected += 3
        case #selector(NSResponder.moveLeft(_:)) where search.stringValue.isEmpty: selected -= 1
        case #selector(NSResponder.moveRight(_:)) where search.stringValue.isEmpty: selected += 1
        default: return false
        }
        selected = max(0, min(filtered.count - 1, selected))
        render()
        return true
    }
}
