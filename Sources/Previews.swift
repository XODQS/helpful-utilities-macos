// SPDX-FileCopyrightText: 2026 Helpful Utilities contributors
// SPDX-License-Identifier: GPL-2.0-only

import AppKit
import ScreenCaptureKit

struct PreviewCandidate {
    let id: CGWindowID
    let pid: pid_t
    let title: String
    let bounds: CGRect
    let onScreen: Bool

    // The source is ordered front to back. An app card represents its front window.
    static func match(_ item: SwitchWindow, in windows: [Self]) -> CGWindowID? {
        guard !item.minimized else { return nil }
        let owned = windows.filter { $0.pid == item.target.pid }
        if item.element == nil && item.bounds == nil {
            return owned.first(where: \.onScreen)?.id
        }
        let named = owned.filter { !$0.title.isEmpty && $0.title == item.title }
        if let frame = item.bounds {
            let aligned = owned.filter {
                abs($0.bounds.minX - frame.minX) < 3 && abs($0.bounds.minY - frame.minY) < 3 &&
                abs($0.bounds.width - frame.width) < 3 && abs($0.bounds.height - frame.height) < 3
            }
            if aligned.count == 1 { return aligned[0].id }
            let exact = aligned.filter { $0.title == item.title }
            if exact.count == 1 { return exact[0].id }
        }
        if named.count == 1 { return named[0].id }
        return owned.count == 1 && owned[0].onScreen ? owned[0].id : nil
    }
}

@available(macOS 14, *)
private struct CaptureSource {
    let candidates: [PreviewCandidate]
    let windows: [CGWindowID: SCWindow]

    static func load() async -> Self? {
        guard !Task.isCancelled,
              let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false),
              !Task.isCancelled else { return nil }
        let ordered = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                 kCGNullWindowID) as? [[String: Any]] ?? []
        var ranks: [CGWindowID: Int] = [:]
        for (rank, info) in ordered.enumerated() {
            if let id = info[kCGWindowNumber as String] as? CGWindowID { ranks[id] = rank }
        }
        var candidates: [PreviewCandidate] = []
        var windows: [CGWindowID: SCWindow] = [:]
        for window in content.windows {
            guard let owner = window.owningApplication, owner.processID != getpid(),
                  window.windowLayer == 0, window.frame.width > 40, window.frame.height > 30 else { continue }
            windows[window.windowID] = window
            candidates.append(PreviewCandidate(id: window.windowID, pid: owner.processID,
                                               title: window.title ?? "", bounds: window.frame,
                                               onScreen: window.isOnScreen))
        }
        candidates.sort { (ranks[$0.id] ?? Int.max) < (ranks[$1.id] ?? Int.max) }
        return Self(candidates: candidates, windows: windows)
    }

    func capture(_ id: CGWindowID) async -> CGImage? {
        guard let window = windows[id], !Task.isCancelled else { return nil }
        let size = window.frame.size
        let scale = min(1, 416 / size.width, 256 / size.height)
        let config = SCStreamConfiguration()
        config.width = max(2, Int(size.width * scale))
        config.height = max(2, Int(size.height * scale))
        config.ignoreShadowsSingleWindow = true
        config.preservesAspectRatio = true
        config.showsCursor = false
        let filter = SCContentFilter(desktopIndependentWindow: window)
        return try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }
}

/// One short-lived capture session for the visible gallery. No background polling.
@available(macOS 14, *)
@MainActor
final class PreviewSession {
    private let source = Task { await CaptureSource.load() }
    private var render: Task<Void, Never>?
    private var cache: [CGWindowID: CGImage] = [:]
    private var order: [CGWindowID] = []

    func display(_ items: [(Int, SwitchWindow)], receive: @escaping (Int, CGImage?) -> Void) {
        render?.cancel()
        render = Task { [weak self, source] in
            guard let catalog = await source.value, !Task.isCancelled else {
                if !Task.isCancelled { for (slot, _) in items { receive(slot, nil) } }
                return
            }
            var jobs: [(Int, CGWindowID)] = []
            for (slot, item) in items {
                guard let id = PreviewCandidate.match(item, in: catalog.candidates) else {
                    receive(slot, nil)
                    continue
                }
                if let image = self?.cache[id] { receive(slot, image) }
                else { jobs.append((slot, id)) }
            }
            // Keep the selected card first and at most two screenshots in flight.
            await withTaskGroup(of: (Int, CGWindowID, CGImage?).self) { group in
                var remaining = jobs.makeIterator()
                func schedule() {
                    guard !Task.isCancelled, let (slot, id) = remaining.next() else { return }
                    group.addTask { (slot, id, await catalog.capture(id)) }
                }
                schedule()
                schedule()
                for await (slot, id, image) in group {
                    guard let self, !Task.isCancelled else { group.cancelAll(); return }
                    if let image, self.cache[id] == nil {
                        if self.order.count == 12 { self.cache.removeValue(forKey: self.order.removeFirst()) }
                        self.cache[id] = image
                        self.order.append(id)
                    }
                    receive(slot, image)
                    schedule()
                }
            }
        }
    }

    func invalidate() {
        render?.cancel()
        source.cancel()
        cache.removeAll()
        order.removeAll()
    }
}
