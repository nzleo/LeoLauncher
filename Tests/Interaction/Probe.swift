import AppKit
import SwiftUI

struct ProbeMarker: NSViewRepresentable {
    let name: String

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        view.identifier = .init("probe-" + name)
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        view.identifier = .init("probe-" + name)
    }
}

@main
enum Probe {
    @MainActor static var completions = 0
    static func completed(_ running: NSRunningApplication?, _ error: Error?) {
        trace("completion", error == nil ? "ok" : "error")
        if let running { trace("pid", String(running.processIdentifier)) }
        Task { @MainActor in completions += 1 }
    }

    @MainActor static var markAll = false
    static let crossDrop = ProcessInfo.processInfo.environment["LEO_CROSS_DROP"] == "1"
    @MainActor static var enteredDropTarget = false
    @MainActor static var didDrop = false
    static let root = URL(fileURLWithPath: ProcessInfo.processInfo.environment["LEO_PROBE_ROOT"]!)
    static func trace(_ event: String, _ value: String = "") {
        print(String(format: "%.3f", ProcessInfo.processInfo.systemUptime * 1000), event, value, separator: "\t")
        fflush(nil)
    }

    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task { @MainActor in await run() }
        app.run()
    }

    @MainActor static func run() async {
        var translated: Int32 = 0
        var length = MemoryLayout.size(ofValue: translated)
        _ = sysctlbyname("sysctl.proc_translated", &translated, &length, nil, 0)
        trace("translated", String(translated))
        let store = LauncherStore.shared
        let overlay = OverlayController()
        overlay.bind(store: store)
        trace("boot-begin")
        await store.boot()
        trace("boot-return", String(store.apps.count))
        // The app disappears after indexing, as can happen between a rescan and a launch.
        if let broken = store.apps.first(where: { $0.name == "目标001" }) {
            try? FileManager.default.removeItem(at: broken.url.appendingPathComponent("Contents/MacOS/Probe"))
        }
        let monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp, .leftMouseDragged, .keyDown]) { event in
            trace("delivered", String(describing: event.type))
            return event
        }
        defer { if let monitor { NSEvent.removeMonitor(monitor) } }

        func settle(_ ms: Int) async { try? await Task.sleep(for: .milliseconds(ms)) }
        func waitForResult(since count: Int) async {
            let deadline = ProcessInfo.processInfo.systemUptime + 3
            while completions == count && ProcessInfo.processInfo.systemUptime < deadline { await settle(20) }
        }
        func until(seconds: Double = 4, _ condition: @MainActor () -> Bool) async {
            let deadline = ProcessInfo.processInfo.systemUptime + seconds
            while !condition() && ProcessInfo.processInfo.systemUptime < deadline { await settle(30) }
        }
        func show(_ name: String) {
            trace("case", name)
            trace("show-begin")
            overlay.show()
            trace("show-return")
        }
        func find(_ name: String, in view: NSView) -> NSView? {
            if view.identifier?.rawValue == "probe-" + name, !view.visibleRect.isEmpty { return view }
            for child in view.subviews {
                if let match = find(name, in: child) { return match }
            }
            return nil
        }
        func click(_ name: String, corner: Bool = false, drag: Bool = false, twice: Bool = false) {
            guard let panel = NSApp.windows.compactMap({ $0 as? OverlayPanel }).first,
                  let content = panel.contentView, let marker = find(name, in: content) else {
                trace("missing", name)
                return
            }
            let bounds = marker.convert(marker.bounds, to: nil)
            let point = CGPoint(x: corner ? bounds.minX + 2 : bounds.midX,
                                y: corner ? bounds.minY + 2 : (name.hasPrefix("目标") ? bounds.maxY - 18 : bounds.midY))
            let end: CGPoint
            if drag && crossDrop, let destination = find("category-dev", in: content) {
                let bounds = destination.convert(destination.bounds, to: nil)
                end = CGPoint(x: bounds.midX, y: bounds.midY)
            } else {
                end = drag ? CGPoint(x: point.x + 65, y: point.y + 2) : point
            }
            let number = panel.windowNumber
            let post: @MainActor @Sendable (NSEvent.EventType, CGPoint, Int) -> Void = { type, position, n in
                let event = NSEvent.mouseEvent(with: type, location: position, modifierFlags: [],
                                               timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: number,
                                               context: nil, eventNumber: n, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)!
                NSApp.postEvent(event, atStart: false)
            }
            trace("post", name)
            func later(_ ms: Int, _ action: @escaping @MainActor @Sendable () -> Void) {
                let timer = Timer(timeInterval: Double(ms) / 1000, repeats: false) { _ in
                    MainActor.assumeIsolated { action() }
                }
                timer.fireDate = Date(timeIntervalSinceNow: Double(ms) / 1000)
                RunLoop.main.add(timer, forMode: .common)
            }
            post(.leftMouseDown, point, 1)
            if drag {
                // Native dragging starts in a later tracking-loop iteration. Keep the pointer down
                // until the real SwiftUI destination has accepted the session.
                for step in 1...30 {
                    later(step * 90) {
                        if !didDrop && !enteredDropTarget { post(.leftMouseDragged, end, 2 + step) }
                    }
                }
                func releaseWhenEntered(_ attempt: Int) {
                    later(100) {
                        guard !didDrop else { return }
                        if enteredDropTarget || attempt == 30 {
                            post(.leftMouseUp, end, 50)
                        } else {
                            releaseWhenEntered(attempt + 1)
                        }
                    }
                }
                releaseWhenEntered(0)
            } else {
                later(40) { post(.leftMouseUp, end, 4) }
            }
            if twice {
                later(50) { post(.leftMouseDown, point, 5) }
                later(65) { post(.leftMouseUp, point, 6) }
            }
        }
        show("cold-center")
        await settle(230)
        let coldCount = completions
        click("目标000")
        await waitForResult(since: coldCount)
        await settle(120)
        for name in ["corner", "burst", "search", "timeline", "color", "keyboard", "failure", "drag", "after-drag"] + (1...6).map({ "repeat-\($0)" }) {
            let before = completions
            if name != "after-drag" || !store.isVisible { show(name) } else { trace("case", name) }
            if name == "timeline" { store.updateSortMode(.time) }
            if name == "color" { store.updateSortMode(.color) }
            if name == "drag" {
                store.updateSortMode(.function)
                store.query = ""
                if crossDrop, let other = store.apps.first(where: { $0.name == "目标001" }) {
                    store.reassign(other, to: .dev)
                    await until { store.apps.contains { $0.id == other.id && $0.category == .dev } }
                }
            }
            if name == "failure" { store.query = "onlybroken" }
            if name == "search" || name == "keyboard" { store.query = "onlytarget" }
            if ["corner", "drag", "after-drag", "burst"].contains(name) {
                store.state.lastOpened = [:]
            }
            await settle(160)
            if name == "color" || name == "timeline" {
                if name == "color" {
                    trace("sampled-at-click", String(store.logoHues.count))
                }
                await until {
                    guard let view = NSApp.windows.compactMap({ $0 as? OverlayPanel }).first?.contentView else { return false }
                    return find("目标000", in: view) != nil
                }
                trace("board-ready", name)
            }
            if name == "keyboard", let panel = NSApp.windows.compactMap({ $0 as? OverlayPanel }).first {
                let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: panel.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
                                             isARepeat: false, keyCode: 36)!
                NSApp.postEvent(event, atStart: false)
            } else {
                click(name == "failure" ? "目标001" : "目标000",
                      corner: name == "corner", drag: name == "drag", twice: name == "burst")
            }
            if name == "drag" {
                for _ in 0..<100 where !didDrop { await settle(40) }
                trace("drag-complete", String(didDrop))
                if crossDrop, let id = store.apps.first(where: { $0.name == "目标000" })?.id {
                    trace("new-category", store.state.overrides[id]?.category.rawValue ?? "")
                }
            }
            if name != "drag" { await waitForResult(since: before) }
            await settle(120)
            trace("visible", String(store.isVisible))
        }
        trace("case", "navigation")
        overlay.show()
        await settle(160)
        click("按图标主色排列")
        await until { store.sortMode == .color }
        await settle(300)
        trace("color-button", store.sortMode.rawValue)
        click("按功能分类")
        await until { store.sortMode == .function }
        await settle(300)
        click("index-系统")
        await settle(180)
        if let panel = NSApp.windows.compactMap({ $0 as? OverlayPanel }).first {
            func key(_ code: UInt16, _ chars: String) {
                let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                             timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                                             context: nil, characters: chars, charactersIgnoringModifiers: chars,
                                             isARepeat: false, keyCode: code)!
                NSApp.postEvent(event, atStart: false)
            }
            overlay.show(focusSearch: true)
            await settle(300)
            trace("key-window", String(panel.isKeyWindow))
            trace("responder", String(describing: type(of: panel.firstResponder)))
            key(31, "o")
            await until { !store.query.isEmpty }
            trace("typed", store.query)
            key(53, "\u{1b}")
            await settle(120)
            trace("first-escape-hidden", String(!store.isVisible))
            key(53, "\u{1b}")
            await settle(120)
            trace("escape-hidden", String(!store.isVisible))
        }
        await checkBoard(overlay: overlay, store: store)
        trace("case", "rapid-reopen")
        overlay.show()
        overlay.hide()
        overlay.toggle()
        await settle(220)
        trace("rapid-visible", String(store.isVisible))
        if ProcessInfo.processInfo.environment["LEO_PROBE_IMAGE"] == "1",
           let view = NSApp.windows.compactMap({ $0 as? OverlayPanel }).first?.contentView,
           let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: root.appendingPathComponent("overlay.png"))
        }
        overlay.hide()
        trace("failed-record", String(store.state.launchCounts[store.apps.first(where: { $0.name == "目标001" })!.id] ?? 0))
        trace("end")
        NSApp.terminate(nil)
    }
    @MainActor
    static func checkBoard(overlay: OverlayController, store: LauncherStore) async {
        trace("case", "board")
        guard let panel = NSApp.windows.compactMap({ $0 as? OverlayPanel }).first,
              let content = panel.contentView else { return }
        func settle() async { try? await Task.sleep(for: .milliseconds(160)) }
        func descendants(_ view: NSView) -> [NSView] {
            [view] + view.subviews.flatMap(descendants)
        }
        func markers(_ prefix: String) -> [NSView] {
            descendants(content).filter {
                $0.identifier?.rawValue.hasPrefix("probe-" + prefix) == true && !$0.visibleRect.isEmpty
            }
        }
        func mouse(_ type: NSEvent.EventType, at point: CGPoint) {
            let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                                           timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                                           context: nil, eventNumber: 1, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)!
            NSApp.postEvent(event, atStart: false)
        }
        func tap(_ point: CGPoint) async {
            mouse(.leftMouseDown, at: point)
            await settle()
            mouse(.leftMouseUp, at: point)
            await settle()
        }
        func wheel(_ target: NSView, x: Int32, y: Int32) {
            let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: y, wheel2: x, wheel3: 0)!
            target.scrollWheel(with: NSEvent(cgEvent: cg)!)
        }
        markAll = true
        store.launchError = nil
        store.state.lastOpened = [:]
        store.state.sortMode = SortMode.function.rawValue
        let expected = Set(store.apps.map { "probe-" + $0.name })
        for index in store.apps.indices {
            store.apps[index].category = AppCategory.boardOrder[index % AppCategory.boardOrder.count]
        }
        overlay.show()
        panel.setContentSize(NSSize(width: 760, height: 600))
        await settle()
        let indexes = markers("index-")
        if let first = indexes.first {
            let start = first.convert(first.bounds, to: nil).midX
            wheel(first, x: -280, y: 0)
            await settle()
            let end = first.convert(first.bounds, to: nil).midX
            trace("index-shift", String(format: "%.1f", end - start))
            trace("visible-indexes", String(markers("index-").count))
        }
        var found: Set<String> = []
        if let scroll = markers("目标").first?.enclosingScrollView {
            let initial = scroll.contentView.bounds.minY
            for _ in 0..<(expected.count + 2) {
                found.formUnion(markers("目标").compactMap { $0.identifier?.rawValue })
                let before = scroll.contentView.bounds.minY
                wheel(scroll, x: 0, y: -220)
                await settle()
                if abs(scroll.contentView.bounds.minY - before) < 1 { break }
            }
            found.formUnion(markers("目标").compactMap { $0.identifier?.rawValue })
            trace("vertical-travel", String(Double(abs(scroll.contentView.bounds.minY - initial))))
        }
        trace("discovered", String(store.apps.count))
        trace("reachable", String(found.intersection(expected).count))
        // A single item leaves a gap between its tile and the card edge in all board modes.
        let allApps = store.apps
        store.apps = Array(allApps.prefix(1))
        for mode in [SortMode.function, .color, .time] {
            store.state.sortMode = mode.rawValue
            if mode == .color { store.logoHues = [allApps[0].id: .red] }
            overlay.show()
            await settle()
            if let tile = markers("目标").first {
                let r = tile.convert(tile.bounds, to: nil)
                await tap(CGPoint(x: r.maxX + 4, y: r.midY))
            }
            trace("blank-" + mode.rawValue, String(!store.isVisible))
        }
        for query in ["onlytarget", "no-match-at-all"] {
            overlay.show()
            store.query = query
            await settle()
            let point = CGPoint(x: panel.frame.width * 0.6, y: panel.frame.height * 0.35)
            await tap(point)
            trace("blank-search-" + query, String(!store.isVisible))
        }
        overlay.show()
        await settle()
        await tap(CGPoint(x: 6, y: 4))
        trace("blank-footer", String(!store.isVisible))
        overlay.show()
        await settle()
        let blank = CGPoint(x: 6, y: 4)
        let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 0, wheel2: 20, wheel3: 0)!
        cg.timestamp = UInt64(ProcessInfo.processInfo.systemUptime * 1e9)
        panel.sendEvent(NSEvent(cgEvent: cg)!)
        await tap(blank)
        trace("scroll-tail-visible", String(store.isVisible))
        await tap(blank)
        trace("next-blank-closed", String(!store.isVisible))
        overlay.show()
        await settle()
        let outside = NSWindow(contentRect: NSRect(x: panel.frame.maxX + 10, y: panel.frame.minY, width: 20, height: 20),
                               styleMask: [.borderless], backing: .buffered, defer: false)
        outside.orderFront(nil)
        if let event = NSEvent.mouseEvent(with: .leftMouseDown, location: .zero, modifierFlags: [],
                                          timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: outside.windowNumber,
                                          context: nil, eventNumber: 1, clickCount: 1, pressure: 1) {
            NSApp.postEvent(event, atStart: false)
        }
        await settle()
        trace("outside-closed", String(!store.isVisible))
        outside.orderOut(nil)
        var sample = allApps[0]
        sample.isObscure = true
        sample.category = .unsorted
        store.apps = [sample]
        trace("default-obscure-visible", String(store.grouped.first?.1.first?.id == sample.id))
        store.state.showObscureSystemApps = false
        trace("explicit-obscure-filter", String(store.visibleApps.isEmpty))
        store.state.showObscureSystemApps = true
        store.hideApp(sample)
        trace("hidden-excluded", String(store.grouped.isEmpty && store.filtered.isEmpty && store.apps.count == 1))
        store.unhide(sample.id)
        trace("restored", String(store.visibleApps.first?.id == sample.id))
        store.apps = allApps
        markAll = false
    }

}
