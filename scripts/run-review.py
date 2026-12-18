#!/usr/bin/env python3
"""Exercise isolated native windows using a local mac-cua installation."""
import argparse
import json
import os
from pathlib import Path
import plistlib
import subprocess
import sys
import time

os.environ["MAC_CUA_CURSOR"] = "0"
from AppKit import NSRunningApplication
from cua.capture import capture_window_meta
from cua.dispatch import call_tool


REVIEW = "dev.centerfield.review"
HERE = Path(__file__).resolve().parent


def check(ok, why):
    if not ok:
        raise RuntimeError(why)


def nodes(element):
    yield element
    for child in element.get("children", []):
        yield from nodes(child)


def label(node):
    return " ".join(str(node.get(k, "")) for k in ("title", "description", "label", "identifier")).strip()


def wait_for(predicate, reason, seconds=8):
    deadline = time.monotonic() + seconds
    while time.monotonic() < deadline:
        answer = predicate()
        if answer:
            return answer
        time.sleep(0.08)
    raise RuntimeError(reason)


def atomic(path, text):
    staging = path.with_suffix(".pending")
    staging.write_text(text)
    staging.replace(path)


def window_list():
    from Quartz import CGWindowListCopyWindowInfo, kCGWindowListOptionOnScreenOnly, kCGNullWindowID
    return CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly, kCGNullWindowID)


