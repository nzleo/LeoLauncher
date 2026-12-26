"""python3 Tests/Launch/run.py [--system] — no launcher UI, boot, login items or user state."""
import argparse
import os
from pathlib import Path
import platform
import plistlib
import subprocess
import tempfile
import uuid

tests = Path(__file__).resolve().parent
source = tests.parents[1] / "Sources" / "LeoLauncher"
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--system", action="store_true", help="Open a disposable target on a hosted macOS runner")
system = parser.parse_args().system
if system and (os.environ.get("GITHUB_ACTIONS") != "true" or not os.environ.get("RUNNER_TEMP")):
    parser.error("--system requires a GitHub Actions runner")


def replace_once(text, old, new):
    if text.count(old) != 1:
        raise ValueError("Launch test hook changed: " + old)
    return text.replace(old, new)


def target(root):
    # Only the small, self-terminating target. Never build the Interaction Probe.
    app = root / "Target.app"
    executable = app / "Contents" / "MacOS" / "Target"
    executable.parent.mkdir(parents=True)
    identity = "local.launch-check." + uuid.uuid4().hex
    info = dict(CFBundleIdentifier=identity, CFBundleName="Target", CFBundleExecutable="Target",
                CFBundleVersion="1", CFBundlePackageType="APPL", LSUIElement=True)
    (app / "Contents" / "Info.plist").write_bytes(plistlib.dumps(info))
    subprocess.run(["xcrun", "clang", "-fobjc-arc", "-framework", "AppKit",
                    tests.parent / "Interaction" / "Target.m", "-o", executable], check=True)
    subprocess.run(["codesign", "-s", "-", app], check=True)
    return [app, identity]


with tempfile.TemporaryDirectory(prefix="launch-check-") as temp:
    root = Path(temp)
    # Compile the store and its dependencies as a CLI. The test supplies in-memory
    # persistence and no application delegate, so it cannot run the app's boot path.
    files = [p for p in sorted(source.glob("*.swift"))
             if p.name not in ("LeoLauncherApp.swift", "CloudStore.swift", "LauncherStore.swift")]
    store = source / "LauncherStore.swift"
    args = ["xcrun", "swiftc", "-swift-version", "6", "-O", "-parse-as-library",
            "-target", platform.machine() + "-apple-macosx14.0"]
    if system:
        args += ["-D", "SYSTEM_LAUNCH"]
    else:
        # Control delivery order without opening any application. Count completed
        # main-actor tasks even when they deliberately discard a stale/duplicate reply.
        text = replace_once(store.read_text(), "NSWorkspace.shared.openApplication(",
                            "Replies.enqueue(")
        entry = "Task { @MainActor [weak self] in"
        text = replace_once(text, entry, entry + "\n                defer { Replies.handled += 1 }")
        store = root / store.name
        store.write_text(text)
    check = root / "check-launch"
    subprocess.run([*args, *files, store, tests / "Launch.swift", "-o", check], check=True)
    subprocess.run([check, *(target(root) if system else [])], check=True, timeout=65)
