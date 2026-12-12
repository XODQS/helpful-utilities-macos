// SPDX-FileCopyrightText: 2026 Helpful Utilities contributors
// SPDX-License-Identifier: GPL-2.0-only

import AppKit

final class SwitcherPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    var onKey: ((NSEvent) -> Bool)?

    override func keyDown(with event: NSEvent) {
        if onKey?(event) != true { super.keyDown(with: event) }
    }
}

private final class WindowCard: NSView {
    private let preview = NSImageView()
    private let icon = NSImageView()
    private let name = hint("")
    private let title = NSTextField(labelWithString: "")
    private let backdrop = NSView()
    var activate: (() -> Void)?

    init(window: SwitchWindow, image: NSImage?) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.borderWidth = 1
        backdrop.wantsLayer = true
        backdrop.layer?.cornerRadius = 8
        backdrop.layer?.masksToBounds = true
        backdrop.heightAnchor.constraint(equalToConstant: 99).isActive = true
        backdrop.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.07).cgColor
        preview.imageScaling = .scaleProportionallyUpOrDown
        fill(preview, in: backdrop)

        icon.image = image ?? symbol("macwindow", size: 26)
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.widthAnchor.constraint(equalToConstant: 24).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 24).isActive = true
        let fallback = NSImageView(image: image ?? symbol("macwindow", size: 35) ?? NSImage())
        fallback.imageScaling = .scaleProportionallyUpOrDown
        fallback.translatesAutoresizingMaskIntoConstraints = false
        backdrop.addSubview(fallback)
        NSLayoutConstraint.activate([
            fallback.widthAnchor.constraint(equalToConstant: 42), fallback.heightAnchor.constraint(equalToConstant: 42),
            fallback.centerXAnchor.constraint(equalTo: backdrop.centerXAnchor),
            fallback.centerYAnchor.constraint(equalTo: backdrop.centerYAnchor)
        ])
        fallbackIcon = fallback
        title.stringValue = window.title
        title.font = .systemFont(ofSize: 12, weight: .semibold)
        name.stringValue = (window.element == nil ? "تطبيق" : window.target.name) + (window.minimized ? "  ·  مصغّرة" : "")
        name.alignment = .natural
        name.font = .systemFont(ofSize: 10)
        for field in [title, name] {
            field.maximumNumberOfLines = 1
            field.lineBreakMode = .byTruncatingTail
            field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        let labels = column([title, name], insets: 0)
        labels.spacing = 2
        let footer = row([icon, labels])
        footer.alignment = .centerY
        labels.widthAnchor.constraint(equalTo: footer.widthAnchor, constant: -32).isActive = true
        let stack = column([backdrop, footer], insets: 8)
        stack.spacing = 8
        fill(stack, in: self)
        widthAnchor.constraint(equalToConstant: 166).isActive = true
        heightAnchor.constraint(equalToConstant: 155).isActive = true
        let click = NSClickGestureRecognizer(target: self, action: #selector(pick))
        addGestureRecognizer(click)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("\(window.target.name)، \(window.title)")
        highlight(false)
    }

    private weak var fallbackIcon: NSImageView?
    required init?(coder: NSCoder) { nil }

    func highlight(_ selected: Bool) {
        let color = NSColor.controlAccentColor
        layer?.borderWidth = selected ? 2 : 1
        layer?.borderColor = (selected ? color : NSColor.separatorColor).cgColor
        layer?.backgroundColor = (selected ? color.withAlphaComponent(0.16) : NSColor.labelColor.withAlphaComponent(0.035)).cgColor
        setAccessibilitySelected(selected)
    }

    func setPreview(_ image: CGImage) {
        preview.image = NSImage(cgImage: image, size: .zero)
        fallbackIcon?.isHidden = true
    }

    override func accessibilityPerformPress() -> Bool { pick(); return true }
    @objc private func pick() { activate?() }
}