def desktop_checks(folder, state, press, gesture):
    """Exercise menu dispatch, keyboard equivalents, custom controls and the offline guide."""
    large = folder.name == "large"
    output = "Studio receiver" if large else "Studio speakers"
    records = []

    def expect(step, **expected):
        report = gesture(step)
        for key, value in expected.items():
            check(report[key] == value, f"{step} expected {key}={value!r}, got {report[key]!r}")
        check(not report["running"], "The desktop suite must stay idle")
        records.append(dict(step=step, pid=report["pid"], actual={k: report[k] for k in expected}))
        atomic(folder / "desktop.json", json.dumps(records, indent=2))
        return report

    def enter(title, value):
        snapshot = state()
        match = [n for n in nodes(snapshot["tree"]) if title in label(n) and n["role"] == "AXTextField"]
        check(len(match) == 1, f"Missing editor for {title}")
        result = call_tool("set_value", dict(index=match[0]["index"], state_id=snapshot["state_id"],
                                             value=value, ax_only=True))
        check(result.get("ok"), f"Could not edit {title}")
        time.sleep(0.3)

    def capture(name, title="CenterField Review"):
        pid = state()["pid"]
        windows = window_list()
        ids = [w["kCGWindowNumber"] for w in windows
               if w.get("kCGWindowOwnerPID") == pid and w.get("kCGWindowName") == title]
        check(len(ids) == 1, f"Expected one visible {title} window")
        image, meta = capture_window_meta(ids[0], fmt="png", max_width=1850)
        check(image and meta.get("window_bounds"), f"Missing {name} window capture")
        (folder / f"{name}.png").write_bytes(image)

    print("Checking hover, drag targets, cancellation and Undo", flush=True)
    baseline = expect("report", unchanged=True, canUndo=False, paths=2, sources=2, receiving=False)
    for action, hit, trace in [
        ("flyby", "", 0), ("source", "source", 3), ("socket", "sourceJack", 3),
        ("wire", "cable", 3), ("label", "gain", 3), ("output", "output", 3),
        ("out-socket", "outputJack", 3), ("new", "newInput", 0),
        ("quick", "shortcut", 0), ("leave", "", 0),
    ]:
        report = expect("pointer-" + action, handled=True, near=hit, detail=hit, traceCount=trace,
                        unchanged=True, selection=baseline["selection"], receiving=False, pending=False,
                        canUndo=False, dragging=False)
        check(bool(report["hint"]) == bool(hit), f"Unexpected hover description at {action}")
        if action in ("socket", "wire", "quick"):
            capture("over-" + action)
    expect("pointer-compatible", handled=True, unchanged=True, target="output", dragging=True, refusal="")
    capture("offer")
    expect("pointer-cancel", handled=True, dragging=False, unchanged=True, canUndo=False, selection=baseline["selection"])
    for action, reason in [("duplicate", "Already connected"), ("self", "A Mac input can’t feed itself"),
                           ("outside", ""), ("quick-cancel", "")]:
        expect("pointer-" + action, handled=True, unchanged=True, dragging=True, target="", refusal=reason)
        if action == "duplicate":
            capture("blocked")
        expect("pointer-drop", handled=True, unchanged=True, dragging=False, canUndo=False)
    expect("pointer-phones", handled=True, unchanged=True, receiving=False)
    expect("pointer-cancel", handled=True, unchanged=True, receiving=False)
    expect("pointer-quick-input", handled=True, unchanged=True, target="newInput")
    expect("pointer-drop", handled=True, editor="input", unchanged=True, draft=True)
    press("Close New Mac input")
    expect("report", draft=False, editor="", unchanged=True, canUndo=False)
    expect("pointer-quick-drop", handled=True, unchanged=True, target="output")
    # A dropped cable seats closed, and undoing it chooses no other cable.
    expect("pointer-drop", handled=True, paths=3, sources=3, canUndo=True, selection="nil")
    expect("undo", handled=True, unchanged=True, canUndo=False, canRedo=True, selection="nil")
    # The desk opens with nothing chosen. Tab chooses the first cable, whose editor holds the fader used below.
    check(baseline["selection"] == "nil", "The desk opened with something chosen")
    first = expect("tab", unchanged=True)
    check("path" in first["selection"], "Tab did not choose a cable")
    expect("pointer-trim", handled=True, db=-10)
    expect("pointer-more", handled=True, db=-15)
    expect("pointer-cancel", handled=True, unchanged=True, canUndo=False, canRedo=True)
    expect("pointer-trim", handled=True, db=-10)
    expect("pointer-more", handled=True, db=-15)
    expect("pointer-drop", handled=True, db=-15, canUndo=True)
    expect("undo", handled=True, unchanged=True, canUndo=False)
    expect("pointer-fine", handled=True, db=-1)
    expect("pointer-drop", handled=True, db=-1)
    expect("undo", handled=True, unchanged=True, canUndo=False)
    for widget, key in [("fader", "firstLevel"), ("dial", "cueGain")]:
        normal = expect("pointer-" + widget, handled=True, unchanged=False)
        capture("adjust-" + widget)
        expect("pointer-cancel", handled=True, unchanged=True, canUndo=False, canRedo=True)
        fine = expect("pointer-" + widget + "-fine", handled=True, unchanged=False)
        check(0 < abs(fine[key] - baseline[key]) < abs(normal[key] - baseline[key]), f"{widget} fine adjustment")
        expect("pointer-cancel", handled=True, unchanged=True, canUndo=False, canRedo=True)
    expect("pointer-small-move", handled=True, unchanged=True, pending=True)
    expect("escape", pending=False, unchanged=True)
    expect("tab", selection=first["selection"], unchanged=True)
    print("Checking Settings, menu dispatch and About", flush=True)
    expect("settings", handled=True, stepSize=1, grid=True)
    press("Keyboard gain step")
    press("0.5 dB")
    capture("settings", "Settings")
    press("Desk")
    press("Show the dot grid")
    press("Show Quick Add")
    expect("report", stepSize=0.5, grid=False, quickAdd=False)
    press("Headphones")
    capture("headphones", "Settings")
    expect("dismiss-panels", handled=True)
    expect("up", firstLevel=-8.5)
    expect("status-mute", handled=True, firstMuted=True)
    expect("undo", handled=True, firstMuted=False)
    expect("redo", handled=True, firstMuted=True)
    expect("status-mute", handled=True, firstMuted=False)
    expect("about", handled=True)
    capture("about", "About CenterField")
    press("License")
    check("Permission is hereby granted" in str(state()["tree"]), "License is missing")
    press("Done")
    expect("dismiss-panels", handled=True)
    print("Checking Help, search, history and keyboard shortcuts", flush=True)
    expect("shortcuts", handled=True, guide="Keyboard shortcuts")
    capture("keyboard", "CenterField Help")
    expect("help", handled=True, guide="Your first mix")
    expect("find", handled=True)
    enter("Search CenterField Help", "Zoom")
    expect("report", guide="Share audio on a call", query="Zoom")
    capture("guide", "CenterField Help")
    press("Read Echo or doubled sound")
    expect("report", guide="Echo or doubled sound", query="")
    press("Back")
    expect("report", guide="Share audio on a call", query="Zoom")
    press("Forward")
    expect("report", guide="Echo or doubled sound")
    expect("dismiss-panels", handled=True)
    print("Checking output tabs, presets and channel editing", flush=True)
    expect("output", handled=True, outputPage="Mix")
    press("Presets")
    capture("presets")
    expect("picker-down", handled=True)
    check(abs(expect("picker-return", handled=True)["frontLevel"] - 0.9) < 0.001, "Wrong preset")
    press("Limiter")
    expect("report", limiter=False)
    press("Presets")
    press("Evening")
    check(abs(expect("report", limiter=True)["frontLevel"] - 0.85) < 0.001, "Saved output mix did not apply")
    capture("mix")
    press("Channels")
    expect("report", outputPage="Channels")
    capture("channels")
    press("Sends")
    expect("report", outputPage="Sends")
    if large:
        press("Quick route")
        press("Front pair to surrounds")
        expect("report", sends=2)
    else:
        press("From")
        press("Right")
        press("To")
        press("Left")
        press("Add send")
        expect("report", sends=1)
    capture("sends")
    press("Presets")
    expect("picker-down", handled=True, sends=2 if large else 1)
    capture("replace-sends")
    expect("picker-escape", handled=True, sends=2 if large else 1, outputPage="Sends")
    print("Checking in-place filter editing, keyboard, isolation and undo", flush=True)
    route = "Left → Left surround" if large else "Right → Left"
    def hz(value):
        return [value, 100] if large else [value]
    original = 100 if large else 0
    expect("filter-scrub", handled=True, curve="", cutoffs=hz(72))
    expect("undo", handled=True, cutoffs=hz(original))
    expect("filter-open", handled=True, curve=route, hz=original, cutoffs=hz(original))
    expect("filter-cancel", handled=True, curve=route, hz=original, cutoffs=hz(original))
    expect("filter-drag", handled=True, hz=72, cutoffs=hz(72))
    expect("filter-flyby", handled=True, hz=72, cutoffs=hz(72))
    check("Preview · 200 Hz" not in str(state()["tree"]), "Passing over a stop must not latch")
    expect("filter-preview", handled=True, hz=72, cutoffs=hz(72))
    check("Preview · 200 Hz" in str(state()["tree"]), "The comparison should identify its candidate")
    capture("comparison")
    expect("filter-leave", handled=True, hz=72, cutoffs=hz(72))
    check("Preview · 200 Hz" not in str(state()["tree"]), "The comparison must leave with the pointer")
    expect("undo", handled=True, curve=route, hz=original, cutoffs=hz(original))
    expect("redo", handled=True, curve=route, hz=72)
    expect("filter-fine", hz=77, cutoffs=hz(77))
    expect("filter-inc", hz=78)
    expect("filter-ten", hz=88)
    expect("filter-space", hz=0)
    expect("filter-space", hz=88)
    expect("filter-field", handled=True, typing=True)
    expect("filter-type", typing=True, hz=88)
    expect("filter-return", typing=False, hz=139, cutoffs=hz(139))
    expect("filter-inc", hz=140)
    expect("filter-field", handled=True, typing=True)
    expect("filter-type", typing=True, hz=140)
    expect("filter-escape", typing=False, curve=route, hz=140)
    press("Raise cutoff by 1 Hz")
    expect("report", hz=141, cutoffs=hz(141))
    capture("filter")
    press("Help with " + output)
    expect("report", guide="Tune a high-pass filter", hz=141)
    press("Example 200 Hz")
    expect("report", cutoffs=hz(141))
    capture("practice", "CenterField Help")
    expect("dismiss-panels", handled=True, curve=route)
    press("120 Hz")
    expect("report", hz=120)
    press("Enable high-pass filter")
    expect("report", hz=0)
    press("Enable high-pass filter")
    expect("report", hz=120)
    expect("filter-escape", curve="", cutoffs=hz(120), outputPage="Sends")
    capture("edited-sends")
    if large:
        press("Mix")
        press("Filter for Center bass filter")
        press("80 Hz")
        expect("report", curve="Center bass filter", bass=80, cutoffs=hz(120))
        capture("center-filter")
        press("Back to Mix")
        expect("report", curve="", outputPage="Mix", bass=80)
        press("Sends")
    press("Help with " + output)
    expect("report", guide="Add channel sends", outputPage="Sends")
    expect("dismiss-panels", handled=True)
    press("Signal")
    expect("report", outputPage="Signal")
    capture("signal")
    press("Close " + output)
    expect("signal", handled=True, outputPage="Signal")
    press("Close " + output)
    expect("input", handled=True)
    press("Close New Mac input")
    expect("headphones", handled=True)
    press("Close Headphone listen")
    print("Checking scene naming, popover dismissal and persistence", flush=True)
    expect("status-scenes", handled=True)
    enter("Name this layout", "Studio review")
    press("Save scene")
    expect("scenes", handled=True, scenes=1)
    press("Scene options for Studio review")
    expect("picker-escape", handled=True, scenes=1)
    capture("scenes")
    press("Close Scenes")
    expect("report", grid=False, quickAdd=False, scenes=1, stepSize=0.5, firstLevel=-8.5, cutoffs=hz(120))
    print(f"PASS {folder.name} · {len(records)} state checks", flush=True)


