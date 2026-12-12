// SPDX-FileCopyrightText: 2026 Helpful Utilities contributors
// SPDX-License-Identifier: GPL-2.0-only

import AppKit

/// Accessed on the main thread. Each app's accessibility queries run independently.
final class WindowCatalog {
    private struct Entry {
        let windows: [SwitchWindow]
        let updated: TimeInterval
    }

    private let workers: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "helpful.window-discovery"
        queue.qualityOfService = .userInitiated
        queue.maxConcurrentOperationCount = 2
        return queue
    }()
    private var entries: [pid_t: Entry] = [:]
    private var pending: [pid_t: BlockOperation] = [:]
    private var requested = Set<pid_t>()

    private let readWindows: (AppTarget) -> [SwitchWindow]?
    var onRefresh: (() -> Void)?

    init(readWindows: @escaping (AppTarget) -> [SwitchWindow]? = DesktopAccess.windows(for:)) {
        self.readWindows = readWindows
    }

    func stop() {
        for operation in pending.values { operation.cancel() }
        pending.removeAll()
        requested.removeAll()
        onRefresh = nil
    }

    func refresh(_ targets: [AppTarget]) {
        requested = Set(targets.map(\.pid))
        for (pid, operation) in pending where !requested.contains(pid) {
            operation.cancel()
            pending[pid] = nil
        }
        let now = ProcessInfo.processInfo.systemUptime
        entries = entries.filter { now - $0.value.updated < 120 }
        for target in targets {
            if let entry = entries[target.pid], now - entry.updated < 1 { continue }
            guard pending[target.pid] == nil else { continue }
            let operation = BlockOperation()
            pending[target.pid] = operation
            operation.addExecutionBlock { [weak self, weak operation, readWindows] in
                guard let operation, !operation.isCancelled else { return }
                let windows = readWindows(target)
                DispatchQueue.main.async {
                    guard let self, !operation.isCancelled, self.pending[target.pid] === operation else { return }
                    self.pending[target.pid] = nil
                    if let windows {
                        self.entries[target.pid] = Entry(windows: windows, updated: ProcessInfo.processInfo.systemUptime)
                    }
                    if self.requested.contains(target.pid) { self.onRefresh?() }
                }
            }
            workers.addOperation(operation)
        }
    }

    func snapshot(_ targets: [AppTarget]) -> [SwitchWindow] {
        var first: [SwitchWindow] = []
        var others: [SwitchWindow] = []
        let now = ProcessInfo.processInfo.systemUptime
        for target in targets {
            if let entry = entries[target.pid], now - entry.updated < 8, let window = entry.windows.first {
                first.append(window)
                others.append(contentsOf: entry.windows.dropFirst())
            } else {
                first.append(.application(target))
            }
        }
        return first + others
    }
}
