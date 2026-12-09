import AppKit
import CryptoKit
import SwiftUI

// Keep filesystem metadata, icon rendering and colour sampling off the event thread.
// Only immutable pixels cross back to SwiftUI.
actor IconLoader {
    static let shared = IconLoader()
    private let memory = NSCache<NSString, CGImage>()
    private let diskRoot: URL

    private init() {
        memory.countLimit = 400
        let root = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
            .appendingPathComponent(LauncherProfile.folder, isDirectory: true)
            .appendingPathComponent("Icons", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        diskRoot = root
    }

    func image(for url: URL, pointSize: CGFloat) -> CGImage? {
        guard !Task.isCancelled else { return nil }
        let stamp = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        let key = "\(url.path)|\(Int(pointSize))|\(stamp?.timeIntervalSince1970 ?? 0)"
        if let hit = memory.object(forKey: key as NSString) { return hit }
        let digest = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        let file = diskRoot.appendingPathComponent(digest + ".png")
        if FileManager.default.fileExists(atPath: file.path),
           let source = CGImageSourceCreateWithURL(file as CFURL, nil),
           let pixels = CGImageSourceCreateImageAtIndex(source, 0, nil) {
            memory.setObject(pixels, forKey: key as NSString)
            return pixels
        }

        let icon = NSWorkspace.shared.icon(forFile: url.path)
        let pixels = max(32, Int(pointSize * 2))
        var rect = CGRect(x: 0, y: 0, width: pixels, height: pixels)
        guard let source = icon.cgImage(forProposedRect: &rect, context: nil, hints: nil),
              let bitmap = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8,
                                     bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        bitmap.interpolationQuality = .high
        bitmap.draw(source, in: CGRect(x: 0, y: 0, width: pixels, height: pixels))
        guard let image = bitmap.makeImage() else { return nil }
        memory.setObject(image, forKey: key as NSString)
        if let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) {
            try? png.write(to: file, options: .atomic)
        }
        return image
    }

    func hues(for apps: [AppRecord], pointSize: CGFloat) async -> [String: LogoHue] {
        var result: [String: LogoHue] = [:]
        let size = NSSize(width: pointSize, height: pointSize)
        for app in apps {
            if let pixels = image(for: app.url, pointSize: pointSize) {
                result[app.bundleID] = IconColorSampler.hue(in: NSImage(cgImage: pixels, size: size))
            } else {
                result[app.bundleID] = .gray
            }
            await Task.yield()
        }
        return result
    }
}

struct AppIcon: View {
    var url: URL
    var size: CGFloat
    @State private var pixels: CGImage?

    private struct Request: Equatable {
        let url: URL
        let size: CGFloat
    }

    var body: some View {
        Group {
            if let pixels {
                Image(decorative: pixels, scale: 2).resizable().interpolation(.high)
            } else {
                Image(systemName: "app.dashed").resizable().opacity(0.35)
            }
        }
        .frame(width: size, height: size)
        .task(id: Request(url: url, size: size)) {
            let image = await IconLoader.shared.image(for: url, pointSize: size)
            if !Task.isCancelled { pixels = image }
        }
    }
}
