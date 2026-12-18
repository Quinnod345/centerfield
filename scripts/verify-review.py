#!/usr/bin/env python3
"""Check a native two-window ReviewRun and the independent monitor's samples."""
import argparse
import json
import math
import re
from pathlib import Path
from statistics import median


def check(ok, message):
    if not ok:
        raise ValueError(message)


def gain(db):
    return 10 ** (db / 20)


def verify_monitor(path, pid, graph):
    text = path.read_text()
    check(f"PID={pid}\n" in text, "Reader connected to a different application")
    groups = re.findall(r"^(\d+) frames=(\d+) A=([\d.]+) B=([\d.]+)$", text, re.M)
    check([int(i) for i, *_ in groups] == list(range(32)), "Incomplete monitor capture")
    check(all(int(n) >= 3500 for _, n, *_ in groups), "Too few samples in a monitor window")
    readings = [(float(a), float(b)) for _, _, a, b in groups]
    a, b = (median(pair[i] for pair in readings[:3]) for i in range(2))
    check(min(a, b) > 0.00001, "No signal on the monitor before listening")
    # The device's master volume is independent of the app. Reference its
    # original two-tone mix and check the gains relative to that baseline.
    path_a, path_b = graph["paths"]
    cutoff = path_b["highPassHz"]
    ratio = math.tan(math.pi * cutoff / 48000) / math.tan(math.pi * 1500 / 48000)
    transfer = gain(path_b["gainDB"]) / (1 + ratio**4)
    check(abs(b / a - transfer / gain(path_a["gainDB"])) < 0.01, "Unexpected path balance")
    cue = gain(graph["cueGainDB"])
    phases = [
        ("original", (a, b)),
        ("source", (0, b * cue / transfer)),
        ("path", (0, b * cue)),
        ("sum", (a * cue, b * cue)),
        ("return", (a, b)),
    ]
    start = 0
    for name, expected in phases:
        # Require 3 consecutive settled windows per stage. A transition may
        # land within an individual measurement window.
        def matches(pair):
            return all(abs(x - y) < (0.01 * y if y else expected[1] * 0.001)
                       for x, y in zip(pair, expected))
        pos = next((i for i in range(start, len(readings) - 2)
                    if all(map(matches, readings[i:i + 3]))), None)
        check(pos is not None, f"Missing stable monitor signal for {name}")
        start = pos + 3
    check(all(map(matches, readings[-3:])), "Monitor did not stay restored")
    return sum(int(n) for _, n, *_ in groups)


def verify(root, width, height):
    def load(step):
        return json.loads((root / f"{step}.json").read_text())
    graph = load("studio")["field"]
    steps = "cancel connect trace select level up down mute before after sum audition launch".split()
    records = {step: load(step) for step in steps}
    for step, r in records.items():
        check((r["width"], r["height"]) == (width, height), f"{step} window size")
        check(r["step"] == step, f"Unexpected report for {step}")
    connect, edit, release = (records[k] for k in ("connect", "level", "audition"))
    check(records["cancel"]["paths"] == 1 and connect["paths"] == connect["incoming"] == 2,
          "Invalid drop or successful patch did not behave as expected")
    check(connect["from"] == graph["sources"][1]["id"] and connect["to"] == graph["headphoneID"],
          "Wrong connection")
    check(connect["to"] in records["trace"]["selection"], "Output trace failed")
    check(connect["lastID"] in records["select"]["selection"], "Could not select connection")
    # A grab 7 points left of the thumb center must keep its offset. The 31 pt
    # move uses the 24 dB segment spanning 54% of the 218 pt fader travel.
    expected_db = round(-31 * 24 / (0.54 * 218), 1)
    check(abs(edit["db"] - expected_db) < .01 and edit["lastHit"] == "GripView", "Fader drag failed")
    check(records["up"]["muted"] and records["down"]["muted"] and not records["mute"]["muted"],
          "Mute did not toggle")
    for key, delta in (("up", 1), ("down", 0)):
        check(abs(records[key]["db"] - edit["db"] - delta) < .01, f"{key} gain")
    seen = 0
    for step, kind, key in (("before", "source", "from"), ("after", "path", "lastID"),
                            ("sum", "output", "to"), ("audition", "", "")):
        r = records[step]
        check(r["pid"] == connect["pid"] and r["running"], f"{step} playback")
        expected = f"{kind}({connect[key]})" if kind else "nil"
        check(expected in r["listening"], f"{step} listen point")
        check(r["consumed"] > seen, f"{step} monitor stalled")
        check(r["underruns"] == r["overruns"] == 0, f"{step} monitor buffer fault")
        seen = r["consumed"]
        check(r["filter"] == 120 and r["mapping"] == 3 and not r["muted"], f"{step} path edits")
    launch = records["launch"]
    check(launch["pid"] != release["pid"] and not launch["running"] and launch["listening"] == "nil",
          "Expected a fresh idle process")
    for key in ("paths", "from", "to", "lastID", "mapping", "filter", "db", "muted"):
        check(launch[key] == release[key], f"Relaunch did not preserve {key}")
    last = graph["paths"][-1]
    check(last["id"] == launch["lastID"] and last["highPassHz"] == 120 and
          abs(last["gainDB"] - edit["db"]) < .01, "Saved connection mismatch")
    check({(m["sourceChannel"], m["destinationChannel"]) for m in last["mapping"]}
          == {(0, 0), (1, 1), (0, 1)}, "Wrong channel assignments")
    n = verify_monitor(root / "monitor.txt", release["pid"], graph)
    print(f"PASS {width}×{height} · {release['pid']} → {launch['pid']} · "
          f"{n:,} independent monitor frames · {seen:,} frames played · "
          f"{release['underruns']} underruns, {release['overruns']} overruns")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("suite", type=Path)
    args = parser.parse_args()
    verify(args.suite / "small", 920, 600)
    verify(args.suite / "large", 1280, 800)
