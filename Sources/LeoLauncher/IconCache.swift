import AppKit
import CryptoKit
import SwiftUI

// Keep filesystem metadata, icon rendering and colour sampling off the event thread.
// Only immutable pixels cross back to SwiftUI.
// NSCache is thread safe. All other fields are immutable. IconLoader serializes
// access to each URL and size, while unrelated applications can progress independently.
private final class IconStorage: @unchecked Sendable {
    private let memory = NSCache<NSString, CGImage>()
    private let diskRoot: URL

    private let source: @Sendable (URL, Int) -> CGImage?

    init(directory: URL?, source: @escaping @Sendable (URL, Int) -> CGImage?) {
        self.source = source
        memory.countLimit = 400
        let root = directory ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
            .appendingPathComponent(LauncherProfile.folder, isDirectory: true)
            .appendingPathComponent("Icons", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        diskRoot = root
    }

    func image(for url: URL, pointSize: CGFloat) -> CGImage? {
        let stamp = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        let key = "\(url.path)|\(Int(pointSize))|\(stamp?.timeIntervalSince1970 ?? 0)"
        let side = max(32, Int(pointSize * 2))
        if let hit = memory.object(forKey: key as NSString) {
            if Self.visible(hit, side: side) { return hit }
            memory.removeObject(forKey: key as NSString)
        }
        let digest = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        let file = diskRoot.appendingPathComponent(digest + ".png")
        if FileManager.default.fileExists(atPath: file.path),
           let source = CGImageSourceCreateWithURL(file as CFURL, nil),
           CGImageSourceGetStatus(source) == .statusComplete,
           let decoded = CGImageSourceCreateImageAtIndex(source, 0, nil),
           CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete,
           decoded.width == side, decoded.height == side,
           let pixels = Self.raster(decoded, side: side) {
            memory.setObject(pixels, forKey: key as NSString)
            return pixels
        }

        // Replace only this entry, and only after obtaining usable pixels.
        guard let original = source(url, side), let image = Self.raster(original, side: side) else { return nil }
        memory.setObject(image, forKey: key as NSString)
        if let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) {
            try? png.write(to: file, options: .atomic)
        }
        return image
    }

    static func systemIcon(_ url: URL, _ pixels: Int) -> CGImage? {
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        var rect = CGRect(x: 0, y: 0, width: pixels, height: pixels)
        return icon.cgImage(forProposedRect: &rect, context: nil, hints: nil)
    }

    private static func raster(_ source: CGImage, side pixels: Int) -> CGImage? {
        guard let bitmap = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8,
                                     bytesPerRow: pixels * 4, space: CGColorSpaceCreateDeviceRGB(),
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue |
                                         CGBitmapInfo.byteOrder32Big.rawValue) else { return nil }
        bitmap.interpolationQuality = .high
        bitmap.draw(source, in: CGRect(x: 0, y: 0, width: pixels, height: pixels))
        guard let image = bitmap.makeImage(), visible(image, side: pixels) else { return nil }
        return image
    }

    // Only normalized RGBA images enter memory. A decodable PNG can still be entirely clear.
    private static func visible(_ image: CGImage, side: Int) -> Bool {
        guard image.width == side, image.height == side, image.bytesPerRow == side * 4,
              let data = image.dataProvider?.data, CFDataGetLength(data) >= side * side * 4,
              let bytes = CFDataGetBytePtr(data) else { return false }
        return withExtendedLifetime(data) {
            stride(from: 3, to: side * side * 4, by: 4).contains { bytes[$0] > 0 }
        }
    }

}

