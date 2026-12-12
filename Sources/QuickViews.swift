// SPDX-FileCopyrightText: 2026 Helpful Utilities contributors
// SPDX-License-Identifier: GPL-2.0-only

import AppKit

func symbol(_ name: String, size: CGFloat = 14) -> NSImage? {
    NSImage(systemSymbolName: name, accessibilityDescription: nil)?
        .withSymbolConfiguration(.init(pointSize: size, weight: .medium))
}

func iconButton(_ icon: String, title: String, target: AnyObject, action: Selector) -> NSButton {
    let button = NSButton(image: symbol(icon) ?? NSImage(), target: target, action: action)
    button.isBordered = false
    button.toolTip = title
    button.setAccessibilityLabel(title)
    return button
}

extension NSBox {
    static func separator() -> NSBox {
        let line = NSBox()
        line.boxType = .separator
        return line
    }
}

final class ClipPane: NSView, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate, NSMenuDelegate {
    let search = NSSearchField()
    private let table = NSTableView()
    private let footer = hint("")
    private let empty = NSTextField(wrappingLabelWithString: "")
    private let recordButton = NSButton(title: "تشغيل التسجيل", target: nil, action: nil)
    private var clips: [Clip] = []
    private var matches: [Int] = []
    private var recording = false
    private var storageIssue = false
    private var shortcutEnabled = false
    var choose: ((Clip) -> Void)?
    var remove: ((Clip) -> Void)?
    var startRecording: (() -> Void)?
    var dismiss: (() -> Void)?

    init() {
        super.init(frame: .zero)
        search.placeholderString = "ابحث في النصوص المنسوخة"
        search.setAccessibilityLabel("بحث في الحافظة")
        search.sendsSearchStringImmediately = true
        search.delegate = self
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.documentView = table
        table.backgroundColor = .clear
        table.headerView = nil
        table.rowHeight = 42
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.intercellSpacing = .init(width: 0, height: 3)
        table.style = .inset
        table.addTableColumn(NSTableColumn(identifier: .init("clip")))
        table.delegate = self
        table.dataSource = self
        table.target = self
        table.action = #selector(clicked)
        let menu = NSMenu()
        menu.delegate = self
        table.menu = menu

        let content = NSView()
        fill(scroll, in: content)
        empty.alignment = .center
        empty.textColor = .secondaryLabelColor
        empty.font = .systemFont(ofSize: 13)
        let glyph = NSImageView(image: symbol("clipboard", size: 28) ?? NSImage())
        glyph.contentTintColor = .tertiaryLabelColor
        recordButton.target = self
        recordButton.action = #selector(start)
        let emptyGroup = column([glyph, empty, row([NSView(), recordButton, NSView()])], insets: 0)
        emptyGroup.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(emptyGroup)
        NSLayoutConstraint.activate([
            emptyGroup.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            emptyGroup.centerYAnchor.constraint(equalTo: content.centerYAnchor, constant: -10),
            emptyGroup.widthAnchor.constraint(equalTo: content.widthAnchor, multiplier: 0.82)
        ])
        emptyView = emptyGroup
        footer.alignment = .right
        fill(column([search, content, NSBox.separator(), footer], insets: 14), in: self)
        filter()
    }

    private weak var emptyView: NSView?
    required init?(coder: NSCoder) { nil }

    func prepare() {
        if !search.stringValue.isEmpty {
            search.stringValue = ""
            filter()
        } else { select(0) }
        window?.makeFirstResponder(search)
    }

    func update(_ clips: [Clip], recording: Bool, storageIssue: Bool, shortcutEnabled: Bool) {
        guard self.clips != clips || self.recording != recording || self.storageIssue != storageIssue ||
              self.shortcutEnabled != shortcutEnabled else { return }
        let selection = matches.indices.contains(table.selectedRow) ? self.clips[matches[table.selectedRow]].text : nil
        self.clips = clips
        self.recording = recording
        self.storageIssue = storageIssue
        self.shortcutEnabled = shortcutEnabled
        filter()
        if let selection, let row = matches.firstIndex(where: { clips[$0].text == selection }) { select(row) }
    }

    @objc private func filter() {
        let term = search.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        matches = clips.indices.filter { term.isEmpty || clips[$0].text.localizedStandardContains(term) }
        table.reloadData()
        if !matches.isEmpty { select(0) }
        emptyView?.isHidden = !matches.isEmpty
        recordButton.isHidden = recording || !term.isEmpty
        empty.stringValue = !term.isEmpty ? "ما لقينا نصًا يطابق بحثك."
            : recording ? "انسخ أي نص وسيظهر هنا." : "شغّل التسجيل للاحتفاظ بالنصوص التي تنسخها."
        let shortcut = shortcutEnabled ? "   ·   فتح الحافظة \u{2066}⌃⌥V\u{2069}" : ""
        footer.stringValue = storageIssue ? "تعذّر حفظ آخر تغيير"
            : "نسخ المحدد \u{2066}↵\u{2069}   ·   التنقّل \u{2066}↑ ↓\u{2069}" + shortcut
    }

