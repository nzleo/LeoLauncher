"""Read a probe events.tsv file and print per-interaction timings, in milliseconds."""
from collections import defaultdict
from pathlib import Path
import sys


def read_cases(path):
    cases = defaultdict(lambda: defaultdict(list))
    current = "boot"
    for line in Path(path).read_text().splitlines():
        fields = line.split("\t", 2)
        if len(fields) < 2:
            continue
        try:
            clock = float(fields[0])
        except ValueError:
            continue
        event = fields[1]
        value = fields[2] if len(fields) == 3 else ""
        if event == "case":
            current = value
        cases[current][event].append((clock, value))
    return cases


def values(case, key):
    return [value for _, value in case[key]]


def gap(start, end):
    if start and end:
        return f"{end[0][0] - start[0][0]:.2f}"
    return "—"


def report(cases):
    print("case\tshow\tdown-to-pressed\tup-to-request\trequest-to-result\trequests\tresults")
    for label, events in cases.items():
        down = [e for e in events["delivered"] if e[1].endswith(": 1)")]
        up = [e for e in events["delivered"] if e[1].endswith(": 2)")]
        pressed = [e for e in events["pressed"] if e[1] == "true"]
        print(label, gap(events["show-begin"], events["show-return"]), gap(down, pressed),
              gap(up, events["request"]), gap(events["request"], events["completion"]),
              len(events["request"]), ",".join(values(events, "completion")), sep="\t")


def check(cases, reduced_motion=False):
    expected = ["cold-center", "corner", "burst", "after-drag", "search", "timeline", "color", "keyboard"]
    expected.extend(f"repeat-{i}" for i in range(1, 7))
    for name in expected + ["failure"]:
        assert values(cases[name], "request") == ["目标001" if name == "failure" else "目标000"], name
        assert values(cases[name], "completion") == ["error" if name == "failure" else "ok"], name
    assert len({pid for c in cases.values() for pid in values(c, "pid")}) == 1, "duplicate processes"
    if cases["drag"]["new-category"]:
        assert values(cases["drag"], "new-category") == ["dev"], "cross-category drop"
    assert values(cases["drag"], "drag-complete") == ["true"] and not cases["drag"]["request"]
    assert values(cases["failure"], "visible") == ["true"], "error recovery"
    assert values(cases["rapid-reopen"], "rapid-visible") == ["true"]
    assert values(cases["rapid-reopen"], "failed-record") == ["0"]
    for key, value in [("color-button", "color"), ("jump", "system"), ("typed", "o"),
                       ("first-escape-hidden", "true"), ("escape-hidden", "true")]:
        assert value in values(cases["navigation"], key), key
    assert all(thread == "worker" for c in cases.values() for thread in values(c, "scan"))
    assert all(not cases[f"repeat-{i}"]["scan"] for i in range(1, 7))
    board = cases["board"]
    assert values(board, "index-shift") == ["0.0"]
    assert values(board, "visible-indexes") == ["14"]
    assert float(values(board, "vertical-travel")[0]) > 0
    assert values(board, "reachable") == values(board, "discovered")
    for key in ["blank-function", "blank-color", "blank-time", "blank-search-onlytarget",
                "blank-search-no-match-at-all", "blank-footer", "scroll-tail-visible", "next-blank-closed",
                "outside-closed", "default-obscure-visible", "explicit-obscure-filter", "hidden-excluded", "restored"]:
        assert values(board, key) == ["true"], key
    if reduced_motion:
        assert values(cases["corner"], "reduce-motion") == ["true"]


if __name__ == "__main__":
    report(read_cases(sys.argv[1]))
