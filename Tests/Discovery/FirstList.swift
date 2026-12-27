import AppKit

enum Probe {
    static let slow = URL(fileURLWithPath: "/System/Applications/Calculator.app", isDirectory: true)
    static let fast = URL(fileURLWithPath: "/System/Applications/Calendar.app", isDirectory: true)
    static let gate = DispatchSemaphore(value: 0)
    static let started = DispatchSemaphore(value: 0)
    static let real = CommandLine.arguments.contains("installed")
    static let classification = CommandLine.arguments.contains("classification")
    static func fixture(_ rows: [AppScanner.RawApp]) -> [AppScanner.RawApp] {
        guard classification else { return rows }
        return rows.map { row in
            var copy = row
            if row.url == fast {
                copy.bundleID = "local.fixture.unknown"
                copy.originalName = "FixtureXYZ"
                copy.systemCategory = nil
            }
            return copy
        }
    }
    static func genre(for name: String) async -> String? {
        precondition(classification && name == "日历")
        return "Developer Tools"
    }
    static func entered() -> Bool { started.wait(timeout: .now() + 5) == .success }
    static func targets() -> [URL] {
        if real {
            let keys: Set<URLResourceKey> = [.isSymbolicLinkKey, .isAliasFileKey]
            let urls = try! FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: "/Applications"),
                includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles)
            return urls.filter {
                guard $0.pathExtension == "app", let values = try? $0.resourceValues(forKeys: keys)
                else { return false }
                return values.isSymbolicLink == false && values.isAliasFile == false
            }
        }
        return [slow, fast, fast]
    }
    static func beforeMetadata(_ url: URL) {
        if !real && url == slow {
            started.signal()
            precondition(gate.wait(timeout: .now() + 10) == .success)
        }
    }
}

@main @MainActor enum Checks {
    static func main() async throws {
        let store = LauncherStore()
        let slowID = Bundle(url: Probe.slow)!.bundleIdentifier!
        if Probe.classification {
            store.state.overrides[slowID] = CategoryOverride(category: .notes, updatedAt: Date())
            store.state.hiddenBundleIDs = [slowID]
            store.state.categoryOrder.reverse()
            store.state.launchCounts[slowID] = 42
        }
        let start = ProcessInfo.processInfo.systemUptime
        func elapsed() -> Int { Int((ProcessInfo.processInfo.systemUptime - start) * 1000) }
        let task = store.refreshApps()
        let state = store.state
        await task.value
        print("published", store.visibleApps.count, elapsed())
        precondition(!store.isScanning && !store.visibleApps.isEmpty)
        if !Probe.real {
            let entered = await Task.detached { Probe.entered() }.value
            precondition(entered && store.apps.count == 2)
        }
        let urls = store.visibleApps.map(\.url)
        if Probe.classification {
            precondition(urls == [Probe.fast] && store.apps.first { $0.id == slowID }?.category == .notes)
            try await waitFor("automatic classification before slow metadata") {
                store.visibleApps.first?.source == .itunes && store.visibleApps.first?.category == .dev
            }
            var expected = state
            expected.inferences = store.state.inferences
            precondition(expected == store.state && store.apps.first { $0.id == slowID }?.name == "Calculator")
            Probe.gate.signal()
            print("independent classification, override, hidden, order and usage passed")
            return
        }
        let size = store.iconSize
        let count = await withTaskGroup(of: Int.self) { group in
            for url in urls {
                group.addTask { await IconLoader.shared.displayImage(for: url, pointSize: size) == nil ? 0 : 1 }
            }
            var sum = 0
            for await n in group { sum += n }
            return sum
        }
        print("pixels", count, "fallback", urls.count - count, "ms", elapsed())
        if Probe.real { return }
        precondition(count == 2)
        try await waitFor("independent localization") { store.apps.contains { $0.name == "日历" } }
        let id = store.apps.first { $0.url == Probe.slow }!.id
        precondition(store.apps.first { $0.id == id }?.name == "Calculator")
        store.selectedID = id
        store.query = "Calendar"
        precondition(store.filtered.contains { $0.url == Probe.fast })
        let cancelled = store.refreshApps()
        cancelled.cancel()
        for _ in 0..<32 { store.refreshApps() }
        await cancelled.value
        try await waitFor("trailing rescan") { !store.isScanning }
        // A stale read must neither patch the new list nor consume another slot for this URL.
        Probe.gate.signal()
        let retried = await Task.detached { Probe.entered() }.value
        precondition(retried)
        try await waitFor("new independent localization") { store.apps.contains { $0.name == "日历" } }
        precondition(store.apps.first { $0.id == id }?.name == "Calculator")
        Probe.gate.signal()
        try await waitFor("localized search") {
            store.query = "计算器"
            return store.filtered.first?.id == id && store.filtered.first?.name == "计算器"
        }
        store.query = "Calculator"
        precondition(store.filtered.first?.id == id && store.selectedID == id)
        precondition(store.apps.count == 2 && store.state == state)
        print("rescan, identity, localized and original search passed")
    }
}