    func numberOfRows(in tableView: NSTableView) -> Int { matches.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row index: Int) -> NSView? {
        let clip = clips[matches[index]]
        let id = NSUserInterfaceItemIdentifier("clipboardRow")
        let cell = tableView.makeView(withIdentifier: id, owner: self) as? ListCell ?? ListCell(id: id)
        let today = Calendar.current.isDateInToday(clip.date)
        cell.show(clip.label, detail: "", value: clip.date.formatted(date: today ? .omitted : .numeric, time: .shortened))
        return cell
    }

    private func select(_ index: Int) {
        guard !matches.isEmpty else { return }
        let selected = min(max(index, 0), matches.count - 1)
        table.selectRowIndexes(IndexSet(integer: selected), byExtendingSelection: false)
        table.scrollRowToVisible(selected)
    }

    func controlTextDidChange(_ notification: Notification) { filter() }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.moveUp(_:)): select(table.selectedRow - 1)
        case #selector(NSResponder.moveDown(_:)): select(table.selectedRow + 1)
        case #selector(NSResponder.insertNewline(_:)): copyRow(table.selectedRow)
        case #selector(NSResponder.cancelOperation(_:)): dismiss?()
        default: return false
        }
        return true
    }

    private func copyRow(_ index: Int) {
        if matches.indices.contains(index) { choose?(clips[matches[index]]) }
    }

    @objc private func clicked() { copyRow(table.clickedRow) }
    @objc private func start() { startRecording?() }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard matches.indices.contains(table.clickedRow) else { return }
        let clip = clips[matches[table.clickedRow]]
        let item = NSMenuItem(title: "حذف هذا النص", action: #selector(deleteClip(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = clip.text
        menu.addItem(item)
    }

    @objc private func deleteClip(_ item: NSMenuItem) {
        guard let text = item.representedObject as? String,
              let clip = clips.first(where: { $0.text == text }) else { return }
        remove?(clip)
    }
}

func shortcutGroups(_ commands: [Shortcut]) -> [(title: String, commands: [Shortcut])] {
    var groups: [String] = []
    var byName: [String: [Shortcut]] = [:]
    for command in commands {
        let name = command.group.isEmpty ? "عام" : command.group
        if byName[name] == nil { groups.append(name) }
        byName[name, default: []].append(command)
    }
    return groups.map { ($0, byName[$0] ?? []) }
}

/// A table only asks for cells that will be displayed. Keep the subviews across scrolls.
private final class ListCell: NSTableCellView {
    private let name = NSTextField(labelWithString: "")
    private let group = hint("")
    private let value = hint("")
    private var valueWidth: CGFloat = 0

    init(id: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        identifier = id
        name.font = .systemFont(ofSize: 13, weight: .medium)
        group.font = .systemFont(ofSize: 11)
        group.alignment = .natural
        value.alignment = .center
        value.baseWritingDirection = .leftToRight
        value.wantsLayer = true
        value.layer?.cornerRadius = 6
        for label in [name, group, value] {
            label.maximumNumberOfLines = 1
            label.lineBreakMode = .byTruncatingTail
            addSubview(label)
        }
        textField = name
    }

    required init?(coder: NSCoder) { nil }

    func show(_ text: String, detail: String, value string: String, enabled: Bool = true) {
        name.stringValue = text
        name.textColor = enabled ? .labelColor : .tertiaryLabelColor
        group.stringValue = detail
        group.isHidden = detail.isEmpty
        value.stringValue = string
        value.font = detail.isEmpty ? .systemFont(ofSize: 11) : .monospacedSystemFont(ofSize: 13, weight: .medium)
        value.textColor = !enabled ? .tertiaryLabelColor : detail.isEmpty ? .secondaryLabelColor : .labelColor
        value.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(detail.isEmpty ? 0 : 0.08).cgColor
        valueWidth = max(52, ceil(value.intrinsicContentSize.width) + 14)
        setAccessibilityLabel([text, detail, string].filter { !$0.isEmpty }.joined(separator: "، "))
        toolTip = enabled ? text : "الأمر غير متاح في التطبيق الآن"
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let width = min(bounds.width * 0.45, valueWidth)
        let available = max(0, bounds.width - width - 28)
        let mid = floor(bounds.midY)
        value.frame = CGRect(x: bounds.width - width - 8, y: mid - 9, width: width, height: 19)
        let top = isFlipped ? mid - 17 : mid - 1
        name.frame = CGRect(x: 10, y: group.isHidden ? mid - 9 : top, width: available, height: 18)
        group.frame = CGRect(x: 10, y: isFlipped ? mid + 2 : mid - 17, width: available, height: 15)
    }
}

