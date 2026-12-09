import Foundation

enum LauncherProfile {
    static let preview = Bundle.main.bundleIdentifier == "com.leo.leolauncher.preview"
    static let folder = preview ? "LeoLauncher Preview" : "LeoLauncher"
    static let urlScheme = preview ? "leolauncher-preview" : "leolauncher"
    static var cloudEnabled: Bool { !preview && FileManager.default.ubiquityIdentityToken != nil }

    static let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
    static let cloudFolder = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs/LeoLauncher", isDirectory: true)
}
