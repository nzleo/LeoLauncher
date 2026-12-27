"""Exercise the production store, index and tile loader without booting the app."""
import os
import sys
from pathlib import Path
import platform
import subprocess
import tempfile

src = Path("Sources/LeoLauncher")
with tempfile.TemporaryDirectory(dir=os.environ["TMPDIR"]) as tmp:
    root = Path(tmp)
    def fixture(name, start, end, replacement):
        text = (src / name).read_text()
        a = text.index(start)
        b = text.index(end, a)
        (root / name).write_text(text[:a] + replacement + text[b:])

    fixture("AppScanner.swift", "        let handlerTypes:", "    static func scan(roots:", """
        return scan(roots: [], additional: Probe.targets())
    }

""")
    scanner = root / "AppScanner.swift"
    text = scanner.read_text()
    marker = "        let values = try? url.resourceValues(forKeys: ["
    assert text.count(marker) == 1
    scanner.write_text(text.replace(marker, "        Probe.beforeMetadata(url)\n" + marker))
    fixture("IconCache.swift", "    static let shared = IconLoader()", "    private struct Key:", """
    static let shared = IconLoader(directory: FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString))
""")
    mocks = Path("Tests/Launch/Launch.swift").read_text().split("#if !SYSTEM_LAUNCH")[0]
    (root / "Mocks.swift").write_text(mocks.replace("private func waitFor", "func waitFor"))
    store = (src / "LauncherStore.swift").read_text()
    store = store.replace("private var classifyAfterDiscovery = false",
                          "private var classifyAfterDiscovery = Probe.classification")
    store = store.replace("let raw = AppScanner.scan()", "let raw = Probe.fixture(AppScanner.scan())")
    store = store.replace("ITunesLookup.genre(for: app.name)", "Probe.genre(for: app.name)")
    (root / "LauncherStore.swift").write_text(store)

    files = [p for p in src.glob("*.swift") if p.name not in
             ("LeoLauncherApp.swift", "CloudStore.swift", "AppScanner.swift", "IconCache.swift", "LauncherStore.swift")]
    binary = root / "check"
    subprocess.run(["swiftc", "-swift-version", "6", "-parse-as-library", "-target",
                    platform.machine() + "-apple-macosx14.0", *files, *root.glob("*.swift"), "Tests/Discovery/FirstList.swift",
                    "-Xlinker", "-sectcreate", "-Xlinker", "__TEXT", "-Xlinker", "__info_plist",
                    "-Xlinker", "Packaging/Info.plist", "-o", binary], check=True, timeout=120)
    for mode in ["fixture", "classification"] + (["installed"] if "--installed" in sys.argv else []):
        subprocess.run([binary, mode, "-AppleLanguages", "(zh-Hans-US,en-US)"],
                       env=dict(os.environ, TMPDIR=str(root) + "/"), check=True, timeout=25)