def run_suite(app, probe, desktop=False):
    info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
    check(info["CFBundleIdentifier"] == REVIEW and info.get("CFReviewRoot"), "Use a review build only")
    root = Path(info["CFReviewRoot"])
    check(root.is_absolute() and root.is_dir() and (desktop or probe.is_file()), "Missing test directory or probe")
    running = lambda: list(NSRunningApplication.runningApplicationsWithBundleIdentifier_(REVIEW))
    check(not running(), "Another review is active")
    sizes = ("small", "large", "preview") if desktop else ("small", "large")
    for size in sizes:
        folder = root / size
        folder.mkdir(exist_ok=True)
        check(not any(p.name != "fixture" for p in folder.iterdir()), "Use a fresh suite directory")
        (folder / "fixture").write_text(f"desktop-{size}" if desktop else size)

    for size in sizes:
        folder = root / size
        atomic(root / "suite", size)
        for attempt in (("edit",) if size == "preview" else ("edit", "relaunch")):
            check(not running(), "Another review is active")
            opened = call_tool("launch_app", dict(name=str(app), activate=False))
            pid = opened.get("pid")
            check(pid and opened.get("bundle_id") == REVIEW, "Could not launch review")

            def state():
                return call_tool("get_app_state", dict(pid=pid, capture_mode="none", full_tree=True, max_nodes=440))

            def press(title):
                snapshot = state()
                found = [n for n in nodes(snapshot["tree"]) if title in label(n)
                         and "AXPress" in n.get("actions", []) and n["role"] != "AXWindow"]
                found = [n for n in found if title in (n.get("title"), n.get("description"), n.get("label"))] or found
                check(len(found) == 1, f"{len(found)} matches for {title}")
                result = call_tool("perform_secondary_action", dict(index=found[0]["index"], action="AXPress",
                                                                   state_id=snapshot["state_id"], ax_only=True))
                check(result.get("ok"), f"Could not press {title}")
                time.sleep(0.35)

            def gesture(name):
                report = folder / f"{name}.json"
                previous = report.stat().st_mtime_ns if report.exists() else 0
                atomic(folder / "action", name)
                wait_for(lambda: report.exists() and report.stat().st_mtime_ns != previous, f"Missing {name} event")
                data = json.loads(report.read_text())
                check(data["pid"] == pid, f"Stale {name} report")
                return data

            try:
                print(f"{size} {attempt} pid={pid}", flush=True)
                first = folder / "launch.json"
                wait_for(lambda: first.exists() and json.loads(first.read_text())["pid"] == pid,
                         "No review window. Check the dedicated device and fixture's error.txt")
                if desktop:
                    if size == "preview":
                        check(gesture("report")["reducedFilters"], "Reduced-motion harness is off")
                        check(gesture("output")["handled"], "Could not open Output mix")
                        press("Sends")
                        press("Quick route")
                        press("Front pair to surrounds")
                        result = gesture("filter-open")
                        check(result["curve"] == "Left → Left surround", "Missing reduced-motion curve")
                        press("120 Hz")
                        result = gesture("filter-escape")
                        check(result["cutoffs"] == [120, 100] and result["curve"] == "", "Reduced-motion adjustment")
                        press("Close Studio receiver")
                        print("PASS reduced-motion filter", flush=True)
                    elif attempt == "edit":
                        desktop_checks(folder, state, press, gesture)
                    else:
                        data = json.loads(first.read_text())
                        checks = json.loads((folder / "desktop.json").read_text())
                        check(checks[0]["pid"] != pid and not data["running"], "Expected a fresh idle launch")
                        check(all(data[key] == value for key, value in checks[-1]["actual"].items()),
                              "Preferences or scene did not survive relaunch")
                        selected = gesture("select")
                        check(selected["lastID"] in selected["selection"] and selected["db"] == 0, "Select unity path")
                        for action, db in (("level-centered", -7.7), ("level", -6.3)):
                            edit = gesture(action)
                            check(edit["lastHit"] == "GripView" and abs(edit["db"] - db) < .01, f"{action} grip")
                            check(gesture("undo")["unchanged"], f"{action} did not undo cleanly")
                        print(f"PASS {size} relaunch", flush=True)
                    continue
                if attempt == "relaunch":
                    continue
                for event in ("cancel", "connect", "trace", "select", "level"):
                    gesture(event)
                for title in ("Path filter", "120 Hz"):
                    press(title)
                picture, meta = capture_window_meta(next(w["kCGWindowNumber"] for w in window_list()
                    if w.get("kCGWindowOwnerPID") == pid and w.get("kCGWindowName") == "CenterField Review"),
                    fmt="png", max_width=1850)
                check(picture and meta.get("window_bounds"), "Missing cable filter")
                (folder / "cable-filter.png").write_bytes(picture)
                for title in ("Done", "Channel mapping",
                              "Input 1 to output 2", "Done", "Start audio"):
                    press(title)
                print("Waiting for the test monitor", flush=True)
                wait_for(lambda: any("Stop audio" in label(n) for n in nodes(state()["tree"])),
                         "Review could not start playback. Check device permissions", 50)
                with subprocess.Popen([str(probe), "monitor"], stdout=subprocess.PIPE,
                                      stderr=subprocess.STDOUT, text=True) as reader:
                    line = reader.stdout.readline()
                    check(line.startswith("Reading dedicated") and f"PID={pid}" in line, line)
                    time.sleep(0.56)
                    gesture("audition")
                    data = reader.communicate(timeout=10)[0]
                    check(reader.returncode == 0, data)
                    (folder / "monitor.txt").write_text(line + data)
                print("Checking live hover, held listen, cancellation and release outside", flush=True)
                hover = gesture("pointer-source")
                check(not hover["receiving"] and hover["near"] == "source" and hover["running"], "Hover changed listening")
                before = gesture("pointer-phones")
                check("source(" + before["from"] in before["listening"], "Source audition missed")
                held = gesture("pointer-hold-listen")
                check(held["listening"] == before["listening"], "Option-release must keep the source")
                for command in ("pointer-cancel", "pointer-release-outside", "pointer-drop"):
                    over = gesture("pointer-phones-output")
                    check("output(" + before["to"] in over["listening"], "Temporary output audition missed")
                    check(gesture(command)["listening"] == held["listening"], f"{command} lost previous cue")
                check(not gesture("escape")["receiving"], "Escape must release a held listen")
                for event in ("mute", "up", "down", "mute", "trace", "select"):
                    gesture(event)
                picture, meta = capture_window_meta(state()["window_id"], fmt="png", max_width=3072)
                check(picture and meta.get("window_bounds"), "Missing native capture")
                (folder / "window.png").write_bytes(picture)
                press("Stop audio")
                wait_for(lambda: any("Start audio" in label(n) for n in nodes(state()["tree"])), "Stop failed")
            finally:
                live = running()
                if len(live) == 1 and live[0].processIdentifier() == pid:
                    call_tool("quit_app", dict(name=REVIEW, force=False))
                    wait_for(lambda: not running(), "Could not quit isolated review")
    if not desktop:
        subprocess.run([sys.executable, str(HERE / "verify-review.py"), str(root)], check=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("review_app", type=Path)
    parser.add_argument("--probe", default=HERE.parent / ".build/release/CenterFieldProbe", type=Path)
    parser.add_argument("--desktop", action="store_true", help="Run menu, settings and Help checks with offline audio fixtures")
    args = parser.parse_args()
    run_suite(args.review_app.resolve(), args.probe.resolve(), args.desktop)