actor IconLoader {
    static let shared = IconLoader()
    private struct Key: Hashable {
        let url: URL
        let size: CGFloat
    }

    private let storage: IconStorage
    private var waiting: [Key: [UUID: CheckedContinuation<CGImage?, Never>]] = [:]
    private var pending: [Key] = []
    private var running = Set<Key>()
    private var retryAfter: [Key: ContinuousClock.Instant] = [:]

    init(directory: URL? = nil, source: @escaping @Sendable (URL, Int) -> CGImage? = IconStorage.systemIcon) {
        storage = IconStorage(directory: directory, source: source)
    }

    func image(for url: URL, pointSize: CGFloat, sampling: Bool = false) async -> CGImage? {
        let key = Key(url: url, size: pointSize)
        if let deadline = retryAfter[key], deadline > .now { return nil }
        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard !Task.isCancelled else { continuation.resume(returning: nil); return }
                waiting[key, default: [:]][id] = continuation
                if !running.contains(key) {
                    pending.removeAll { $0 == key }
                    if sampling { pending.append(key) } else { pending.insert(key, at: 0) }
                    schedule()
                }
            }
        } onCancel: {
            Task { await self.cancel(key, id: id) }
        }
    }

    private func cancel(_ key: Key, id: UUID) {
        waiting[key]?.removeValue(forKey: id)?.resume(returning: nil)
        if waiting[key]?.isEmpty == true {
            waiting[key] = nil
            pending.removeAll { $0 == key }
        }
    }

    // Bound blocking AppKit and filesystem work without occupying Swift's cooperative pool.
    // A cancelled tile detaches immediately, even when a shared system call is still running.
    private func schedule() {
        while running.count < 4, !pending.isEmpty {
            let key = pending.removeFirst()
            running.insert(key)
            DispatchQueue.global(qos: .userInitiated).async { [storage] in
                let image = autoreleasepool { storage.image(for: key.url, pointSize: key.size) }
                Task { await self.finish(key, image: image) }
            }
        }
    }

    private func finish(_ key: Key, image: CGImage?) {
        running.remove(key)
        if image == nil {
            retryAfter = retryAfter.filter { $0.value > .now }
            retryAfter[key] = .now + .milliseconds(200)
        } else {
            retryAfter[key] = nil
        }
        if let consumers = waiting.removeValue(forKey: key) {
            for consumer in consumers.values { consumer.resume(returning: image) }
        }
        schedule()
    }

    nonisolated func displayImage(for url: URL, pointSize: CGFloat) async -> CGImage? {
        for delay in [0, 300, 900] {
            if delay > 0 {
                do { try await Task.sleep(for: .milliseconds(delay)) } catch { return nil }
            }
            guard !Task.isCancelled else { return nil }
            if let pixels = await image(for: url, pointSize: pointSize) { return pixels }
        }
        return nil
    }

    // Keep the expensive hue sampling outside the loader. Submit only one utility request at a time.
    nonisolated func hues(for apps: [AppRecord], pointSize: CGFloat) async -> [String: LogoHue] {
        var result: [String: LogoHue] = [:]
        let size = NSSize(width: pointSize, height: pointSize)
        for app in apps {
            if let pixels = await image(for: app.url, pointSize: pointSize, sampling: true) {
                result[app.bundleID] = IconColorSampler.hue(in: NSImage(cgImage: pixels, size: size))
            } else {
                result[app.bundleID] = .gray
            }
            await Task.yield()
        }
        return result
    }
}

extension EnvironmentValues {
    @Entry var iconPanelVisible = true
}

struct AppIcon: View {
    var url: URL
    var size: CGFloat
    @Environment(\.iconPanelVisible) private var visible
    @State private var loaded: (Request, CGImage)?

    private struct Request: Equatable {
        let url: URL
        let size: CGFloat
        let visible: Bool
    }

    var body: some View {
        let request = Request(url: url, size: size, visible: visible)
        IconArtwork(pixels: loaded?.0 == request ? loaded?.1 : nil)
            .frame(width: size, height: size)
            .task(id: request) {
                guard request.visible else { return }
                let image = await IconLoader.shared.displayImage(for: request.url, pointSize: request.size)
                if !Task.isCancelled { loaded = image.map { (request, $0) } }
            }
    }
}

struct IconArtwork: View {
    let pixels: CGImage?

    var body: some View {
        if let pixels {
            Image(decorative: pixels, scale: 2).resizable().interpolation(.high)
        } else {
            Image(systemName: "app.fill").resizable().scaledToFit().opacity(0.75)
        }
    }
}