/// A compact, stable row of app icons. Created only when Command stays down.
private final class AppStrip: NSView {
    private let title = heading("")
    private let caption = hint("↓ نوافذ التطبيق    ·    Esc إلغاء")
    private var buttons: [NSButton] = []
    private var first = -1
    var choose: ((Int) -> Void)?

    init(frame: NSRect, capacity: Int) {
        super.init(frame: frame)
        title.font = .systemFont(ofSize: 17, weight: .semibold)
        title.lineBreakMode = .byTruncatingTail
        title.alignment = .center
        caption.alignment = .center
        title.frame = NSRect(x: 10, y: 33, width: frame.width - 20, height: 24)
        caption.frame = NSRect(x: 10, y: 12, width: frame.width - 20, height: 18)
        addSubview(title)
        addSubview(caption)
        let origin = (frame.width - CGFloat(capacity) * 84) / 2
        for slot in 0..<capacity {
            let button = NSButton(image: NSImage(), target: self, action: #selector(pick(_:)))
            button.frame = NSRect(x: origin + CGFloat(slot) * 84 + 4, y: 65, width: 76, height: 76)
            button.isBordered = false
            button.imageScaling = .scaleNone
            button.wantsLayer = true
            button.layer?.cornerRadius = 17
            button.layer?.cornerCurve = .continuous
            addSubview(button)
            buttons.append(button)
        }
    }

    required init?(coder: NSCoder) { nil }

    func display(_ apps: [AppTarget], selected: Int) {
        let start = min(max(0, selected - buttons.count / 2), apps.count - buttons.count)
        for (slot, button) in buttons.enumerated() {
            let index = start + slot
            if start != first {
                let app = apps[index]
                let icon = NSRunningApplication(processIdentifier: app.pid)?.icon?.copy() as? NSImage
                icon?.size = NSSize(width: 60, height: 60)
                button.image = icon ?? symbol("app", size: 44)
                button.tag = index
                button.setAccessibilityLabel(app.name)
                button.toolTip = app.name
            }
            let chosen = index == selected
            button.setAccessibilitySelected(chosen)
            button.layer?.backgroundColor = chosen ? NSColor.controlAccentColor.withAlphaComponent(0.24).cgColor : nil
            button.layer?.borderWidth = chosen ? 2 : 0
            button.layer?.borderColor = NSColor.controlAccentColor.cgColor
        }
        first = start
        title.stringValue = apps[selected].name
        caption.stringValue = "\(selected + 1) من \(apps.count)    ·    ↓ نوافذ التطبيق    ·    Esc إلغاء"
    }

    @objc private func pick(_ button: NSButton) { choose?(button.tag) }
}

final class WindowSwitcher: NSObject, NSWindowDelegate {
    private let panel = SwitcherPanel(contentRect: NSRect(x: 0, y: 0, width: 620, height: 230),
                                      styleMask: [.borderless, .nonactivatingPanel],
                                      backing: .buffered, defer: true)
    private let scroll = NSScrollView()
    private let strip = NSStackView()
    private let title = heading("تبديل النوافذ")
    private let caption = hint("")
    private var windows: [SwitchWindow] = []
    private var apps: [AppTarget] = []
    private var appStrip: AppStrip?
    private var appIndex = 0
    private var browsingApps = false
    private var windowSurface: NSView!
    var onExpand: ((AppTarget) -> Void)?
    var onSelectApp: ((pid_t) -> Void)?
    private var activationID = UUID()
    private var cards: [Int: WindowCard] = [:]
    private var isRendering = false
    private var manual = false
    var isKeyboardSession: Bool { active && !manual }
    private var userNavigated = false
    private var queuedWindowSteps = 0
    private var selected = 0
    private var request = UUID()
    private var previewTask: Task<Void, Never>?
    private var attempted = Set<Int>()
    private var previewSource: Any?
    private var pendingFocus: BlockOperation?
    private let queue = DispatchQueue(label: "helpful.window-access", qos: .userInitiated)
    var previewsEnabled = false
    private(set) var active = false

