// SPDX-FileCopyrightText: 2026 Helpful Utilities contributors
// SPDX-License-Identifier: GPL-2.0-only

import AppKit

final class SwitcherPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// The keyboard session owns a stable app order. Only Down enters the window list.
@MainActor
final class WindowSwitcher {
    private let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: true)
    private let surface = NSVisualEffectView()
    private let heading = NSTextField(labelWithString: "")
    private let caption = hint("")
    private var gallery: WindowGallery?
    private var apps: [SwitchWindow] = []
    private var windows: [SwitchWindow] = []
    private var appIndex = 0
    private var selection = 0
    private var queuedSteps = 0
    private var presentation: DispatchWorkItem?
    private var inWindows = false
    private var visible = false
    private var activationID = UUID()
    private var pendingFocus: BlockOperation?
    private let focusQueue = DispatchQueue(label: "helpful.window-access", qos: .userInitiated)

    var onEndExpansion: (() -> Void)?
    var onExpand: ((AppTarget) -> Void)?
    var onSelectApp: ((pid_t) -> Void)?
    var previewsEnabled = false
    var active: Bool { !apps.isEmpty }
    var selectedWindow: SwitchWindow? { windows.indices.contains(selection) ? windows[selection] : nil }

    init() {
        panel.title = "تبديل النوافذ"
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        surface.material = .popover
        surface.blendingMode = .behindWindow
        surface.state = .active
        surface.wantsLayer = true
        surface.layer?.cornerCurve = .continuous
        surface.layer?.cornerRadius = 22
        surface.layer?.masksToBounds = true
        heading.font = .systemFont(ofSize: 15, weight: .semibold)
        heading.lineBreakMode = .byTruncatingTail
        heading.alignment = .right
        caption.alignment = .center
        surface.addSubview(heading)
        surface.addSubview(caption)
        panel.contentView = surface
    }

    func showApps(_ targets: [AppTarget], step: Int, front: pid_t?) {
        if active { move(step); return }
        guard !targets.isEmpty else { return }
        invalidateFocus()
        apps = targets.map(SwitchWindow.application)
        windows = apps
        let base = step > 0 && targets.first?.pid != front ? -1 : 0
        selection = wrapped(base + step)
        // Quick switching never waits for thumbnails or window enumeration.
        let work = DispatchWorkItem { [weak self] in self?.present() }
        presentation = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.065, execute: work)
    }

    private func present() {
        guard active, !visible else { return }
        let pointer = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(pointer) }) ?? NSScreen.main else { return }
        let capacity = max(1, min(5, Int((screen.visibleFrame.width - 50) / 202)))
        if gallery?.capacity != capacity {
            gallery?.removeFromSuperview()
            let grid = WindowGallery(columns: capacity, rows: 1)
            grid.onPick = { [weak self] index in
                guard let self, self.windows.indices.contains(index) else { return }
                self.selection = index
                self.commit()
            }
            surface.addSubview(grid)
            gallery = grid
        }
        if #available(macOS 14, *) {
            previewsEnabled = previewsEnabled && CGPreflightScreenCaptureAccess()
        } else {
            previewsEnabled = false
        }
        visible = true
        position(on: screen)
        render()
        panel.orderFrontRegardless()
    }

    private func position(on screen: NSScreen?) {
        guard let screen, let gallery else { return }
        let frame = screen.visibleFrame
        let columns = min(gallery.capacity, windows.count)
        let width = min(frame.width - 24, max(360, CGFloat(columns) * 202 + 19))
        let height: CGFloat = 239
        panel.setFrame(NSRect(x: frame.midX - width / 2, y: frame.midY - height / 2,
                              width: width, height: height).integral, display: false)
        heading.frame = NSRect(x: 17, y: height - 33, width: width - 34, height: 21)
        gallery.frame = NSRect(x: 14, y: 38, width: width - 28, height: 160)
        caption.frame = NSRect(x: 12, y: 11, width: width - 24, height: 18)
    }

    func expand() {
        guard active, !inWindows else { return }
        appIndex = selection
        inWindows = true
        queuedSteps = 0
        windows = [apps[appIndex]]
        selection = 0
        onExpand?(apps[appIndex].target)
        if visible { position(on: panel.screen); render() }
        else { present() }
    }

    func update(_ refreshed: [SwitchWindow]) {
        guard active, inWindows, !refreshed.isEmpty,
              refreshed.allSatisfy({ $0.target.pid == apps[appIndex].target.pid }) else { return }
        let prior = selectedWindow
        windows = refreshed
        selection = prior.flatMap { old in windows.firstIndex { $0.representsSameWindow(as: old) } } ?? 0
        if windows.count > 1 {
            selection = wrapped(selection + queuedSteps)
            queuedSteps = 0
        }
        if visible { position(on: panel.screen); render() }
    }

    func collapse() {
        guard active, inWindows else { return }
        inWindows = false
        onEndExpansion?()
        windows = apps
        selection = appIndex
        if visible { position(on: panel.screen); render() }
    }

    private func wrapped(_ value: Int) -> Int {
        (value % windows.count + windows.count) % windows.count
    }

    func move(_ amount: Int) {
        guard active else { return }
        if inWindows && windows.count == 1 {
            queuedSteps += amount
            return
        }
        selection = wrapped(selection + amount)
        if visible { render() }
    }

    private func render() {
        guard let gallery, let chosen = selectedWindow else { return }
        let start = min(max(0, selection - gallery.capacity / 2), max(0, windows.count - gallery.capacity))
        heading.stringValue = inWindows ? "نوافذ " + chosen.target.name : "التطبيقات"
        let direction = inWindows ? "↑ التطبيقات" : "↓ النوافذ"
        caption.stringValue = "\(selection + 1) من \(windows.count)    ·    \(direction)    ·    أفلت ⌘ للاختيار    ·    Esc للإلغاء"
        if #available(macOS 14, *), !previewsEnabled {
            caption.stringValue = "\(selection + 1) من \(windows.count)   ·   \(direction)   ·   فعّل المعاينات من تبويب النوافذ"
        }
        gallery.show(windows, start: start, selected: selection, previews: previewsEnabled)
    }

    func commit() {
        guard let chosen = selectedWindow else { return }
        cancel()
        activate(chosen)
    }

    private func invalidateFocus() {
        activationID = UUID()
        pendingFocus?.cancel()
        pendingFocus = nil
    }

    func activate(_ chosen: SwitchWindow) {
        invalidateFocus()
        guard let app = NSRunningApplication(processIdentifier: chosen.target.pid), !app.isTerminated else { return }
        let token = activationID
        let prior = NSWorkspace.shared.frontmostApplication?.processIdentifier
        onSelectApp?(chosen.target.pid)
        if app.isHidden { app.unhide() }
        if #available(macOS 14, *) { _ = app.activate() }
        else { _ = app.activate(options: [.activateIgnoringOtherApps]) }

        // Only retry if the previous app still has focus and no newer selection exists.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) { [weak self] in
            guard let self, self.activationID == token, !app.isTerminated, !app.isActive,
                  NSWorkspace.shared.frontmostApplication?.processIdentifier == prior else { return }
            self.focusQueue.async {
                guard !app.isTerminated, !app.isActive,
                      NSWorkspace.shared.frontmostApplication?.processIdentifier == prior else { return }
                AXUIElementSetAttributeValue(DesktopAccess.application(chosen.target.pid),
                                             kAXFrontmostAttribute as CFString, kCFBooleanTrue)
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
        focusQueue.async { operation.start() }
    }

    func cancel() {
        presentation?.cancel()
        presentation = nil
        if visible { panel.orderOut(nil) }
        visible = false
        if inWindows { onEndExpansion?() }
        inWindows = false
        queuedSteps = 0
        apps.removeAll()
        windows.removeAll()
        gallery?.clear()
    }
}
