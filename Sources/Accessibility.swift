// SPDX-FileCopyrightText: 2026 Helpful Utilities contributors
// SPDX-License-Identifier: GPL-2.0-only

import AppKit
import ApplicationServices

struct Shortcut {
    let title: String
    let group: String
    let keys: String
    var enabled = true
    var element: AXUIElement?
    var screenshot: ScreenshotShortcut?
}

struct AppTarget {
    let pid: pid_t
    let name: String
}

extension AppTarget {
    init(_ app: NSRunningApplication) {
        pid = app.processIdentifier
        name = app.localizedName ?? "تطبيق"
    }
}

struct SwitchWindow {
    let target: AppTarget
    let element: AXUIElement?
    let title: String
    let minimized: Bool
    var bounds: CGRect? = nil

    static func application(_ target: AppTarget) -> SwitchWindow {
        SwitchWindow(target: target, element: nil, title: target.name, minimized: false)
    }

    func representsSameWindow(as other: SwitchWindow) -> Bool {
        guard target.pid == other.target.pid else { return false }
        if let element, let otherElement = other.element { return CFEqual(element, otherElement) }
        return element == nil && other.element == nil && title == other.title
    }
}

enum DesktopAccess {
    static var allowed: Bool { AXIsProcessTrusted() }

    static func request() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    static func read<T>(_ element: AXUIElement, _ attribute: String) -> T? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &result) == .success else {
            return nil
        }
        return result as? T
    }

    private static let configureTimeout: Void = {
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 0.15)
    }()

    static func application(_ pid: pid_t) -> AXUIElement {
        _ = configureTimeout
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.12)
        return app
    }

    static func shortcuts(for target: AppTarget, cancelled: () -> Bool = { false }) -> [Shortcut] {
        let app = application(target.pid)
        guard let bar: AXUIElement = read(app, kAXMenuBarAttribute) else { return [] }
        let deadline = ProcessInfo.processInfo.systemUptime + 1.4
        var budget = 1100
        var matches: [Shortcut] = []

        let attributes = [kAXRoleAttribute, kAXTitleAttribute, kAXMenuItemCmdCharAttribute,
                          kAXMenuItemCmdGlyphAttribute, kAXMenuItemCmdModifiersAttribute,
                          kAXEnabledAttribute, kAXChildrenAttribute] as CFArray

        func walk(_ node: AXUIElement, path: [String], depth: Int) {
            guard depth < 12, budget > 0, !cancelled(),
                  ProcessInfo.processInfo.systemUptime < deadline else { return }
            budget -= 1
            var values: CFArray?
            guard AXUIElementCopyMultipleAttributeValues(node, attributes, [], &values) == .success,
                  let fields = values as? [Any], fields.count == 7 else { return }
            let role = fields[0] as? String
            let title = fields[1] as? String ?? ""
            if role == kAXMenuItemRole, !title.isEmpty,
               let key = shortcutKey(character: fields[2] as? String ?? "", glyph: fields[3] as? Int ?? 0) {
                let keys = shortcutLabel(modifiers: fields[4] as? Int ?? 0, key: key)
                matches.append(Shortcut(title: title, group: path.joined(separator: " › "),
                                        keys: keys, enabled: fields[5] as? Bool ?? true, element: node))
            }
            let next = !title.isEmpty && role != kAXMenuRole ? path + [title] : path
            let children = fields[6] as? [AXUIElement] ?? []
            for child in children.prefix(160) {
                guard budget > 0, !cancelled(), ProcessInfo.processInfo.systemUptime < deadline else { break }
                walk(child, path: next, depth: depth + 1)
            }
        }

        let menus: [AXUIElement] = read(bar, kAXChildrenAttribute) ?? []
        for menu in menus.prefix(40) {
            walk(menu, path: [], depth: 0)
        }
        return matches
    }

    static func press(_ shortcut: Shortcut, in target: AppTarget) -> Bool {
        guard shortcut.enabled, let element = shortcut.element else { return false }
        var owner: pid_t = 0
        guard AXUIElementGetPid(element, &owner) == .success, owner == target.pid,
              let role: String = read(element, kAXRoleAttribute), role == kAXMenuItemRole,
              let title: String = read(element, kAXTitleAttribute), title == shortcut.title,
              (read(element, kAXEnabledAttribute) as Bool?) != false else { return false }
        return AXUIElementPerformAction(element, kAXPressAction as CFString) == .success
    }

    static func shortcutLabel(modifiers: Int, key: String) -> String {
        var prefix = ""
        if modifiers & 4 != 0 { prefix += "⌃" }
        if modifiers & 2 != 0 { prefix += "⌥" }
        if modifiers & 1 != 0 { prefix += "⇧" }
        if modifiers & 8 == 0 { prefix += "⌘" }
        return prefix + key
    }

    private static func shortcutKey(character: String, glyph: Int) -> String? {
        if let replacement = ["\r": "↩", "\n": "↩", "\t": "⇥", "\u{1B}": "⎋",
                              "\u{08}": "⌫", "\u{7F}": "⌫", " ": "Space"][character] {
            return replacement
        }
        if !character.isEmpty { return character.uppercased() }
        guard glyph != 0 else { return nil }
        // Glyph codes are the Carbon Menu Manager's kMenu…Glyph values.
        let names = [2: "⇥", 3: "⇤", 4: "⌤", 9: "Space", 10: "⌦", 11: "↩", 12: "↩",
                     13: "↩", 23: "⌫", 27: "⎋", 0x62: "⇞", 0x64: "←", 0x65: "→",
                     0x68: "↑", 0x6a: "↓", 0x6b: "⇟"]
        if let name = names[glyph] { return name }
        if (0x6f...0x7a).contains(glyph) { return "F\(glyph - 0x6e)" }
        if (0x87...0x89).contains(glyph) { return "F\(glyph - 0x7a)" }
        if (0x8f...0x92).contains(glyph) { return "F\(glyph - 0x7f)" }
        return nil
    }

    private static func frame(position: Any, size: Any) -> CGRect? {
        guard CFGetTypeID(position as CFTypeRef) == AXValueGetTypeID(),
              CFGetTypeID(size as CFTypeRef) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        var dimensions = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &point),
              AXValueGetValue(size as! AXValue, .cgSize, &dimensions),
              dimensions.width > 0, dimensions.height > 0 else { return nil }
        return CGRect(origin: point, size: dimensions)
    }

    /// A nil result means that the app did not respond. An empty list is a valid response.
    static func windows(for target: AppTarget) -> [SwitchWindow]? {
        let app = application(target.pid)
        guard let all: [AXUIElement] = read(app, kAXWindowsAttribute) else { return nil }
        let focused: AXUIElement? = read(app, kAXFocusedWindowAttribute)
        let ordered = focused.map { front in [front] + all.filter { !CFEqual($0, front) } } ?? all
        let attributes = [kAXRoleAttribute, kAXTitleAttribute, kAXMinimizedAttribute,
                          kAXPositionAttribute, kAXSizeAttribute] as CFArray
        var result: [SwitchWindow] = []
        var receivedAttributes = false
        let deadline = ProcessInfo.processInfo.systemUptime + 0.4
        for window in ordered.prefix(30) {
            var values: CFArray?
            if AXUIElementCopyMultipleAttributeValues(window, attributes, [], &values) == .success,
               let fields = values as? [Any], fields.count == 5 {
                receivedAttributes = true
                guard fields[0] as? String == kAXWindowRole else { continue }
                let title = fields[1] as? String ?? ""
                result.append(SwitchWindow(target: target, element: window,
                                           title: title.isEmpty ? target.name : title,
                                           minimized: fields[2] as? Bool ?? false,
                                           bounds: frame(position: fields[3], size: fields[4])))
            }
            if ProcessInfo.processInfo.systemUptime >= deadline { break }
        }
        return ordered.isEmpty || receivedAttributes ? result : nil
    }

    static func raise(_ window: SwitchWindow) {
        guard let element = window.element else { return }
        if window.minimized {
            AXUIElementSetAttributeValue(element, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        }
        AXUIElementSetAttributeValue(element, kAXMainAttribute as CFString, kCFBooleanTrue)
        AXUIElementPerformAction(element, kAXRaiseAction as CFString)
    }

}
