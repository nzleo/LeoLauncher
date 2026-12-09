import Foundation

enum LauncherProfile {
    static let navigationPreview = Bundle.main.bundleIdentifier == "com.leo.leolauncher.navigation-preview"
    static let preview = navigationPreview || Bundle.main.bundleIdentifier == "com.leo.leolauncher.preview"
    static let folder = navigationPreview ? "LeoLauncher Navigation Preview" : preview ? "LeoLauncher Preview" : "LeoLauncher"
    static let urlScheme = navigationPreview ? "leolauncher-navigation-preview" : preview ? "leolauncher-preview" : "leolauncher"
    static var cloudEnabled: Bool { !preview && FileManager.default.ubiquityIdentityToken != nil }

    static let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
    static let cloudFolder = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs/LeoLauncher", isDirectory: true)
}