private final class CommandTable: NSTableView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class ShortcutBoard: NSView, NSSearchFieldDelegate, NSTableViewDelegate, NSTableViewDataSource {
    let search = NSSearchField()
    private let title = heading("اختصارات التطبيق")
    private let caption = hint("")
    private var printButton: NSButton?
    var onChoose: ((Shortcut) -> Void)?
    var onPrint: ((String, [Shortcut]) -> Void)?
    var onDismiss: (() -> Void)?
    private let table = CommandTable()
    private var commands: [Shortcut] = []
    private var visible: [Shortcut] = []
    private var status = ""

    init(transient: Bool) {
        super.init(frame: .zero)
        search.placeholderString = "ابحث بالأمر أو القائمة أو مفاتيح الاختصار"
        search.delegate = self
        search.sendsSearchStringImmediately = true
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.documentView = table
        table.backgroundColor = .clear
        table.headerView = nil
        table.rowHeight = 42
        table.style = .inset
        table.intercellSpacing = .init(width: 0, height: 2)
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.addTableColumn(NSTableColumn(identifier: .init("command")))
        table.delegate = self
        table.dataSource = self
        table.target = self
        table.action = #selector(clicked)
        let printButton = iconButton("printer", title: "طباعة الاختصارات أو حفظها PDF", target: self,
                                     action: #selector(printList))
        printButton.widthAnchor.constraint(equalToConstant: 26).isActive = true
        printButton.isEnabled = false
        self.printButton = printButton
        title.lineBreakMode = .byTruncatingTail
        title.font = .systemFont(ofSize: 17, weight: .semibold)
        let header = row([printButton, NSView(), title])
        header.alignment = .centerY
        var parts: [NSView] = [header]
        if !transient { parts.append(search) }
        parts += [scroll, NSBox.separator(), caption]
        fill(column(parts, insets: 14), in: self)
    }

    required init?(coder: NSCoder) { nil }

    func update(app: String, shortcuts: [Shortcut], caption: String) {
        title.stringValue = app
        status = caption
        commands = shortcuts
        printButton?.isEnabled = !shortcuts.isEmpty
        filter()
    }

    func showStatus(_ value: String) { caption.stringValue = value }
    func controlTextDidChange(_ notification: Notification) { filter() }

    private func filter() {
        let q = search.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        visible = q.isEmpty ? commands : commands.filter {
            $0.title.localizedStandardContains(q) || $0.group.localizedStandardContains(q) ||
            $0.keys.localizedStandardContains(q)
        }
        caption.stringValue = q.isEmpty || commands.isEmpty ? status :
            visible.isEmpty ? "لا توجد اختصارات مطابقة" : "\(visible.count) نتيجة  ·  ↵ لتنفيذ المحدد"
        table.reloadData()
        table.deselectAll(nil)
        if !visible.isEmpty { table.scrollRowToVisible(0) }
        if let first = visible.firstIndex(where: \.enabled) {
            table.selectRowIndexes(IndexSet(integer: first), byExtendingSelection: false)
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { visible.count }
    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        visible.indices.contains(row) && visible[row].enabled
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row index: Int) -> NSView? {
        let shortcut = visible[index]
        let id = NSUserInterfaceItemIdentifier("commandRow")
        let cell = tableView.makeView(withIdentifier: id, owner: self) as? ListCell ?? ListCell(id: id)
        cell.show(shortcut.title, detail: shortcut.group.isEmpty ? "عام" : shortcut.group,
                  value: shortcut.keys, enabled: shortcut.enabled)
        return cell
    }

    private func move(_ step: Int) {
        var index = table.selectedRow + step
        while visible.indices.contains(index) {
            if visible[index].enabled {
                table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
                table.scrollRowToVisible(index)
                return
            }
            index += step
        }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.moveUp(_:)): move(-1)
        case #selector(NSResponder.moveDown(_:)): move(1)
        case #selector(NSResponder.insertNewline(_:)): choose(table.selectedRow)
        case #selector(NSResponder.cancelOperation(_:)) where search.stringValue.isEmpty: onDismiss?()
        default: return false
        }
        return true
    }

    private func choose(_ index: Int) {
        if visible.indices.contains(index), visible[index].enabled { onChoose?(visible[index]) }
    }

    @objc private func clicked() { choose(table.clickedRow) }
    @objc private func printList() { if !commands.isEmpty { onPrint?(title.stringValue, commands) } }
}
