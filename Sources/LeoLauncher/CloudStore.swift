import Foundation

actor CloudStore {
    static let shared = CloudStore()

    private let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    private let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    var iCloudAvailable: Bool {
        LauncherProfile.cloudEnabled
    }

    func load() -> PersistedState {
        let urls = [cloudURL(), localURL()].compactMap { $0 }
        let states = urls.compactMap(read)
        if let first = states.first { return states.dropFirst().reduce(first, merge) }
        guard LauncherProfile.preview, !LauncherProfile.navigationPreview else { return .default }
        return seedPreview()
    }

    // Take a one-time copy. Production directories are only read, never created by a preview.
    private func seedPreview() -> PersistedState {
        var sources = [LauncherProfile.support.appendingPathComponent("LeoLauncher", isDirectory: true)]
        if FileManager.default.ubiquityIdentityToken != nil {
            sources.append(LauncherProfile.cloudFolder)
        }
        let snapshots = sources.compactMap { folder in
            read(folder.appendingPathComponent("state.json")).map { (folder: folder, state: $0) }
        }.sorted { $0.state.updatedAt > $1.state.updatedAt }
        let states = snapshots.map(\.state)
        var copy = states.first.map { states.dropFirst().reduce($0, merge) } ?? .default
        copy.mainHotKey = nil
        copy.searchHotKey = nil
        copy.launchAtLogin = false
        if let name = copy.wallpaperFileName, name == URL(fileURLWithPath: name).lastPathComponent {
            let destination = localURL().deletingLastPathComponent().appendingPathComponent(name)
            for snapshot in snapshots {
                let original = snapshot.folder.appendingPathComponent(name)
                if (try? FileManager.default.copyItem(at: original, to: destination)) != nil {
                    break
                }
            }
        } else {
            copy.wallpaperFileName = nil
        }
        save(copy)
        return copy
    }

    func save(_ state: PersistedState) {
        var snapshot = state
        snapshot.updatedAt = Date()
        guard let data = try? encoder.encode(snapshot) else { return }
        write(data, to: localURL())
        if let cloud = cloudURL() {
            write(data, to: cloud)
        }
    }

    func merge(_ lhs: PersistedState, _ rhs: PersistedState) -> PersistedState {
        var merged = lhs.updatedAt >= rhs.updatedAt ? lhs : rhs
        var overrides = lhs.overrides
        for (key, value) in rhs.overrides {
            if let existing = overrides[key] {
                if value.updatedAt >= existing.updatedAt {
                    overrides[key] = value
                }
            } else {
                overrides[key] = value
            }
        }
        merged.overrides = overrides

        var counts = lhs.launchCounts
        for (key, value) in rhs.launchCounts {
            counts[key] = max(counts[key] ?? 0, value)
        }
        merged.launchCounts = counts

        var lastOpened = lhs.lastOpened
        for (key, value) in rhs.lastOpened {
            if let existing = lastOpened[key] {
                lastOpened[key] = max(existing, value)
            } else {
                lastOpened[key] = value
            }
        }
        merged.lastOpened = lastOpened
        let clearedAt = [lhs.recentsClearedAt, rhs.recentsClearedAt].compactMap { $0 }.max()
        merged.recentsClearedAt = clearedAt
        if let clearedAt {
            merged.lastOpened = merged.lastOpened.filter { $0.value > clearedAt }
        }
        merged.hiddenBundleIDs = Array(Set(lhs.hiddenBundleIDs).union(rhs.hiddenBundleIDs)).sorted()
        return merged
    }

    func localURL() -> URL {
        let root = LauncherProfile.support.appendingPathComponent(LauncherProfile.folder, isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root.appendingPathComponent("state.json")
    }

    func cloudURL() -> URL? {
        guard LauncherProfile.cloudEnabled else { return nil }
        let cloudDocs = LauncherProfile.cloudFolder
        try? FileManager.default.createDirectory(at: cloudDocs, withIntermediateDirectories: true)
        return cloudDocs.appendingPathComponent("state.json")
    }

    private func read(_ url: URL) -> PersistedState? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? decoder.decode(PersistedState.self, from: data)
    }

    private func write(_ data: Data, to url: URL) {
        let directory = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let temp = directory.appendingPathComponent(".\(UUID().uuidString).tmp")
        do {
            try data.write(to: temp, options: .atomic)
            _ = try FileManager.default.replaceItemAt(url, withItemAt: temp)
        } catch {
            try? data.write(to: url, options: .atomic)
            try? FileManager.default.removeItem(at: temp)
        }
    }
}
