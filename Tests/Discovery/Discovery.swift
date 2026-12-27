import Foundation

// swiftc -O Sources/LeoLauncher/AppScanner.swift Tests/Discovery/Discovery.swift -o /tmp/check-discovery
@main
enum DiscoveryChecks {
    static func main() throws {
        let fm = FileManager.default
        let base = ProcessInfo.processInfo.environment["TMPDIR"].map { URL(fileURLWithPath: $0) } ?? fm.temporaryDirectory
        let temp = base.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: temp) }
        let root = temp.appendingPathComponent("Applications")
        func app(_ path: String, _ id: String, extra: [String: Any] = [:], executable: Bool = true) throws -> URL {
            let url = temp.appendingPathComponent(path)
            let bin = url.appendingPathComponent("Contents/MacOS")
            try fm.createDirectory(at: bin, withIntermediateDirectories: true)
            let info: [String: Any] = ["CFBundlePackageType": "APPL", "CFBundleName": url.lastPathComponent,
                                       "CFBundleIdentifier": id, "CFBundleExecutable": "Run"]
            try PropertyListSerialization.data(fromPropertyList: info.merging(extra) { _, v in v }, format: .xml, options: 0)
                .write(to: url.appendingPathComponent("Contents/Info.plist"))
            if executable {
                try fm.createSymbolicLink(at: bin.appendingPathComponent("Run"), withDestinationURL: URL(fileURLWithPath: "/usr/bin/true"))
            }
            return url
        }
        let deep = try app("Applications/Vendor/Suite/Tools/Tray.app", "local.tray", extra: ["LSUIElement": true])
        let other = try app("Custom/Other.app", "local.other")
        let aliasOnly = try app("Custom/Uninstaller.app", "local.uninstall")
        let alias = root.appendingPathComponent("Custom tool")
        try URL.writeBookmarkData(aliasOnly.bookmarkData(options: .suitableForBookmarkFile), to: alias)
        try fm.createSymbolicLink(at: root.appendingPathComponent("Link.app"), withDestinationURL: deep)
        try fm.createSymbolicLink(at: root.appendingPathComponent("Cycle"), withDestinationURL: root)
        let duplicate = try app("Copies/Second.app", "local.tray")
        let nested = try app("Applications/Vendor/Suite/Tools/Tray.app/Contents/Helpers/Service.app", "local.helper")
        _ = try app("Applications/Background.app", "local.background", extra: ["LSBackgroundOnly": true])
        _ = try app("Applications/Plugin.app", "local.plugin", extra: ["CFBundlePackageType": "BNDL"])
        _ = try app("Applications/Missing.app", "local.missing", executable: false)
        let rows = AppScanner.scan(roots: [root], additional: [duplicate, nested, other, deep])
        precondition(Set(rows.map(\.bundleID)) == ["local.tray", "local.other", "local.uninstall"])
        precondition(rows.count == 3 && rows.first(where: { $0.bundleID == "local.tray" })?.url.path == deep.resolvingSymlinksInPath().path)
        print("Discovery fixture passed.")
    }
}
