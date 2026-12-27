import AppKit
import CoreServices
import Foundation
import UniformTypeIdentifiers

enum AppScanner {
    static var scanRoots: [URL] {
        [
            URL(fileURLWithPath: "/Applications"),
            URL(fileURLWithPath: "/System/Applications"),
            URL(fileURLWithPath: "/System/Cryptexes/App/System/Applications"),
            URL(fileURLWithPath: "/System/Library/CoreServices/Applications"),
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications")
        ]
    }

    static var watchedRoots: [URL] { scanRoots }

    static func scan() -> [RawApp] {
        let handlerTypes: [UTType] = [.folder, .html, .pdf, .image, .plainText, .zip]
        let handlers = handlerTypes.flatMap { NSWorkspace.shared.urlsForApplications(toOpen: $0) }
        return scan(roots: scanRoots, additional: [Bundle.main.bundleURL] + handlers + indexedApplications())
    }

    static func scan(roots: [URL], additional: [URL]) -> [RawApp] {
        var candidates: [URL] = []
        let keys: Set<URLResourceKey> = [.isPackageKey, .isAliasFileKey, .isSymbolicLinkKey]
        let fm = FileManager.default
        for root in roots {
            guard let entries = fm.enumerator(at: root, includingPropertiesForKeys: Array(keys),
                                               options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
            for case let url as URL in entries {
                let values = try? url.resourceValues(forKeys: keys)
                if url.pathExtension.lowercased() == "app" {
                    entries.skipDescendants()
                    candidates.append(url)
                } else if values?.isAliasFile == true || values?.isSymbolicLink == true {
                    candidates.append(url)
                }
            }
        }
        // Prefer Applications-folder installations over indexed copies and mounted previews.
        var seenPaths = Set<String>()
        var seenIDs = Set<String>()
        var result: [RawApp] = []
        for candidate in candidates.sorted(by: { $0.path < $1.path }) + additional {
            var url = candidate.resolvingSymlinksInPath()
            if (try? url.resourceValues(forKeys: [.isAliasFileKey]))?.isAliasFile == true {
                guard let target = try? URL(resolvingAliasFileAt: url, options: [.withoutUI, .withoutMounting]) else { continue }
                url = target
            }
            url = url.resolvingSymlinksInPath().standardizedFileURL
            guard url.pathExtension.lowercased() == "app", seenPaths.insert(url.path).inserted,
                  !insidePackage(url), let raw = basicInfo(url),
                  seenIDs.insert(raw.bundleID.lowercased()).inserted else { continue }
            result.append(raw)
        }
        return result.sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
    }

    // Spotlight can find standalone applications installed outside Applications without crawling
    // the user's home or external disks. The installation roots still work with indexing disabled.
    private static func indexedApplications() -> [URL] {
        guard let query = MDQueryCreate(nil, "kMDItemContentType == 'com.apple.application-bundle'" as CFString, nil, nil) else { return [] }
        MDQuerySetSearchScope(query, [kMDQueryScopeComputerIndexed] as CFArray, 0)
        guard MDQueryExecute(query, CFOptionFlags(kMDQuerySynchronous.rawValue)) else { return [] }
        let library = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library").path
        return (0..<MDQueryGetResultCount(query)).compactMap { index in
            guard let result = MDQueryGetResultAtIndex(query, index) else { return nil }
            let item = Unmanaged<MDItem>.fromOpaque(result).takeUnretainedValue()
            guard let value = MDItemCopyAttribute(item, kMDItemPath) as? String else { return nil }
            // The System Library also indexes internal UI services; its user-facing
            // Applications directories are walked above. Ignore caches and developer output.
            guard !value.hasPrefix("/System/Library/"), !value.hasPrefix("/System/Volumes/"),
                  !value.hasPrefix(library + "/Caches/"), !value.hasPrefix(library + "/Developer/"),
                  !value.hasPrefix("/Library/Apple/System/") else { return nil }
            let url = URL(fileURLWithPath: value)
            guard !url.pathComponents.contains(where: { $0.hasPrefix(".") }) else { return nil }
            return url
        }.sorted { $0.path < $1.path }
    }

    private static func insidePackage(_ url: URL) -> Bool {
        var parent = url.deletingLastPathComponent()
        while parent.path != "/" && !parent.path.isEmpty {
            if (try? parent.resourceValues(forKeys: [.isPackageKey]))?.isPackage == true { return true }
            parent.deleteLastPathComponent()
        }
        return false
    }

    static func inspect(_ url: URL) -> RawApp? {
        basicInfo(url).map(localized)
    }

    private static func basicInfo(_ url: URL) -> RawApp? {
        guard let bundle = Bundle(url: url), let plist = bundle.infoDictionary,
              (plist["CFBundlePackageType"] as? String ?? "APPL") == "APPL",
              (plist["LSBackgroundOnly"] as? NSNumber)?.boolValue != true,
              let exe = bundle.executableURL,
              (try? exe.resolvingSymlinksInPath().resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true,
              FileManager.default.isExecutableFile(atPath: exe.path)
        else { return nil }

        let bundleID = bundle.bundleIdentifier.flatMap { $0.isEmpty ? nil : $0 } ?? "path." + url.path
        let fileName = url.deletingPathExtension().lastPathComponent
        let originalName = bundleName(in: plist) ?? fileName
        return RawApp(bundleID: bundleID, originalName: originalName, displayName: originalName,
                      url: url, systemCategory: plist["LSApplicationCategoryType"] as? String,
                      installedAt: .distantPast)
    }

    // Finder names can synchronously enter LaunchServices and wait on a volume.
    // Only the bounded metadata workers should request them during discovery.
    static func localized(_ app: RawApp) -> RawApp {
        var result = app
        let url = app.url
        let fileName = url.deletingPathExtension().lastPathComponent
        let values = try? url.resourceValues(forKeys: [
            .localizedNameKey, .addedToDirectoryDateKey, .creationDateKey, .contentModificationDateKey
        ])
        // A plain filename can mask a localized InfoPlist name. Foundation reads both
        // .strings and .loctable, with the target bundle's languages enabled by our Info.plist.
        let finderName = values?.localizedName.map { name in
            name.lowercased().hasSuffix(".app") ? String(name.dropLast(4)) : name
        }
        if let finderName, !finderName.isEmpty, finderName != fileName {
            result.displayName = finderName
        } else {
            result.displayName = bundleName(in: Bundle(url: url)?.localizedInfoDictionary) ?? app.originalName
        }
        result.installedAt = values?.addedToDirectoryDate ?? values?.creationDate ?? values?.contentModificationDate ?? .distantPast
        return result
    }

    private static func bundleName(in info: [String: Any]?) -> String? {
        for key in ["CFBundleDisplayName", "CFBundleName"] {
            if let value = info?[key] as? String {
                let name = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if !name.isEmpty { return name }
            }
        }
        return nil
    }

    struct RawApp: Sendable {
        var bundleID: String
        var originalName: String
        var displayName: String
        var url: URL
        var systemCategory: String?
        var installedAt: Date
    }
}
