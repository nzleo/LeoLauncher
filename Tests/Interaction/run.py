"""Run in a logged-in Mac session: python3 Tests/Interaction/run.py [v1.0.3|working] [app count].
Only the designated disposable target is launched successfully. All synthetic input is posted to the probe window.
Set SDKROOT to select an installed SDK. LEO_PROBE_ARCH=x86_64 builds the Intel test executable.
LEO_REDUCE_MOTION=1 overrides the probe environment only. LEO_PROBE_IMAGE=1 saves its panel image.
LEO_CROSS_DROP=1 moves the target between two categories. Probe and logs stay in the printed temporary directory.
"""
import fcntl
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys
import tempfile
import uuid

from metrics import read_cases, check, report

tests = Path(__file__).resolve().parent
repo = tests.parents[1]
revision = sys.argv[1] if len(sys.argv) > 1 else "working"
count = int(sys.argv[2]) if len(sys.argv) > 2 else 120
root = Path(tempfile.mkdtemp(prefix="leo-click-"))
print(root, flush=True)
src = root / "Sources/LeoLauncher"
src.mkdir(parents=True)
if revision == "working":
    shutil.copytree(repo / "Sources", root / "Sources", dirs_exist_ok=True)
    shutil.copy(repo / "Package.swift", root)
else:
    archive = subprocess.check_output(["git", "archive", revision, "Sources", "Package.swift"], cwd=repo)
    subprocess.run(["tar", "-xf", "-", "-C", root], input=archive, check=True)
fixtures = root / "Fixtures"
fixtures.mkdir()
bundle_prefix = "local.leoprobes." + uuid.uuid4().hex

def info(bundle, name, identifier, **extra):
    contents = bundle / "Contents"
    contents.mkdir(parents=True)
    plist = dict(CFBundleName=name, CFBundleIdentifier=identifier, CFBundleVersion="1",
                 CFBundlePackageType="APPL", CFBundleExecutable="Probe", **extra)
    (contents / "Info.plist").write_bytes(plistlib.dumps(plist))

for i in reversed(range(count)):
    name = "目标%03d" % i
    folder = fixtures / "Vendor/Suite/Tools" if i == count - 1 and revision == "working" else fixtures
    bundle = folder / (name + ".app")
    info(bundle, name, bundle_prefix + ".item" + str(i) + {0: ".onlytarget", 1: ".onlybroken"}.get(i, ""),
         LSApplicationCategoryType="public.app-category.utilities", LSUIElement=True)
    binary = bundle / "Contents/MacOS/Probe"
    binary.parent.mkdir()
    if i == 0:
        subprocess.run(["clang", "-fobjc-arc", "-framework", "AppKit", str(tests / "Target.m"),
                        "-o", binary], check=True)
        subprocess.run(["codesign", "-s", "-", str(bundle)], check=True)

    else:
        binary.symlink_to("/usr/bin/true")

def replace(file, before, after):
    path = src / file
    source = path.read_text()
    if source.count(before) != 1:
        raise ValueError(f"probe hook changed in {file}: {before}")
    path.write_text(source.replace(before, after))

# Scope scanning to real fixture bundles. Disable persistence and background enrichment in both builds.
p = src / "AppScanner.swift"
s = p.read_text()
start = s.index("    static var scanRoots:")
end = s.index("    static func scan()", start)
p.write_text(s[:start] + "    static var scanRoots: [URL] { [Probe.root.appendingPathComponent(\"Fixtures\")] }\n"
             + "    static var watchedRoots: [URL] { [] }\n" + s[end:])
if "indexedApplications()" in s:
    source = p.read_text()
    a = source.index("    static func scan()")
    b = source.index("    static func scan(roots:", a)
    p.write_text(source[:a] + '    static func scan() -> [RawApp] { Probe.trace("scan", Thread.isMainThread ? "main" : "worker"); return scan(roots: scanRoots, additional: []) }\n' + source[b:])
else:
    replace("AppScanner.swift", "if selfURL.pathExtension", "if false, selfURL.pathExtension")
    replace("AppScanner.swift", "var seen = Set<String>()", 'Probe.trace("scan", Thread.isMainThread ? "main" : "worker"); var seen = Set<String>()')
p = src / "CloudStore.swift"
s = p.read_text()
start = s.index("    func load()")
end = s.index("    func merge(", start)
p.write_text(s[:start] + "    func load() -> PersistedState { .default }\n    func save(_ state: PersistedState) {}\n" + s[end:])
p = src / "IconCache.swift"
s = p.read_text()
start = s.index("        let root = ")
end = s.index("        try?", start)
p.write_text(s[:start] + '        let root = Probe.root.appendingPathComponent("Icons")\n' + s[end:])
replace("LauncherStore.swift", "        applyLoginItem()\n        applyHotKeys()", "        // probe skips system registrations")
replace("LauncherStore.swift", "        Task { await self.enrichUnknownApps() }", "        // probe has known categories")
replace("LauncherStore.swift", "func launch(_ app: AppRecord) {", 'func launch(_ app: AppRecord) {\n        Probe.trace("action", app.name)')
replace("LauncherStore.swift", "NSWorkspace.shared.openApplication(at:", 'Probe.trace("request", app.name)\n        NSWorkspace.shared.openApplication(at:')
p = src / "LauncherStore.swift"
s = p.read_text().replace("{ _, _ in }", '{ running, error in Probe.completed(running, error) }')
s = s.replace('let failure = error?.localizedDescription', 'Probe.completed(running, error)\n            let failure = error?.localizedDescription')
p.write_text(s)
replace("OverlayView.swift", "dropCategory = hovering ? category : nil",
        'if hovering && (!Probe.crossDrop || category == .dev) { Probe.enteredDropTarget = true; Probe.trace("drag-entered", category.rawValue) }; dropCategory = hovering ? category : nil')
