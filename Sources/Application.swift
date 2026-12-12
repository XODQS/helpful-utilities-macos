// SPDX-FileCopyrightText: 2026 Helpful Utilities contributors
// SPDX-License-Identifier: GPL-2.0-only

import AppKit
import ServiceManagement

private let appName = "الخدمات المساعدة"

@MainActor
final class UtilitiesApp: NSObject, NSApplicationDelegate, NSPopoverDelegate, NSWindowDelegate {
    private enum Preference {
        static let recording = "ClipboardRecording"
        static let commandTab = "CommandTab"
        static let commandHold = "CommandHold"
        static let commandMode = "RightCommandGesture"
        static let legacySingleCommandHold = "SingleRightCommandHold"
        static let commandHoldDelay = "RightCommandHoldDelay"
        static let clipboardKey = "ClipboardShortcut"
        static let previews = "WindowPreviews"
    }

    private enum Section: Int {
        case clipboard, notes, shortcuts, windows
    }

    private let preferences: UserDefaults
    private let store: LocalStore
    private let history: ClipboardHistory
    private let keys = GlobalKeys()
    private let popover = NSPopover()
    private let shortcutQueue = DispatchQueue(label: "helpful.shortcut-access", qos: .userInitiated)
    private var statusItem: NSStatusItem?
    private var shell: NSStackView?
    private var tabBar: NSSegmentedControl?
    private var body: NSView?
    private var section: Section = .clipboard
    private var shortcutRequest = UUID()
    private var refreshWork: DispatchWorkItem?
    private var holdRequest = UUID()
    private var pageRead: BlockOperation?
    private var overlayRead: BlockOperation?
    private var cachedMenu: (pid: pid_t, time: TimeInterval, commands: [Shortcut])?
    private var windowsPane: WindowPane?
    private let menuSize = NSSize(width: 562, height: 481)
    private var previousApp: NSRunningApplication?
    private var clipboardDestination: NSRunningApplication?
    private let windowCatalog = WindowCatalog()
    private var recentApps: [pid_t] = []
    private var requestedFront: (pid: pid_t, origin: pid_t?, time: TimeInterval)?
    private var wakeObserver: NSObjectProtocol?
    private var appChanges: NSObjectProtocol?
    private var activeChanges: NSObjectProtocol?
    private var keysInstalled = false
    private var currentKeyConfig: (Bool, Bool, Bool)?
    private var demoWindow: NSWindow?
    private var notes: NotesPane?
    private var clipboard: ClipPane?
    private var shortcuts: ShortcutBoard?
    private var shortcutOverlay: NSPanel?
    private var switcher: WindowSwitcher?
    private let testMode: Bool
    private let benchmarkMode: Bool