    override init() {
        super.init()
        panel.title = "تبديل النوافذ"
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.delegate = self
        panel.onKey = { [weak self] event in
            switch event.keyCode {
            case 123: self?.move(-1)
            case 124: self?.move(1)
            case 48: self?.move(event.modifierFlags.contains(.shift) ? -1 : 1)
            case 36: self?.commit()
            case 53: self?.cancel()
            default: return false
            }
            return true
        }
        let material = NSVisualEffectView()
        material.material = .popover
        material.blendingMode = .behindWindow
        material.state = .active
        material.wantsLayer = true
        material.layer?.cornerRadius = 21
        material.layer?.masksToBounds = true

        scroll.drawsBackground = false
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.horizontalScrollElasticity = .none
        scroll.heightAnchor.constraint(equalToConstant: 168).isActive = true
        strip.orientation = .horizontal
        strip.alignment = .centerY
        strip.spacing = 9
        strip.edgeInsets = .init(top: 1, left: 1, bottom: 7, right: 1)
        scroll.documentView = strip
        strip.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            strip.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            strip.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            strip.heightAnchor.constraint(equalTo: scroll.contentView.heightAnchor)
        ])
        let close = iconButton("xmark.circle.fill", title: "إغلاق", target: self, action: #selector(cancel))
        close.contentTintColor = .secondaryLabelColor
        let surface = NSView()
        surface.wantsLayer = true
        surface.layer?.backgroundColor = NSColor.windowBackgroundColor.withAlphaComponent(0.82).cgColor
        fill(surface, in: material)
        fill(column([row([close, NSView(), title]), scroll, caption], insets: 14), in: surface)
        windowSurface = material
        panel.contentView = material
    }

