// SPDX-FileCopyrightText: 2026 Helpful Utilities contributors
// SPDX-License-Identifier: GPL-2.0-only

import AppKit
import Carbon

@MainActor
func runSelfTests() {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("HelpfulUtilitiesTest-\(UUID())")
    let store = LocalStore(directory: root)
    let board = NSPasteboard.withUniqueName()
    defer {
        board.releaseGlobally()
        try? FileManager.default.removeItem(at: root)
    }

    func check(_ condition: @autoclosure () -> Bool, _ label: String) {
        if !condition() {
            fputs("FAIL: \(label)\n", stderr)
            exit(1)
        }
        print("PASS: \(label)")
    }

    func put(_ value: String, concealed: Bool = false) {
        board.clearContents()
        board.setString(value, forType: .string)
        if concealed {
            board.setData(Data(), forType: .init("org.nspasteboard.ConcealedType"))
        }
    }

    let history = ClipboardHistory(board: board, store: store)
    if !IsSecureEventInputEnabled() {
        put("اختبار A")
        history.poll()
        put("test B")
        history.poll()
        put("اختبار A")
        history.poll()
        check(history.clips.map(\.text) == ["اختبار A", "test B"], "clipboard capture, order, and deduplication")
        put("synthetic sensitive value", concealed: true)
        history.poll()
        put(String(repeating: "x", count: ClipboardHistory.maxBytes + 1))
        history.poll()
        check(history.clips.count == 2, "concealed and oversize clips skipped")
        for i in 1...85 {
            put("item \(i)")
            history.poll()
        }
        check(history.clips.count == 80 && history.clips.first?.text == "item 85", "history bound")
        history.flushWrites()
        let reopened = ClipboardHistory(board: board, store: store)
        check(reopened.clips.count == 80, "history persists")
        reopened.copy(reopened.clips[3])
        reopened.poll()
        check(board.string(forType: .string) == "item 82" && reopened.clips.first?.text == "item 85",
              "restore clipboard without re-recording")
        reopened.clear()
        reopened.flushWrites()
        check(ClipboardHistory(board: board, store: store).clips.isEmpty, "clear persists")
    } else {
        print("SKIP: Clipboard polling tests because Secure Input is active")
    }

    let notes = NoteStore(store: store)
    check(notes.notes.count == 7, "seven independent notes")
    try! notes.save("ملاحظة عربية — **Markdown**", at: 6)
    try! notes.save("First note", at: 0)
    let saved = NoteStore(store: store).notes
    check(saved[0] == "First note" && saved[6] == "ملاحظة عربية — **Markdown**" && saved[1].isEmpty,
          "notes round-trip UTF-8")
    check(DesktopAccess.shortcutLabel(modifiers: 7, key: "A") == "⌃⌥⇧⌘A" &&
          DesktopAccess.shortcutLabel(modifiers: 8, key: "F3") == "F3", "AX shortcut modifiers")
    check((try? notes.save("invalid", at: NoteStore.count)) == nil && notes.notes == saved,
          "out-of-range note write preserves saved notes")
    let tooLarge = String(repeating: "x", count: NoteStore.maxBytes + 1)
    check((try? notes.save(tooLarge, at: 0)) == nil && notes.notes == saved,
          "oversize note write preserves saved notes")

    let current = AppTarget(pid: 11, name: "A")
    let previous = AppTarget(pid: 12, name: "B")
    let last = AppTarget(pid: 13, name: "C")
    let targets = [current, previous, last]
    let frame = CGRect(x: 10, y: 20, width: 900, height: 600)
    let back = CGRect(x: 70, y: 30, width: 700, height: 400)
    let candidates = [
        PreviewCandidate(id: 1, pid: previous.pid, title: "Same", bounds: back, onScreen: true),
        PreviewCandidate(id: 2, pid: current.pid, title: "Hidden", bounds: .zero, onScreen: false),
        PreviewCandidate(id: 3, pid: current.pid, title: "Same", bounds: frame, onScreen: true),
        PreviewCandidate(id: 4, pid: current.pid, title: "Same", bounds: back, onScreen: true)
    ]
    func previewID(_ title: String, _ bounds: CGRect?, minimized: Bool = false) -> CGWindowID? {
        let window = SwitchWindow(target: current, element: AXUIElementCreateApplication(current.pid),
                                  title: title, minimized: minimized, bounds: bounds)
        return PreviewCandidate.match(window, in: candidates)
    }
    check(PreviewCandidate.match(.application(current), in: candidates) == 3,
          "app strip picks the front on-screen window for the correct process")
    check(PreviewCandidate.match(.application(last), in: candidates) == nil,
          "windowless app never borrows a different app's thumbnail")
    check(previewID("Same", back) == 4, "size and position disambiguate duplicate titles")
    check(previewID("Edited", frame.offsetBy(dx: 1, dy: 1)) == 3, "title changes and pixel rounding")
    check(previewID("Same", nil) == nil, "ambiguous window does not show another preview")
    check(previewID("Same", frame, minimized: true) == nil, "minimized windows use a fallback")
    let gate = DispatchSemaphore(value: 0)
    let catalog = WindowCatalog { app in
        guard app.pid == current.pid else { return app.pid == previous.pid ? nil : [] }
        guard gate.wait(timeout: .now() + 2) == .success else { return nil }
        return ["A1", "A2"].map { SwitchWindow(target: app, element: nil, title: $0, minimized: false) }
    }
    var refreshed = false
    catalog.onRefresh = { refreshed = true }
    catalog.refresh(targets)
    let initial = catalog.snapshot(targets)
    check(initial.map(\.title) == ["A", "B", "C"], "all apps selectable during slow window discovery")
    gate.signal()
    let until = Date(timeIntervalSinceNow: 3)
    while !refreshed && Date() < until {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.005))
    }
    let full = catalog.snapshot(targets)
    check(refreshed && full.map(\.title) == ["A1", "B", "C", "A2"],
          "unresponsive and windowless apps retained, extra windows listed after apps")
    _ = NSApplication.shared
    let switcher = WindowSwitcher()
    switcher.showApps(targets, step: 1, front: current.pid)
    check(switcher.selectedWindow?.target.pid == previous.pid, "quick switch selects previous app before panel opens")
    switcher.update(full)
    check(switcher.selectedWindow?.target.pid == previous.pid, "refresh preserves quick-switch selection")
    switcher.move(1)
    switcher.update(initial)
    switcher.move(1)
    check(switcher.selectedWindow?.title == "A", "additional windows never duplicate apps in the cycle")
    switcher.expand()
    switcher.move(1)
    switcher.update(full.filter { $0.target.pid == current.pid })
    check(switcher.selectedWindow?.title == "A2", "Down opens the selected app’s windows")
    switcher.collapse()
    check(switcher.selectedWindow?.title == "A", "Up restores previous app selection")
    switcher.move(-1)
    check(switcher.selectedWindow?.title == "C", "reverse from first app wraps correctly")
    switcher.cancel()
    switcher.showApps(targets, step: 1, front: nil)
    check(switcher.selectedWindow?.title == "A", "unknown foreground selects the first app")
    switcher.cancel()
    switcher.showApps([], step: 1, front: nil)
    check(!switcher.active, "empty input leaves no stuck panel")
    switcher.showApps(targets, step: 1, front: current.pid)
    for _ in 0..<1000 { switcher.move(1) }
    check(switcher.selectedWindow?.title == "C", "repeated Tab preserves stable order")
    switcher.cancel()
    switcher.showApps(targets, step: -1, front: current.pid)
    check(switcher.selectedWindow?.target.pid == last.pid, "reverse cycle wraps to last app")
    switcher.cancel()
    check(!switcher.active && switcher.selectedWindow == nil, "cancel clears selection")
    let pane = WindowPane()
    let pages = (0..<9).map { SwitchWindow.application(AppTarget(pid: pid_t(99000 + $0), name: "Test \($0)")) }
    var chosen = ""
    pane.onChoose = { chosen = $0.title }
    pane.start(pages, previews: false, offerEnable: false)
    let editor = NSTextView()
    func press(_ key: Selector) { _ = pane.control(pane.search, textView: editor, doCommandBy: key) }
    press(#selector(NSResponder.moveDown(_:)))
    press(#selector(NSResponder.moveDown(_:)))
    press(#selector(NSResponder.insertNewline(_:)))
    check(chosen == "Test 6", "grid navigation reaches the next page")
    pane.search.stringValue = "Test 8"
    pane.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
    press(#selector(NSResponder.insertNewline(_:)))
    check(chosen == "Test 8", "window search opens the filtered item")
    pane.stop()
    let boardView = ShortcutBoard(transient: false)
    boardView.onChoose = { chosen = $0.title }
    boardView.update(app: "Test", shortcuts: [
        Shortcut(title: "Disabled", group: "File", keys: "⌘A", enabled: false),
        Shortcut(title: "First", group: "File", keys: "⌘B"),
        Shortcut(title: "Second", group: "Edit", keys: "⌘C")
    ], caption: "")
    func accept() {
        _ = boardView.control(boardView.search, textView: editor, doCommandBy: #selector(NSResponder.insertNewline(_:)))
    }
    accept()
    check(chosen == "First", "shortcut navigation skips unavailable commands")
    boardView.search.stringValue = "⌘C"
    boardView.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
    accept()
    check(chosen == "Second", "keyboard selection matches shortcut search")
    boardView.search.stringValue = "Missing"
    boardView.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
    chosen = ""
    accept()
    check(chosen.isEmpty, "empty results never execute a stale shortcut")
    var gesture = CommandGesture()
    check(!gesture.update(down: true, time: 1), "first Command press does not trigger")
    check(!gesture.update(down: false, time: 1.05), "Command release does not trigger")
    check(gesture.update(down: true, time: 1.2), "quick second Command press triggers")
    check(!gesture.update(down: false, time: 1.4), "second release resets gesture")
    check(!gesture.update(down: true, time: 2), "later Command press starts a new gesture")

    var longPress = CommandGesture()
    check(longPress.update(down: true, time: 1, singleHold: true), "single-hold mode schedules on the first press")
    check(!longPress.update(down: true, time: 1.1, singleHold: true), "repeated flags do not reschedule the hold")
    check(!longPress.update(down: false, time: 1.2, singleHold: true), "releasing the key ends single-hold mode")
}
