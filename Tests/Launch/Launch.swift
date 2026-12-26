import AppKit

// The test executable has no SwiftUI app entry point and never calls boot().
actor CloudStore {
    static let shared = CloudStore()
    func load() -> PersistedState { .default }
    func save(_ snapshot: PersistedState) {}
}

@MainActor final class AppDelegate {
    static let shared: AppDelegate? = nil
    func openSettings() {}
    func dismissOverlayForHotKeyCapture() {}
}

@MainActor
private func waitFor(_ description: String, until ready: () -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(10)
    while !ready() {
        guard ContinuousClock.now < deadline else {
            throw NSError(domain: "LaunchChecks", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "Timed out: \(description)"])
        }
        try await Task.sleep(for: .milliseconds(10))
    }
}

#if !SYSTEM_LAUNCH
@MainActor
enum Replies {
    // Only nil vs non-nil is relevant to the store. No live application is needed.
    typealias Reply = @Sendable (Int32?, Error?) -> Void
    static var requests: [Reply] = []
    static var handled = 0

    static func enqueue(at url: URL, configuration: NSWorkspace.OpenConfiguration,
                        completion: @escaping Reply) {
        precondition(configuration.activates && !configuration.createsNewApplicationInstance)
        requests.append(completion)
    }

    enum Result: Sendable { case success, failure, missing }

    static func send(_ index: Int, _ result: Result, copies: Int = 1) async throws {
        let reply = requests[index]
        let expected = handled + copies
        for _ in 0..<copies {
            DispatchQueue.global().async {
                precondition(!Thread.isMainThread)
                switch result {
                case .success: reply(1, nil)
                case .failure: reply(nil, CocoaError(.fileNoSuchFile))
                case .missing: reply(nil, nil)
                }
            }
        }
        try await waitFor("background replies for request \(index)") { handled == expected }
    }
}
#endif

@main
@MainActor
struct LaunchChecks {
    static func main() async throws {
        let store = LauncherStore()
        var errors = 0
        store.onLaunchFailure = { errors += 1 }
        func launch(_ id: String, _ url: URL, burst: Int = 1) {
            let record = AppRecord(bundleID: id, name: "Target", url: url, category: .dev,
                                   aliases: [], isObscure: false, source: .user, installedAt: .now)
            store.isVisible = true
            for _ in 0..<burst { store.launch(record) }
            precondition(!store.isVisible)
        }

        #if SYSTEM_LAUNCH
        // The production LauncherStore.swift is compiled unchanged in this mode.
        let url = URL(fileURLWithPath: CommandLine.arguments[1])
        let id = CommandLine.arguments[2]
        func targets() -> [NSRunningApplication] {
            NSRunningApplication.runningApplications(withBundleIdentifier: id)
        }
        precondition(targets().isEmpty)
        launch(id, url, burst: 64)
        try await waitFor("first open") { store.state.launchCounts[id] == 1 && targets().count == 1 }
        let first = targets()[0]
        defer { first.terminate() }
        precondition(first.bundleURL?.resolvingSymlinksInPath().path == url.resolvingSymlinksInPath().path)
        precondition(store.state.lastOpened[id] != nil)
        launch(id, url)
        try await waitFor("running application") { store.state.launchCounts[id] == 2 }
        precondition(targets().map(\.processIdentifier) == [first.processIdentifier])
        let before = store.state
        launch("missing", url.deletingLastPathComponent().appendingPathComponent("Missing.app"))
        try await waitFor("missing target") { errors == 1 }
        precondition(store.launchError != nil && store.state == before)
        print("NSWorkspace: first open, 64-click burst, PID reuse (\(first.processIdentifier)), failure OK")
        #else
        let url = URL(fileURLWithPath: "/synthetic/Target.app")
        launch("a", url, burst: 64)
        precondition(Replies.requests.count == 1)
        try await Replies.send(0, .success, copies: 8)
        try await Replies.send(0, .failure)
        precondition(store.state.launchCounts["a"] == 1 && store.state.lastOpened["a"] != nil && errors == 0)
        let before = store.state
        launch("b", url)
        try await Replies.send(1, .failure, copies: 8)
        try await Replies.send(1, .success)
        precondition(errors == 1 && store.launchError != nil && store.state == before)
        launch("b", url)
        try await Replies.send(2, .missing)
        precondition(errors == 2 && store.launchError != nil && store.state == before)

        launch("b", url)
        launch("a", url)
        launch("a", url)
        try await Replies.send(5, .success)
        let newest = store.state.lastOpened["a"]
        try await Replies.send(4, .success)
        try await Replies.send(3, .failure)
        precondition(store.state.launchCounts["a"] == 3 && store.state.lastOpened["a"] == newest)
        precondition(errors == 2 && store.launchError == nil)
        launch("a", url)
        store.clearRecents()
        try await Replies.send(6, .success)
        precondition(store.state.launchCounts["a"] == 4 && store.state.lastOpened.isEmpty)
        print("Background: \(Replies.requests.count) requests, \(Replies.handled) replies, duplicates, errors, reordering and clear OK")
        #endif
    }
}