    init(testMode: Bool, benchmarkMode: Bool) {
        self.testMode = testMode
        self.benchmarkMode = benchmarkMode
        if testMode || benchmarkMode {
            store = LocalStore(directory: FileManager.default.temporaryDirectory
                .appendingPathComponent("HelpfulUtilitiesUITest-\(UUID().uuidString)"))
            preferences = UserDefaults(suiteName: "HelpfulUtilitiesUITest") ?? .standard
            let board = NSPasteboard.withUniqueName()
            history = ClipboardHistory(board: board, store: store)
            if testMode {
                for label in ["https://developer.apple.com/documentation/appkit",
                              "تنظيم الأفكار قبل اجتماع الفريق",
                              "مسودة البريد — النسخة النهائية",
                              "Design review · Friday at 10:30",
                              "ملاحظات المشروع والخطوات التالية"] {
                    board.clearContents()
                    board.setString(label, forType: .string)
                    history.poll()
                }
            }
        } else {
            store = .standard
            preferences = .standard
            history = ClipboardHistory(store: store)
        }
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if !testMode, !benchmarkMode {
            preferences.register(defaults: [Preference.commandTab: true, Preference.clipboardKey: true])
        }
        installEditMenu()
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = symbol("square.grid.2x2")
        item.button?.toolTip = "الخدمات المساعدة — الحافظة والملاحظات والاختصارات"
        item.button?.setAccessibilityLabel(appName)
        item.button?.target = self
        item.button?.action = #selector(statusPressed(_:))
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        statusItem = item
        popover.behavior = .transient
        popover.animates = false
        popover.delegate = self

        history.onChange = { [weak self] in
            guard let self, self.section == .clipboard, self.popover.isShown || self.testMode else { return }
            self.refreshClipboard()
        }
        history.setRecording(benchmarkMode || preferences.bool(forKey: Preference.recording))
        previousApp = NSWorkspace.shared.frontmostApplication
        appChanges = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self,
                      let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                      app.processIdentifier != getpid() else { return }
                guard app.activationPolicy == .regular else { return }
                self.previousApp = app
                self.requestedFront = nil
                self.recentApps.removeAll { $0 == app.processIdentifier }
                self.recentApps.insert(app.processIdentifier, at: 0)
                if self.recentApps.count > 40 { self.recentApps.removeLast() }
            }
        }
        activeChanges = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.installKeys() } }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.keys.stop()
                self?.keysInstalled = false
                self?.switcher?.cancel()
                self?.installKeys()
            }
        }
        keys.onExpand = { [weak self] in self?.switcher?.expand() }
        keys.onCollapse = { [weak self] in self?.switcher?.collapse() }
        keys.onClipboard = { [weak self] in self?.toggleClipboard() }
        keys.onCycle = { [weak self] step in self?.showWindows(step: step) }
        keys.onCommit = { [weak self] in self?.switcher?.commit() }
        keys.onCancel = { [weak self] in self?.switcher?.cancel() }
        keys.onCommandTap = { [weak self] in self?.toggleShortcutPage() }
        keys.onCommandHold = { [weak self] in self?.showShortcutOverlay() }
        keys.onCommandEnd = { [weak self] in self?.hideShortcutOverlay() }
        installKeys()
        if !testMode, !benchmarkMode, DesktopAccess.allowed, preferences.bool(forKey: Preference.commandTab) {
            let visible = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
            for item in visible where item[kCGWindowLayer as String] as? Int == 0 {
                if let pid = item[kCGWindowOwnerPID as String] as? pid_t, !recentApps.contains(pid) { recentApps.append(pid) }
            }
            if let pid = previousApp?.processIdentifier, !recentApps.contains(pid) {
                recentApps.insert(pid, at: 0)
            }
        }

        if !testMode && !benchmarkMode {
            DispatchQueue.main.async { [weak self] in self?.prepareMenu() }
        }
        if testMode {
            let model = NoteStore(store: store)
            try? model.save("أفكار للمشروع\n\nراجع **التصميم** يوم الأحد.\nابدأ بالملاحظات السريعة.", at: 0)
            openSection(.clipboard)
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if notes?.flush() == false {
            alert("تعذّر حفظ الملاحظة", detail: "انسخ النص من المحرر قبل إغلاق التطبيق.")
            return .terminateCancel
        }
        return .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        keys.stop()
        history.setRecording(false)
        history.flushWrites()
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
        if let appChanges { NSWorkspace.shared.notificationCenter.removeObserver(appChanges) }
        if let activeChanges { NotificationCenter.default.removeObserver(activeChanges) }
        if testMode || benchmarkMode { try? FileManager.default.removeItem(at: store.directory) }
    }

    func popoverShouldClose(_ popover: NSPopover) -> Bool { notes?.flush() != false }
    func windowShouldClose(_ sender: NSWindow) -> Bool { notes?.flush() != false }

    private func installEditMenu() {
        let main = NSMenu()
        let appMenu = NSMenu(title: appName)
        appMenu.addItem(withTitle: "إنهاء \(appName)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let edit = NSMenu(title: "تحرير")
        for (name, action, key) in [
            ("تراجع", "undo:", "z"), ("إعادة", "redo:", "Z"),
            ("قص", "cut:", "x"), ("نسخ", "copy:", "c"),
            ("لصق", "paste:", "v"), ("تحديد الكل", "selectAll:", "a")
        ] {
            edit.addItem(withTitle: name, action: NSSelectorFromString(action), keyEquivalent: key)
        }
        for menu in [appMenu, edit] {
            let item = NSMenuItem()
            item.submenu = menu
            main.addItem(item)
        }
        NSApp.mainMenu = main
    }

    @objc private func statusPressed(_ sender: NSStatusBarButton) {
        if NSApp.currentEvent?.type == .rightMouseUp {
            showSettings(sender)
        } else {
            toggleClipboard()
        }
    }

    private func toggleClipboard() {
        if popover.isShown, section == .clipboard { popover.performClose(nil); return }
        openSection(.clipboard)
    }

    private func toggleShortcutPage() {
        if popover.isShown, section == .shortcuts { popover.performClose(nil); return }
        openSection(.shortcuts)
    }

    private func createShell() -> NSStackView {
        if let shell { return shell }
        let tabs = NSSegmentedControl(labels: ["الحافظة", "الملاحظات", "الاختصارات", "النوافذ"],
                                      trackingMode: .selectOne, target: self, action: #selector(selectTab(_:)))
        tabs.segmentStyle = .rounded
        tabs.controlSize = .large
        tabs.heightAnchor.constraint(greaterThanOrEqualToConstant: 30).isActive = true
        for (i, image) in ["clipboard", "note.text", "keyboard", "rectangle.on.rectangle"].enumerated() {
            tabs.setWidth(114, forSegment: i)
            tabs.setImage(symbol(image, size: 12), forSegment: i)
            tabs.setImageScaling(.scaleProportionallyDown, forSegment: i)
            tabs.setToolTip(tabs.label(forSegment: i), forSegment: i)
        }
        let gear = iconButton("gearshape", title: "إعدادات الخدمات المساعدة", target: self, action: #selector(showSettings(_:)))
        gear.contentTintColor = .secondaryLabelColor
        gear.widthAnchor.constraint(equalToConstant: 26).isActive = true
        let top = row([tabs, NSView(), gear])
        top.alignment = .centerY
        top.heightAnchor.constraint(equalToConstant: 51).isActive = true
        top.edgeInsets = .init(top: 12, left: 13, bottom: 7, right: 13)
        let body = NSView()
        let shell = column([top, NSBox.separator(), body], insets: 0)
        shell.spacing = 0
        self.shell = shell
        tabBar = tabs
        self.body = body
        return shell
    }

    private func prepareMenu() {
        guard popover.contentViewController == nil else { return }
        let controller = NSViewController()
        let root = createShell()
        root.frame = NSRect(origin: .zero, size: menuSize)
        controller.view = root
        popover.contentViewController = controller
        popover.contentSize = menuSize
        let view = clipboardPane()
        if let body { fill(view, in: body) }
        refreshClipboard()
        root.layoutSubtreeIfNeeded()
    }

    private func clipboardPane() -> ClipPane {
        if let clipboard { return clipboard }
        let view = ClipPane()
        view.choose = { [weak self] clip in
            guard let self else { return }
            self.history.copy(clip)
            self.popover.performClose(nil)
            if !self.testMode { self.clipboardDestination?.activate() }
        }
        view.remove = { [weak self] clip in self?.history.remove(clip) }
        view.startRecording = { [weak self] in self?.toggleRecording() }
        view.dismiss = { [weak self] in self?.popover.performClose(nil) }
        clipboard = view
        return view
    }

    @objc private func selectTab(_ sender: NSSegmentedControl) {
        guard let selection = Section(rawValue: sender.selectedSegment), selection != section else { return }
        openSection(selection)
    }

    private func endSection() {
        switch section {
        case .windows:
            windowsPane?.stop()
            refreshWork?.cancel()
            windowCatalog.stop()
        case .shortcuts:
            shortcutRequest = UUID()
            pageRead?.cancel()
            pageRead = nil
        default: break
        }
    }

    func popoverDidClose(_ notification: Notification) { endSection() }

    private func openSection(_ selection: Section) {
        guard notes?.flush() != false else { tabBar?.selectedSegment = section.rawValue; return }
        if !testMode { prepareMenu() }
        let shell = createShell()
        guard let body else { return }
        endSection()
        section = selection
        tabBar?.selectedSegment = selection.rawValue
        let content: NSView
        switch selection {
        case .clipboard:
            clipboardDestination = frontmost()
            content = clipboardPane()
            refreshClipboard()
        case .notes:
            if notes == nil { notes = NotesPane(model: NoteStore(store: store)) }
            guard let notes else { return }
            content = notes
        case .shortcuts:
            if shortcuts == nil { shortcuts = makeShortcutBoard(transient: false) }
            guard let shortcuts else { return }
            shortcuts.search.stringValue = ""
            content = shortcuts
            loadShortcutPage(target: frontmost().map(AppTarget.init), view: shortcuts)
        case .windows:
            if windowsPane == nil {
                let pane = WindowPane()
                pane.onChoose = { [weak self] window in
                    guard let self, !self.testMode else { return }
                    self.popover.performClose(nil)
                    self.windowSwitcher().activate(window)
                }
                pane.onDismiss = { [weak self] in self?.popover.performClose(nil) }
                pane.onEnable = { [weak self] in self?.enablePreviews() }
                windowsPane = pane
            }
            guard let windowsPane else { return }
            content = windowsPane
            showWindowGrid()
        }
        if content.superview !== body { fill(content, in: body) }
        for child in body.subviews { child.isHidden = child !== content }
        if testMode {
            if demoWindow == nil {
                let window = NSWindow(contentRect: NSRect(origin: .zero, size: menuSize),
                                      styleMask: [.titled, .closable], backing: .buffered, defer: true)
                window.title = appName
                window.isReleasedWhenClosed = false
                window.delegate = self
                window.contentView = shell
                window.center()
                demoWindow = window
            }
            demoWindow?.makeKeyAndOrderFront(nil)
        } else if !popover.isShown, let anchor = statusItem?.button {
            popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
            NSApp.activate(ignoringOtherApps: true)
            shell.window?.makeKey()
        }
        switch selection {
        case .clipboard:
            clipboard?.prepare()
            DispatchQueue.main.async { [weak self] in
                guard let self, self.popover.isShown, self.section == .clipboard,
                      self.preferences.bool(forKey: Preference.recording) else { return }
                self.history.poll()
            }
        case .notes: notes?.focus()
        case .shortcuts: shell.window?.makeFirstResponder(shortcuts?.search)
        case .windows: shell.window?.makeFirstResponder(windowsPane?.search)
        }
    }

    private func showWindowGrid() {
        if testMode {
            let names = ["Finder", "Safari", "Mail", "Notes", "Calendar", "Maps", "Music"]
            windowsPane?.start(names.enumerated().map {
                .application(AppTarget(pid: pid_t(100000 + $0.offset), name: $0.element))
            }, previews: false, offerEnable: false)
            return
        }
        let targets = orderedTargets(front: frontmost()?.processIdentifier)
        var previews = false
        var offerEnable = false
        if #available(macOS 14, *) {
            previews = preferences.bool(forKey: Preference.previews) && CGPreflightScreenCaptureAccess()
            offerEnable = !previews
        }
        windowsPane?.start(windowCatalog.snapshot(targets), previews: previews, offerEnable: offerEnable)
        if DesktopAccess.allowed { refreshWindows(targets) }
    }

    private func refreshClipboard() {
        clipboard?.update(history.clips, recording: preferences.bool(forKey: Preference.recording),
                          storageIssue: history.saveFailed, shortcutEnabled: keysInstalled && preferences.bool(forKey: Preference.clipboardKey))
    }

    private func frontmost() -> NSRunningApplication? {
        if let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier != getpid() { return front }
        return previousApp?.isTerminated == false ? previousApp : nil
    }

    @objc private func showSettings(_ sender: NSView) {
        installKeys()
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector, checked: Bool? = nil) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            if let checked { item.state = checked ? .on : .off }
            menu.addItem(item)
        }
        add("تسجيل الحافظة النصية", #selector(toggleRecording), checked: preferences.bool(forKey: Preference.recording))
        add("فتح الحافظة بـ ⌃⌥V", #selector(toggleClipboardKey), checked: preferences.bool(forKey: Preference.clipboardKey))
        add("مبدّل التطبيقات بـ ⌘⇥", #selector(toggleCommandTab), checked: preferences.bool(forKey: Preference.commandTab))
        add("عرض الاختصارات بمفتاح ⌘ اليمين", #selector(toggleCommandHold),
            checked: preferences.bool(forKey: Preference.commandHold))
        addShortcutSettings(to: menu)
        if #available(macOS 14, *) {
            add("عرض صور مصغّرة للنوافذ", #selector(togglePreviews), checked: preferences.bool(forKey: Preference.previews))
        }
        if !keysInstalled || !DesktopAccess.allowed {
            add("إعداد أذونات macOS…", #selector(requestPermissions))
        }
        if #available(macOS 13, *), !testMode {
            add("فتح عند تسجيل الدخول", #selector(toggleLogin), checked: SMAppService.mainApp.status == .enabled)
        }
        menu.addItem(.separator())
        add("مسح سجل الحافظة…", #selector(clearClipboard))
        add("إنهاء التطبيق", #selector(quit))
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.minY), in: sender)
    }

    private var commandMode: RightCommandMode {
        if let value = preferences.object(forKey: Preference.commandMode) as? Int,
           let mode = RightCommandMode(rawValue: value) { return mode }
        if let previous = preferences.object(forKey: Preference.legacySingleCommandHold) as? Bool {
            return previous ? .singleHold : .doubleHold
        }
        return .tap
    }

    private var commandHoldDelay: TimeInterval {
        let stored = preferences.double(forKey: Preference.commandHoldDelay)
        return (0.2...2.0).contains(stored) ? stored : commandMode == .singleHold ? 1.0 : 0.2
    }

    private func addShortcutSettings(to menu: NSMenu) {
        let submenu = NSMenu()
        func option(_ title: String, action: Selector, tag: Int, selected: Bool) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.tag = tag
            item.state = selected ? .on : .off
            submenu.addItem(item)
        }
        for (mode, label) in [(RightCommandMode.tap, "ضغطة واحدة ثم الإفلات"),
                              (.singleHold, "ضغطة مطوّلة واحدة"), (.doubleHold, "ضغطتان ثم الاستمرار")] {
            option(label, action: #selector(changeShortcutGesture(_:)), tag: mode.rawValue, selected: commandMode == mode)
        }
        if commandMode != .tap {
            submenu.addItem(.separator())
            for (milliseconds, label) in [(200, "0.2 ثانية"), (500, "0.5 ثانية"), (1000, "ثانية واحدة"), (2000, "ثانيتان")] {
                option(label, action: #selector(changeShortcutDelay(_:)), tag: milliseconds,
                       selected: Int((commandHoldDelay * 1000).rounded()) == milliseconds)
            }
        }
        let item = NSMenuItem(title: "طريقة عرض الاختصارات ومهلة الظهور", action: nil, keyEquivalent: "")
        item.submenu = submenu
        menu.addItem(item)
    }

    @objc private func changeShortcutGesture(_ item: NSMenuItem) {
        preferences.set(item.tag, forKey: Preference.commandMode)
        installKeys()
    }

    @objc private func changeShortcutDelay(_ item: NSMenuItem) {
        preferences.set(Double(item.tag) / 1000, forKey: Preference.commandHoldDelay)
        installKeys()
    }

    @objc private func quit() { NSApp.terminate(nil) }

    @objc private func toggleRecording() {
        let enabled = !preferences.bool(forKey: Preference.recording)
        preferences.set(enabled, forKey: Preference.recording)
        history.setRecording(enabled)
        refreshClipboard()
    }

    @objc private func toggleClipboardKey() { toggleKey(Preference.clipboardKey) }
    @objc private func toggleCommandTab() { toggleKey(Preference.commandTab) }
    @objc private func toggleCommandHold() { toggleKey(Preference.commandHold) }

    private func toggleKey(_ key: String) {
        let enabled = !preferences.bool(forKey: key)
        preferences.set(enabled, forKey: key)
        installKeys()
        refreshClipboard()
        if enabled, !keysInstalled { requestPermissions() }
    }

    @objc private func requestPermissions() {
        if !DesktopAccess.allowed { DesktopAccess.request(); return }
        installKeys()
        if !keysInstalled {
            _ = CGRequestListenEventAccess()
            alert("تفعيل اختصارات لوحة المفاتيح",
                  detail: "اسمح للتطبيق ضمن الخصوصية والأمان ← مراقبة الإدخال، ثم أعد فتحه إذا طلب macOS ذلك.")
        }
    }

    @objc private func togglePreviews() {
        let enabled = !preferences.bool(forKey: Preference.previews)
        preferences.set(enabled, forKey: Preference.previews)
        if enabled { enablePreviews() }
        else if popover.isShown, section == .windows { showWindowGrid() }
    }

    private func enablePreviews() {
        guard !testMode else { return }
        preferences.set(true, forKey: Preference.previews)
        if !CGPreflightScreenCaptureAccess(), !CGRequestScreenCaptureAccess() {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
        }
        if popover.isShown, section == .windows { showWindowGrid() }
    }

    @available(macOS 13, *)
    @objc private func toggleLogin() {
        do {
            let service = SMAppService.mainApp
            if service.status == .enabled || service.status == .requiresApproval {
                try service.unregister()
            } else {
                try service.register()
                if service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
            }
        } catch {
            alert("تعذّر تغيير الفتح عند تسجيل الدخول", detail: error.localizedDescription)
        }
    }

    private func installKeys() {
        guard !testMode, !benchmarkMode else { return }
        keys.commandMode = commandMode
        keys.commandHoldDelay = commandHoldDelay
        let config = (preferences.bool(forKey: Preference.commandTab), preferences.bool(forKey: Preference.commandHold),
                      preferences.bool(forKey: Preference.clipboardKey))
        if keysInstalled, let currentKeyConfig, currentKeyConfig == config, keys.isHealthy { return }
        if !DesktopAccess.allowed, config.0 || config.1 || config.2 {
            if keysInstalled { keys.stop() }
            keysInstalled = false
            currentKeyConfig = nil
            return
        }
        currentKeyConfig = config
        keysInstalled = keys.configure(windows: config.0, shortcuts: config.1, clipboard: config.2)
    }

    private func alert(_ message: String, detail: String) {
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = detail
        alert.addButton(withTitle: "حسنًا")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    @objc private func clearClipboard() {
        let confirm = NSAlert()
        confirm.messageText = "مسح سجل الحافظة؟"
        confirm.addButton(withTitle: "مسح")
        confirm.addButton(withTitle: "إلغاء")
        if confirm.runModal() == .alertFirstButtonReturn { history.clear() }
    }

    private func makeShortcutBoard(transient: Bool) -> ShortcutBoard {
        let view = ShortcutBoard(transient: transient)
        view.onDismiss = { [weak self] in self?.popover.performClose(nil) }
        view.onPrint = { [weak self] name, commands in
            guard let self else { return }
            self.hideShortcutOverlay()
            self.popover.performClose(nil)
            NSApp.activate(ignoringOtherApps: true)
            ShortcutPrinting.run(app: name, commands: commands)
        }
        return view
    }

    private func performShortcut(_ shortcut: Shortcut, target: AppTarget) {
        if let screenshot = shortcut.screenshot {
            hideShortcutOverlay()
            popover.performClose(nil)
            if let app = NSRunningApplication(processIdentifier: target.pid), !app.isTerminated { _ = app.activate() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
                screenshot.run { message in self?.alert("لقطات الشاشة", detail: message) }
            }
            return
        }
        guard let app = NSRunningApplication(processIdentifier: target.pid), !app.isTerminated else {
            alert("التطبيق مغلق", detail: "افتح التطبيق وأعد عرض قائمة اختصاراته.")
            return
        }
        hideShortcutOverlay()
        popover.performClose(nil)
        _ = app.activate()
        shortcutQueue.async { [weak self] in
            if !DesktopAccess.press(shortcut, in: target) {
                DispatchQueue.main.async {
                    self?.alert("تعذّر تنفيذ الأمر", detail: "قد تكون حالة قائمة التطبيق تغيّرت. افتح الاختصارات مرة أخرى.")
                }
            }
        }
    }

    private func loadShortcutPage(target: AppTarget?, view: ShortcutBoard) {
        let request = UUID()
        shortcutRequest = request
        view.onChoose = nil
        if testMode {
            view.onChoose = { [weak view] shortcut in
                view?.showStatus("تم اختيار أمر تجريبي: \(shortcut.title)")
            }
            view.update(app: "Finder", shortcuts: Self.sampleShortcuts, caption: "انقر على أمر لتنفيذه")
            return
        }
        guard DesktopAccess.allowed else {
            view.update(app: "اختصارات التطبيق", shortcuts: [], caption: "فعّل إذن التحكم من قائمة الإعدادات ⚙")
            return
        }
        guard let target else {
            view.update(app: "اختصارات التطبيق", shortcuts: [], caption: "افتح تطبيقًا ثم اختر الاختصارات.")
            return
        }
        view.update(app: target.name, shortcuts: [], caption: "جارٍ قراءة قوائم التطبيق…")
        pageRead = loadShortcuts(target: target) { [weak self, weak view] commands in
            guard let self, self.shortcutRequest == request else { return }
            view?.onChoose = { [weak self] shortcut in self?.performShortcut(shortcut, target: target) }
            let caption = commands.allSatisfy { $0.screenshot != nil }
                ? (commands.isEmpty ? "لم تظهر اختصارات في قوائم التطبيق." : "لم تظهر اختصارات في قوائم التطبيق. المعروض اختصارات النظام.")
                : "\(commands.count) اختصار  ·  انقر على أمر لتنفيذه"
            view?.update(app: target.name, shortcuts: commands, caption: caption)
        }
    }

    private func loadShortcuts(target: AppTarget, completion: @escaping ([Shortcut]) -> Void) -> BlockOperation? {
        if let cachedMenu, cachedMenu.pid == target.pid,
           ProcessInfo.processInfo.systemUptime - cachedMenu.time < 3 {
            completion(cachedMenu.commands)
            return nil
        }
        let task = BlockOperation()
        task.addExecutionBlock { [weak self, weak task] in
            guard let task, !task.isCancelled else { return }
            let commands = DesktopAccess.shortcuts(for: target, cancelled: { task.isCancelled })
            guard !task.isCancelled else { return }
            let result = commands + ScreenshotShortcut.entries()
            DispatchQueue.main.async { [weak self] in
                guard let self, !task.isCancelled else { return }
                if !commands.isEmpty {
                    self.cachedMenu = (target.pid, ProcessInfo.processInfo.systemUptime, result)
                }
                completion(result)
            }
        }
        shortcutQueue.async { task.start() }
        return task
    }

    private func showShortcutOverlay() {
        guard let target = frontmost().map(AppTarget.init) else { return }
        hideShortcutOverlay()
        let request = UUID()
        holdRequest = request
        overlayRead = loadShortcuts(target: target) { [weak self] commands in
            guard let self else { return }
            guard self.holdRequest == request else { return }
            let panel = SwitcherPanel(contentRect: NSRect(x: 0, y: 0, width: 720, height: 465),
                                      styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: true)
            panel.title = "اختصارات \(target.name)"
            panel.level = .floating
            panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            let view = self.makeShortcutBoard(transient: true)
            view.onChoose = { [weak self] shortcut in self?.performShortcut(shortcut, target: target) }
            view.update(app: target.name, shortcuts: commands,
                        caption: "انقر على أمر لتنفيذه  ·  أفلت ⌘ اليمين لإغلاق اللوحة")
            panel.contentView = view
            panel.center()
            panel.orderFrontRegardless()
            self.shortcutOverlay = panel
        }
    }

    private func hideShortcutOverlay() {
        holdRequest = UUID()
        overlayRead?.cancel()
        overlayRead = nil
        shortcutOverlay?.orderOut(nil)
        shortcutOverlay = nil
    }

    private func showWindows(step: Int) {
        let switcher = windowSwitcher()
        if switcher.active { switcher.move(step); return }
        let actual = frontmost()?.processIdentifier
        var front = actual
        if let pending = requestedFront, pending.origin == actual,
           ProcessInfo.processInfo.systemUptime - pending.time < 0.3 {
            front = pending.pid
        }
        let targets = orderedTargets(front: front)
        if popover.isShown { popover.performClose(nil) }
        hideShortcutOverlay()
        switcher.previewsEnabled = preferences.bool(forKey: Preference.previews)
        switcher.showApps(targets, step: step, front: front)
    }

    private func refreshWindows(_ targets: [AppTarget]) {
        windowCatalog.onRefresh = { [weak self] in
            guard let self else { return }
            self.refreshWork?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                if self.switcher?.active == true {
                    self.switcher?.update(self.windowCatalog.snapshot(targets))
                } else if self.popover.isShown, self.section == .windows {
                    self.windowsPane?.update(self.windowCatalog.snapshot(targets))
                }
            }
            self.refreshWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.025, execute: work)
        }
        refreshWork?.cancel()
        windowCatalog.refresh(targets)
    }

    private func orderedTargets(front: pid_t?) -> [AppTarget] {
        let ranking = ([front].compactMap { $0 } + recentApps).enumerated()
        var ranks: [pid_t: Int] = [:]
        for (index, pid) in ranking where ranks[pid] == nil { ranks[pid] = index }
        return NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && !$0.isTerminated && $0.processIdentifier != getpid() }
            .map(AppTarget.init).sorted {
                let left = ranks[$0.pid] ?? Int.max
                let right = ranks[$1.pid] ?? Int.max
                return left == right ? $0.pid < $1.pid : left < right
            }
    }

    private func windowSwitcher() -> WindowSwitcher {
        if let switcher { return switcher }
        let view = WindowSwitcher()
        view.onSelectApp = { [weak self] pid in
            guard let self else { return }
            let origin = self.frontmost()?.processIdentifier
            self.requestedFront = (pid, origin, ProcessInfo.processInfo.systemUptime)
            if let origin {
                self.recentApps.removeAll { $0 == origin }
                self.recentApps.insert(origin, at: 0)
            }
        }
        view.onEndExpansion = { [weak self] in
            self?.refreshWork?.cancel()
            self?.windowCatalog.stop()
        }
        view.onExpand = { [weak self, weak view] target in
            guard let self else { return }
            view?.update(self.windowCatalog.snapshot([target]))
            self.refreshWindows([target])
        }
        switcher = view
        return view
    }

    private static let sampleShortcuts = [
        Shortcut(title: "نافذة Finder جديدة", group: "ملف", keys: "⌘N"),
        Shortcut(title: "فتح", group: "ملف", keys: "⌘O"),
        Shortcut(title: "إغلاق النافذة", group: "ملف", keys: "⌘W"),
        Shortcut(title: "عرض بالأيقونات", group: "عرض", keys: "⌘1"),
        Shortcut(title: "عرض كقائمة", group: "عرض", keys: "⌘2"),
        Shortcut(title: "التنزيلات", group: "انتقال", keys: "⌥⌘L"),
        Shortcut(title: "انتقال إلى مجلد", group: "انتقال", keys: "⇧⌘G"),
        Shortcut(title: "نسخ", group: "تحرير", keys: "⌘C"),
        Shortcut(title: "لصق", group: "تحرير", keys: "⌘V", enabled: false)
    ]
}
