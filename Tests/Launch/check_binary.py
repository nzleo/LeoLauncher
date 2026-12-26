"""Check the actual release slices, including builds with pre-Swift 6.2 import rules."""
import re
import subprocess
import sys


def check(binary, arch):
    assembly = subprocess.check_output(["xcrun", "otool", "-arch", arch, "-tvV", binary])
    text = subprocess.check_output(["xcrun", "swift-demangle"], input=assembly).decode()
    # Match only the synchronous NSWorkspace reply, not its nested MainActor task.
    callbacks = re.findall(
        r"^(closure #\d+ (?:@Sendable )?\([\w.]*NSRunningApplication\?[^\n]* in LeoLauncher\.LauncherStore\.launch\([^\n]+:)\n"
        r"((?:[0-9a-fA-F]{16}\s+[^\n]+\n)+)", text, re.MULTILINE
    )
    if len(callbacks) != 1:
        return f"expected one launch callback, found {len(callbacks)}"
    name, body = callbacks[0]
    if not re.search(r"\bretq?\b", body):
        return "incomplete launch callback disassembly"
    if re.search(r"swift_task_(?:isCurrentExecutor|reportUnexpectedExecutor|checkIsolated)", body):
        return "runtime executor assertion in the synchronous launch callback"
    if "@Sendable" not in name:
        return "launch callback lacks @Sendable"
    print(f"{arch}: @Sendable launch callback, no synchronous executor assertion")
    return None


if __name__ == "__main__":
    failed = False
    for architecture in ("arm64", "x86_64"):
        problem = check(sys.argv[1], architecture)
        if problem:
            print(f"{architecture}: {problem}", file=sys.stderr)
            failed = True
    sys.exit(int(failed))
