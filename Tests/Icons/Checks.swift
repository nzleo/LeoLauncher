import AppKit
import SwiftUI
import CryptoKit
import os

// Compile with the production sources listed in Tests/Icons/run.sh. No windows or application boot.
@main enum IconChecks {
    static func pixels(_ image: CGImage) -> [UInt8] {
        let side = image.width
        let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8,
                                bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue |
                                    CGBitmapInfo.byteOrder32Big.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        return Array(UnsafeBufferPointer(start: context.data!.assumingMemoryBound(to: UInt8.self),
                                         count: side * side * 4))
    }

    static func main() async throws {
        let fm = FileManager.default
        let base = ProcessInfo.processInfo.environment["TMPDIR"].map { URL(fileURLWithPath: $0) } ?? fm.temporaryDirectory
        let root = base.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let apps = ["Calculator", "Calendar", "TextEdit", "Preview"].map { name in
            AppRecord(bundleID: name, name: name, url: URL(fileURLWithPath: "/System/Applications/\(name).app"),
                      category: .system, aliases: [], isObscure: false, source: .catalog, installedAt: .distantPast)
        }
        let app = apps[0].url
        let stamp = try app.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate!
        let key = "\(app.path)|56|\(stamp.timeIntervalSince1970)"
        let digest = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        let file = root.appendingPathComponent(digest + ".png")
        let context = CGContext(data: nil, width: 112, height: 112, bitsPerComponent: 8, bytesPerRow: 448,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let blank = context.makeImage()!
        let png = NSBitmapImageRep(cgImage: blank).representation(using: .png, properties: [:])!
        try png.write(to: file)
        let loader = IconLoader(directory: root)
        let hues = Task.detached(priority: .utility) { await loader.hues(for: apps, pointSize: 56) }
        var samples = Set<[UInt8]>()
        for record in apps {
            let image = await loader.displayImage(for: record.url, pointSize: 56)!
            let bytes = pixels(image)
            let count = stride(from: 3, to: bytes.count, by: 4).filter { bytes[$0] > 0 }.count
            precondition(count > 100 && samples.insert(bytes).inserted)
            print(record.name, "visible pixels", count)
        }
        let result = await hues.value
        precondition(result.count == apps.count)
        let board = await loader.displayImage(for: app, pointSize: 56)!
        let search = await loader.displayImage(for: app, pointSize: 56)!
        let reopened = await IconLoader(directory: root) { _, _ in fatalError("disk miss") }
            .displayImage(for: app, pointSize: 56)!
        precondition(pixels(board) == pixels(search) && pixels(reopened) == pixels(board))
        try Data([1, 2, 3]).write(to: file)
        let repaired = await IconLoader(directory: root).image(for: app, pointSize: 56)
        precondition(repaired != nil)
        let attempts = OSAllocatedUnfairLock(initialState: 0)
        let flaky = IconLoader(directory: root.appendingPathComponent("retry")) { _, _ in
            attempts.withLock { count in
                count += 1
                return count == 1 ? nil : count == 2 ? blank : board
            }
        }
        async let first = flaky.displayImage(for: app, pointSize: 56)
        async let second = flaky.displayImage(for: app, pointSize: 56)
        let pair = await (first, second)
        precondition(pair.0 != nil && pair.1 != nil && attempts.withLock { $0 } == 3)
        let failures = OSAllocatedUnfairLock(initialState: 0)
        let failedRoot = root.appendingPathComponent("failed")
        let failing = IconLoader(directory: failedRoot) { _, _ in
            failures.withLock { $0 += 1 }
            return blank
        }
        let cancelled = Task { await failing.displayImage(for: app, pointSize: 56) }
        cancelled.cancel()
        _ = await cancelled.value
        let fallback = await failing.displayImage(for: app, pointSize: 56)
        let entries = try fm.contentsOfDirectory(atPath: failedRoot.path)
        precondition(fallback == nil && entries.isEmpty && failures.withLock { $0 } == 3)
        @MainActor func rendered(_ image: CGImage?) -> [UInt8] {
            let renderer = ImageRenderer(content: IconArtwork(pixels: image).frame(width: 56, height: 56))
            renderer.scale = 2
            let bytes = pixels(renderer.cgImage!)
            precondition(stride(from: 3, to: bytes.count, by: 4).filter { bytes[$0] > 0 }.count > 100)
            return bytes
        }
        let actual = rendered(board)
        precondition(actual == rendered(search) && actual == rendered(reopened) && actual != rendered(fallback))
        print("PASS: distinct real pixels, transparent/corrupt disk, warm memory, search/reopen requests, hue concurrency, bounded retries and no cached fallback")
        try await stress(root: root.appendingPathComponent("stress"))
    }

    @MainActor static func stress(root: URL) async throws {
        let urls = try FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: "/System/Applications"),
                                                               includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "app" }.sorted { $0.path < $1.path }
        precondition(urls.count >= 32)
        let slow = urls[0], failed = urls[1]
        let warm = IconLoader(directory: root)
        for url in urls[2...4] {
            let image = await warm.image(for: url, pointSize: 60)
            precondition(image != nil)
        }
        let started = OSAllocatedUnfairLock(initialState: false)
        let finished = OSAllocatedUnfairLock(initialState: false)
        let gate = DispatchSemaphore(value: 0)
        let reads = OSAllocatedUnfairLock(initialState: [URL: Int]())
        let loader = IconLoader(directory: root) { url, side in
            reads.withLock { $0[url, default: 0] += 1 }
            if url == slow {
                started.withLock { $0 = true }
                _ = gate.wait(timeout: .now() + 15)
                finished.withLock { $0 = true }
            }
            if url == failed { return nil }
            var rect = CGRect(x: 0, y: 0, width: side, height: side)
            return NSWorkspace.shared.icon(forFile: url.path).cgImage(forProposedRect: &rect, context: nil, hints: nil)
        }
        let apps = urls.prefix(32).map { url in
            AppRecord(bundleID: url.path, name: url.lastPathComponent, url: url, category: .system,
                      aliases: [], isObscure: false, source: .catalog, installedAt: .distantPast)
        }
        let sampling = Task.detached(priority: .utility) { await loader.hues(for: apps, pointSize: 60) }
        while !started.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(5)) }
        let start = ContinuousClock.now
        let stale = apps.map { app in Task { await loader.displayImage(for: app.url, pointSize: 60) } }
        try await Task.sleep(for: .milliseconds(5))
        stale.forEach { $0.cancel() }
        let cancelled = await stale[0].value
        precondition(cancelled == nil)
        let search = await loader.displayImage(for: urls[31], pointSize: 60)!
        let visible = apps.dropFirst().map { app in Task { await loader.displayImage(for: app.url, pointSize: 60) } }
        var real = 0
        for (offset, task) in visible.enumerated() {
            let image = await task.value
            if offset == 0 { precondition(image == nil); continue }
            let bytes = pixels(image!)
            precondition(stride(from: 3, to: bytes.count, by: 4).contains { bytes[$0] > 0 })
            if offset == 30 { precondition(bytes == pixels(search)) }
            real += 1
        }
        precondition(!finished.withLock { $0 } && real == 30)
        let counts = reads.withLock { $0 }
        precondition(urls[2...4].allSatisfy { counts[$0] == nil })
        precondition(urls[5...31].allSatisfy { counts[$0] == 1 })
        print("Blocked sampler: 3 disk + 27 cold real, 1 failed fallback, 1 pending in", start.duration(to: .now))
        gate.signal()
        let colors = await sampling.value
        let recovered = await loader.displayImage(for: slow, pointSize: 60)
        precondition(colors.count == 32 && recovered != nil && reads.withLock { $0[slow] } == 1)
        print("After release: 31 real, 1 fallback, 32 hue results")
    }
}
