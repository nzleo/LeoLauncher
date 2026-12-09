import Foundation

// Run in a fresh process for each language order. Link the release Info.plist
// into this command-line executable so Foundation negotiates as it does in the app.
@main
enum LocalizedNameChecks {
    static func main() {
        let chinese = CommandLine.arguments[1] == "zh"
        let samples = [
            ("/System/Applications/Calculator.app", "Calculator", "计算器"),
            ("/System/Applications/Calendar.app", "Calendar", "日历"),
            ("/System/Applications/Utilities/Activity Monitor.app", "Activity Monitor", "活动监视器"),
            ("/System/Applications/Utilities/Terminal.app", "Terminal", "终端"),
            ("/System/Applications/QuickTime Player.app", "QuickTime Player", "QuickTime Player")
        ]
        for (path, original, translated) in samples {
            let url = URL(fileURLWithPath: path)
            let expected = chinese ? translated : original
            for _ in 0..<2 {
                guard let app = AppScanner.inspect(url) else { fatalError("Missing sample: \(path)") }
                precondition(app.displayName == expected, "\(path): expected \(expected), got \(app.displayName)")
                precondition(app.originalName == original)
            }
        }
        print("Verified installed application names for \(Locale.preferredLanguages)")
    }
}