    func showApps(_ targets: [AppTarget], step: Int, front: pid_t?) {
        if active && !manual { move(step); return }
        cancel()
        activationID = UUID()
        pendingFocus?.cancel()
        guard !targets.isEmpty else { return }
        active = true
        manual = false
        browsingApps = true
        apps = targets
        let base = step > 0 && targets.first?.pid != front ? -1 : 0
        select(base + step)
        let current = request
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.075) { [weak self] in
            guard let self, self.active, self.request == current else { return }
            self.presentApps()
        }
    }

    private func presentApps() {
        isRendering = true
        let width = activeScreen()?.visibleFrame.width ?? 900
        let count = min(apps.count, 9, max(1, Int((width - 64) / 84)))
        let material = NSVisualEffectView()
        panel.contentView = material
        position(width: max(310, CGFloat(count) * 84 + 28), height: 156)
        material.material = .hudWindow
        material.state = .active
        material.blendingMode = .behindWindow
        material.wantsLayer = true
        material.layer?.cornerRadius = 24
        material.layer?.masksToBounds = true
        let icons = AppStrip(frame: material.bounds, capacity: count)
        icons.choose = { [weak self] index in self?.select(index); self?.commit() }
        material.addSubview(icons)
        appStrip = icons
        icons.display(apps, selected: selected)
        panel.orderFrontRegardless()
    }

    func expand() {
        guard active, browsingApps, apps.indices.contains(selected) else { return }
        queuedWindowSteps = 0
        appIndex = selected
        let app = apps[selected]
        browsingApps = false
        request = UUID()
        userNavigated = false
        appStrip = nil
        title.stringValue = app.name
        presentWindows([SwitchWindow(target: app, element: nil, title: app.name, minimized: false)])
        onExpand?(app)
    }

    func collapse() {
        guard active, !manual, !browsingApps else { return }
        request = UUID()
        clearCards()
        windows.removeAll()
        browsingApps = true
        selected = appIndex
        presentApps()
    }

    func showWindows(_ available: [SwitchWindow]) {
        cancel()
        activationID = UUID()
        pendingFocus?.cancel()
        active = true
        manual = true
        title.stringValue = "تبديل النوافذ"
        presentWindows(available)
    }

    private func presentWindows(_ available: [SwitchWindow]) {
        windows = available
        isRendering = true
        panel.contentView = windowSurface
        position(width: max(365, min(905, CGFloat(windows.count) * 175 + 26)))
        selected = 0
        render()
        if manual { panel.makeKeyAndOrderFront(nil); panel.makeFirstResponder(panel) }
        else { panel.orderFrontRegardless() }
    }

    private func activeScreen() -> NSScreen? {
        let pointer = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(pointer) } ?? NSScreen.main
    }

    func displaySample(_ sample: [SwitchWindow]) {
        showWindows(sample)
        move(1)
    }

    private func position(width: CGFloat, height: CGFloat = 246) {
        guard let screen = activeScreen() else { return }
        let frame = screen.visibleFrame
        let width = min(width, frame.width - 36)
        let size = NSSize(width: width, height: height)
        panel.setFrame(NSRect(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2,
                              width: size.width, height: size.height), display: true)
    }

    func update(_ refreshed: [SwitchWindow]) {
        guard active, !browsingApps, !userNavigated, windows.indices.contains(selected) else { return }
        if !manual, refreshed.contains(where: { $0.target.pid != apps[appIndex].pid }) { return }
        let prior = windows[selected]
        let exact = refreshed.firstIndex { candidate in
            guard let a = prior.element, let b = candidate.element else { return false }
            return CFEqual(a, b)
        }
        guard let index = exact ?? refreshed.firstIndex(where: { $0.target.pid == prior.target.pid }) else { return }
        if isRendering {
            request = UUID()
            clearCards()
        }
        windows = refreshed
        if isRendering { position(width: max(365, min(905, CGFloat(windows.count) * 175 + 26))) }
        if windows.count > 1, queuedWindowSteps != 0 {
            userNavigated = true
            select(index + queuedWindowSteps)
            queuedWindowSteps = 0
        } else {
            select(index)
        }
    }

    func move(_ amount: Int) {
        guard active else { return }
        if !browsingApps && windows.count == 1 {
            queuedWindowSteps += amount
            return
        }
        userNavigated = true
        select(selected + amount)
    }

    private func select(_ index: Int) {
        if browsingApps {
            selected = (index % apps.count + apps.count) % apps.count
            appStrip?.display(apps, selected: selected)
            return
        }
        guard !windows.isEmpty else { return }
        selected = (index % windows.count + windows.count) % windows.count
        if isRendering { render() }
    }

    private func render() {
        guard !windows.isEmpty else {
            caption.stringValue = "افتح تطبيقًا بنافذة ثم حاول مرة أخرى."
            return
        }
        // Only build cards near the selection, even with hundreds of open windows.
        let start = min(max(0, selected - 2), max(0, windows.count - 5))
        let range = start..<min(start + 5, windows.count)
        for index in Array(cards.keys) where !range.contains(index) {
            if let card = cards.removeValue(forKey: index) {
                strip.removeArrangedSubview(card)
                card.removeFromSuperview()
                attempted.remove(index)
            }
        }
        for index in range {
            let window = windows[index]
            if cards[index] == nil {
                let card = WindowCard(window: window, image: NSRunningApplication(processIdentifier: window.target.pid)?.icon)
                card.activate = { [weak self] in self?.select(index); self?.commit() }
                cards[index] = card
                strip.insertArrangedSubview(card, at: index - start)
            }
            cards[index]?.highlight(index == selected)
        }
        strip.layoutSubtreeIfNeeded()
        if let card = cards[selected] { strip.scrollToVisible(card.frame.insetBy(dx: -6, dy: 0)) }
        let action = manual ? "↵ للاختيار" : "↑ للتطبيقات  ·  أفلت ⌘ للاختيار"
        caption.stringValue = "\(selected + 1) من \(windows.count)   ·   \(action)   ·   Esc للإلغاء"
        loadPreviews(around: selected)
    }

    private func loadPreviews(around index: Int) {
        guard previewsEnabled, windows.contains(where: { $0.element != nil }), #available(macOS 14, *), previewTask == nil else { return }
        let current = request
        let indices = [index, index - 1, index + 1, index - 2, index + 2]
            .filter { cards[$0] != nil && !attempted.contains($0) }
        guard !indices.isEmpty, attempted.count < 12 else { return }
        previewTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.request == current {
                    self.previewTask = nil
                    if self.selected != index { self.loadPreviews(around: self.selected) }
                }
            }
            let cached = self.previewSource as? WindowPreviewSource
            let source: WindowPreviewSource?
            if let cached { source = cached } else { source = await WindowPreviewSource.load() }
            guard self.request == current, let source else { return }
            self.previewSource = source
            for candidate in indices {
                guard !Task.isCancelled, self.request == current, self.attempted.count < 12 else { break }
                self.attempted.insert(candidate)
                if let image = await source.image(for: self.windows[candidate]),
                   self.request == current, !Task.isCancelled {
                    self.cards[candidate]?.setPreview(image)
                }
            }
        }
    }

    var selectedWindow: SwitchWindow? {
        if browsingApps {
            let app = apps[selected]
            return SwitchWindow(target: app, element: nil, title: app.name, minimized: false)
        }
        return windows.indices.contains(selected) ? windows[selected] : nil
    }

    @objc func commit() {
        let chosen = selectedWindow
        cancel()
        guard let chosen, let app = NSRunningApplication(processIdentifier: chosen.target.pid),
              !app.isTerminated else { return }
        if app.isHidden { app.unhide() }
        let ticket = activationID
        let prior = NSWorkspace.shared.frontmostApplication?.processIdentifier
        onSelectApp?(chosen.target.pid)
        _ = app.activate(options: [.activateIgnoringOtherApps])
        // Give the system time to switch Spaces. A later choice supersedes this request.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) { [weak self] in
            guard let self, self.activationID == ticket, !app.isTerminated else { return }
            let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
            guard front == prior || front == chosen.target.pid || front == nil else { return }
            if !app.isActive {
                self.queue.async {
                    guard !app.isTerminated, !app.isActive,
                          NSWorkspace.shared.frontmostApplication?.processIdentifier == prior else { return }
                    AXUIElementSetAttributeValue(DesktopAccess.application(chosen.target.pid),
                                                 kAXFrontmostAttribute as CFString, kCFBooleanTrue)
                }
            }
        }
        let operation = BlockOperation()
        operation.addExecutionBlock { [weak operation] in
            guard let operation, !operation.isCancelled, !app.isTerminated else { return }
            if chosen.element != nil {
                DesktopAccess.raise(chosen)
            } else if let list = DesktopAccess.windows(for: chosen.target), let first = list.first,
                      list.allSatisfy({ $0.minimized }), !operation.isCancelled, app.isActive {
                DesktopAccess.raise(first)
            }
        }
        pendingFocus = operation
        queue.async { operation.start() }
    }

    func windowDidResignKey(_ notification: Notification) {
        if manual && active { cancel() }
    }

    @objc func cancel() {
        request = UUID()
        active = false
        queuedWindowSteps = 0
        browsingApps = false
        apps.removeAll()
        appStrip = nil
        isRendering = false
        userNavigated = false
        clearCards()
        windows.removeAll()
        selected = 0
        if panel.isVisible { panel.orderOut(nil) }
        if panel.contentView !== windowSurface { panel.contentView = nil }
    }

    private func clearCards() {
        previewTask?.cancel()
        previewTask = nil
        previewSource = nil
        attempted.removeAll()
        for card in cards.values { strip.removeArrangedSubview(card); card.removeFromSuperview() }
        cards.removeAll()
    }
}