replace("OverlayView.swift", "store.reassign(app, to: category)\n        dropCategory", 'Probe.didDrop = true; Probe.trace("drop", app.name)\n        store.reassign(app, to: category)\n        dropCategory')
# Passive coordinate marker; the button, drag interaction, hit test and action remain the app's.
replace("OverlayView.swift", "Text(category.title)\n                    .font", 'Text(category.title)\n                    .background(ProbeMarker(name: "category-" + category.rawValue).allowsHitTesting(false))\n                    .font')
replace("OverlayView.swift", ".accessibilityLabel(help)", '.accessibilityLabel(help)\n            .background(ProbeMarker(name: help).allowsHitTesting(false))')
replace("OverlayView.swift", ".help(item.title)", '.help(item.title)\n                            .background(ProbeMarker(name: "index-" + item.title).allowsHitTesting(false))')
replace("OverlayView.swift", "focusedSection = id", 'Probe.trace("jump", id)\n        focusedSection = id')
replace("OverlayView.swift", ".accessibilityLabel(app.name)", ".accessibilityLabel(app.name)\n        .background(Group { if Probe.markAll || app.name == \"目标000\" || app.name == \"目标001\" { ProbeMarker(name: app.name) } }.allowsHitTesting(false))")
replace("OverlayBoards.swift", '.help("\\(app.name) ·', '.background(Group { if Probe.markAll || app.name == \"目标000\" || app.name == \"目标001\" { ProbeMarker(name: app.name) } }.allowsHitTesting(false))\n        .help("\\(app.name) ·')
p = src / "LeoLauncherApp.swift"
p.write_text(p.read_text().replace("@main\n", ""))
shutil.copy(tests / "Probe.swift", src)
if os.environ.get("LEO_REDUCE_MOTION") == "1":
    # SwiftUI exposes this system preference as read-only. Substitute just its input in the
    # disposable module to exercise the same production branches without changing system settings.
    for name in ["OverlayView.swift", "OverlayBoards.swift"]:
        path = src / name
        path.write_text(path.read_text().replace(
            "@Environment(\\.accessibilityReduceMotion) private var reduceMotion", "private let reduceMotion = true"))
if (src / "LauncherProfile.swift").exists():
    replace("OverlayView.swift", ".scaleEffect(configuration.isPressed",
            '.onChange(of: configuration.isPressed) { _, down in Probe.trace("pressed", String(down)); if down { Probe.trace("reduce-motion", String(reduceMotion)) } }\n            .scaleEffect(configuration.isPressed')
app = root / "Interaction Probe.app"
info(app, "Interaction Probe", bundle_prefix, LSUIElement=True)
exe = app / "Contents/MacOS/Probe"
exe.parent.mkdir()
args = ["swift", "build", "-c", "release", "--build-system", "native"]
if os.environ.get("LEO_PROBE_ARCH"):
    args += ["--arch", os.environ["LEO_PROBE_ARCH"]]
if os.environ.get("SDKROOT"):
    args += ["--sdk", os.environ["SDKROOT"]]
with (root / "build.log").open("w") as log:
    result = subprocess.run(args, cwd=root, stdout=log, stderr=subprocess.STDOUT)
if result.returncode:
    print((root / "build.log").read_text()[-8000:])
    sys.exit(result.returncode)
shutil.copy(root / ".build/release/LeoLauncher", exe)
subprocess.run(["codesign", "-s", "-", str(app)], check=True)
env = dict(os.environ, LEO_PROBE_ROOT=str(root))
# Only one probe may own the key window during a synthetic input sequence.
with (Path(tempfile.gettempdir()) / "leo-interaction-ui.lock").open("a") as lock:
    fcntl.flock(lock, fcntl.LOCK_EX)
    with (root / "events.tsv").open("w") as log:
        result = subprocess.run([str(exe)], env=env, stdout=log, timeout=120)
events = root / "events.tsv"
print(events.read_text(), end="")
if result.returncode:
    sys.exit(result.returncode)
cases = read_cases(events)
report(cases)
if revision == "working":
    assert cases["board"]["discovered"][0][1] == str(count)
    check(cases, reduced_motion=os.environ.get("LEO_REDUCE_MOTION") == "1")
    print("Interaction checks passed.")
