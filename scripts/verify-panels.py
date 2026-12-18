#!/usr/bin/env python3
"""Exercise the isolated EQ window and the room inside the desk in a non-activating native app."""
import json
import os
import plistlib
import runpy
import sys
import time
from pathlib import Path

os.environ["MAC_CUA_CURSOR"] = "0"
from AppKit import NSRunningApplication
from cua.capture import capture_window_meta
from cua.dispatch import call_tool

common = runpy.run_path(str(Path(__file__).with_name("run-review.py")))
check, wait_for, window_list, nodes, label, atomic, REVIEW = (
    common[key] for key in ("check", "wait_for", "window_list", "nodes", "label", "atomic", "REVIEW"))


def run(app, size):
    info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
    check(info["CFBundleIdentifier"] == REVIEW and info.get("CFReviewRoot"), "Need a dedicated STUDIO_QA build.")
    root = Path(info["CFReviewRoot"])
    folder = root / size
    folder.mkdir(exist_ok=True)
    check(not any(folder.iterdir()), "Use a new review directory.")
    atomic(folder / "fixture", "acoustic-" + size)
    atomic(root / "suite", size)
    running = lambda: list(NSRunningApplication.runningApplicationsWithBundleIdentifier_(REVIEW))
    check(not running(), "A review is already open.")
    opened = call_tool("launch_app", dict(name=str(app), activate=False))
    pid = opened.get("pid")
    check(pid and opened.get("bundle_id") == REVIEW, "Cannot open the review app")
    checks = []

    def action(name):
        report = folder / (name + ".json")
        before = report.stat().st_mtime_ns if report.exists() else 0
        atomic(folder / "action", name)
        wait_for(lambda: report.exists() and report.stat().st_mtime_ns != before, "Missing event " + name, 20)
        data = json.loads(report.read_text())
        check(data["pid"] == pid and not data["running"], "Expected an idle fixture")
        checks.append(dict(action=name, data=data))
        atomic(folder / "steps.json", json.dumps(checks, indent=2))
        return data

    def state():
        return call_tool("get_app_state", dict(pid=pid, full_tree=True, capture_mode="none", max_nodes=1050))

    def press(title):
        s = state()
        parts = [n for n in nodes(s["tree"]) if "AXPress" in n.get("actions", []) and n.get("role") != "AXWindow"]
        matches = [n for n in parts if title in (n.get("title"), n.get("description"), n.get("label"))]
        if len(matches) != 1:
            print("Available", [label(n) for n in parts][:65])
            check(False, f"{len(matches)} matches for {title}")
        result = call_tool("perform_secondary_action", dict(action="AXPress", index=matches[0]["index"],
                                                             state_id=s["state_id"], ax_only=True))
        check(result.get("ok"), "Action failed " + title)
        time.sleep(0.35)

    def enter(title, value):
        s = state()
        fields = [n for n in nodes(s["tree"]) if title in label(n) and n["role"] == "AXTextField"]
        check(len(fields) == 1, f"Expected one field for {title}")
        result = call_tool("set_value", dict(index=fields[0]["index"], state_id=s["state_id"], value=value, ax_only=True))
        check(result.get("ok"), "Could not edit " + title)
        time.sleep(.35)

    def exercise_discovery(name, title):
        def visible():
            return any("Choose Dining room in Sound" in label(n) for n in nodes(state()["tree"]))
        check(not visible(), "Speaker discovery started unsolicited")
        press("Find speakers")
        wait_for(visible, "Missing nearby speaker in the review fixture")
        capture(name, title)
        check(action("report")["airPlayChoices"] == ["Ceiling pair"], "An announcement changed a route")
        press("Stop search")
        wait_for(lambda: not visible(), "Stop search left a stale speaker")

    def help_page(button, topic, image):
        press(button)
        check(action("report")["guide"] == topic, "Wrong help page for " + button)
        capture(image, "CenterField Help")
        check(action("dismiss-panels")["handled"], "Help did not close")

    def capture(name, title="Equalizer"):
        windows = window_list()
        choices = [w for w in windows if w.get("kCGWindowOwnerPID") == pid and w.get("kCGWindowName") == title]
        check(len(choices) == 1, "Missing " + title)
        image, meta = capture_window_meta(choices[0]["kCGWindowNumber"], fmt="png", max_width=1850)
        check(image and meta.get("window_bounds"), "Capture failed " + name)
        (folder / (name + ".png")).write_bytes(image)
        print(name, title, meta["window_bounds"], flush=True)

    try:
        wait_for(lambda: (folder / "launch.json").exists(), "Launch timed out", 20)
        initial_preferences = json.loads((folder / "launch.json").read_text())
        check(initial_preferences["learning"] and not initial_preferences["suggested"],
              "This review bundle already has saved preferences. Build a fresh isolated review app.")
        capture("desk", "CenterField Review")
        check(action("add-output")["handled"], "Add Output shortcut")
        capture("airplay", "CenterField Review")
        exercise_discovery("airplay-nearby", "CenterField Review")
        press("Kitchen")
        check(action("report")["airPlayChoices"] == ["Ceiling pair", "Kitchen"], "Select a second AirPlay output")
        check(action("undo")["airPlayChoices"] == ["Ceiling pair"], "Undo AirPlay selection")
        check(action("equalizer")["handled"], "EQ shortcut")
        action("eq-" + size)
        capture("eq")
        check(action("eq-escape")["eqActive"] == 0, "Cancelled drag persisted")
        changed = action("eq-drag")
        check(changed["eqFrequency"] > 1600 and changed["eqGain"] > 0, "EQ drag had no effect")
        capture("eq-drag")
        check(action("undo")["eqActive"] == 0, "Undo must reverse the entire gesture")
        check(action("eq-q")["eqQ"] > 1.05, "Option-drag did not narrow Q")
        action("undo")
        for name in ("source", "output", "send", "channel", "path"):
            check(action("eq-" + name)["eqKind"].lower() == name, name + " target")
            if name in ("send", "channel"):
                capture("eq-" + name)
        check(action("eq-input")["eqKind"] == "Input channel", "Input channel target")
        capture("eq-input")
        action("eq-path")
        press("Full range")
        check(action("report")["eqActive"] == 3, "Music curve did not apply")
        action("eq-probe")
        capture("eq-preset")
        press("Bypass equalizer")
        check(action("report")["eqBypass"], "Bypass failed")
        press("Bypass equalizer")
        press("Copy EQ")
        action("eq-channel")
        press("Paste EQ")
        check(action("report")["eqActive"] == 3, "Channel paste failed")
        press("Save EQ")
        enter("Curve name", "Quiet evening")
        capture("eq-save")
        press("Save curve")
        saved = action("report")
        check(saved["savedSounds"] == 1 and saved["lastChoices"] == 1, "Saved curve and recent choice")
        press("Reset EQ")
        check(action("report")["eqActive"] == 0, "Reset channel EQ")
        press("Quiet evening")
        check(action("report")["eqActive"] == 3, "Saved curve did not restore")
        press("Show all presets")
        enter("Search curves", "acoustic")
        capture("eq-search")
        press("Acoustic")
        check(action("report")["lastChoices"] == 2, "Search did not learn")
        help_page("Equalizer help", "Edit an EQ curve", "help-eq")
        action("close-eq")
        check(action("settings")["handled"], "Preferences")
        press("Presets")
        capture("settings-presets", "Settings")
        press("Learn from my preset choices")
        press("Start with suggested and saved EQ")
        press("Clear choices")
        pref = action("report")
        check(pref["lastChoices"] == 0 and not pref["learning"] and pref["suggested"] and pref["savedSounds"] == 1,
              "Forgetting choices changed saved curves or settings")
        help_page("Settings help", "Find the right sound", "help-presets")
        print("Verified EQ", size, len(checks), "reports")
        check(action("room")["handled"], "Room keyboard shortcut")
        def room(name):
            data = action(name)
            check(not data["measuring"] and not data["audition"], "Review must stay silent")
            check(not data["roomWarning"], data["roomWarning"])
            return data
        def show(name):
            # The room opens inside the desk window.
            capture(name, "CenterField Review")
        initial = room("room-" + size)
        show("room")
        check(room("room-network-denied")["handled"], "Denied permission fixture")
        show("room-network-denied")
        exercise_discovery("room-nearby", "CenterField Review")
        check(initial["roomLeft"] == 0 and initial["roomApplied"] == 0, "Room must be a draft")
        check(room("room-preview")["handled"], "Missing speaker grip")
        show("room-preview")
        room("room-cancel")
        check(room("room-escape")["roomLeft"] == 0, "Escape committed a swap")
        check(room("room-outside")["roomLeft"] == 0, "Invalid drop changed routing")
        check(room("room-drag")["roomLeft"] == 1, "Swap failed")
        show("room-swap")
        press("Undo")
        check(room("report")["roomLeft"] == 0, "Undo swap")
        press("Redo")
        check(room("report")["roomLeft"] == 1, "Redo swap")
        press("Auto map")
        check(room("report")["roomLeft"] == 0, "Auto map")
        press("Ceiling pair")
        check(room("report")["roomSelected"] == 2, "Include AirPlay pair")
        show("room-offer")
        hovering = room("room-try")
        check(hovering["roomTry"] == "5.1.2" and hovering["roomSize"] == 6 and hovering["roomApplied"] == 0,
              "Layout hover should only preview")
        show("room-try")
        check(room("room-exit")["roomTry"] == "", "Layout comparison did not end on mouse exit")
        press("Try 5.1.2")
        check(room("report")["roomSize"] == 8, "Height layout")
        show("room-height")
        press("Timing")
        check(room("report")["roomPage"] == "Timing", "Timing page")
        show("room-timing")
        press("Auto sync")
        data = room("report")
        check(abs(data["roomDelay"] - 1826.8) < .02 and data["roomApplied"] == 0, "Estimate and isolate preview")
        show("room-synced")
        proof = room("room-proof")
        check(abs(proof["roomMeasured"] - .18) < .001, "Missing verification spread")
        show("room-proof")
        cancelled = room("room-trim-cancel")
        check(cancelled["roomTrim"] == 0 and cancelled["roomEvidence"] == data["roomEvidence"], "Cancelled trim leaked")
        check(cancelled["roomMeasured"] == proof["roomMeasured"], "Cancelled edit lost verification")
        trimmed = room("room-trim")
        check(trimmed["roomTrim"] == 2.5 and trimmed["roomMeasured"] == -1, "Manual trim invalidation")
        press("Measure")
        check(room("report")["roomPage"] == "Measure", "Measurement page")
        show("room-measure")
        press("Layout")
        press("Apply room")
        result = room("report")
        check(result["roomApplied"] == 8 and result["paths"] == 3, "Apply room")
        show("room-applied")
        press("Undo")
        check(room("report")["roomApplied"] == 0, "Undo room")
        press("Redo")
        check(room("report")["roomApplied"] == 8, "Redo room")
        press("Room layout")
        press("7.1.4")
        show("room-immersive")
        press("Room layout")
        press("Everywhere")
        show("room-everywhere")
        check(room("report")["roomSize"] == 4, "Stereo to both devices")
        action("close-room")
        # Closing the room keeps what was not applied. Discarding it is a choice.
        kept = action("room")
        check(kept["roomApplied"] == 8 and kept["roomSize"] == 4 and kept["roomDirty"], "Closing the room lost its draft")
        show("room-kept")
        press("Room options")
        press("Discard draft")
        fresh = room("report")
        check(fresh["roomSize"] == 8 and not fresh["roomDirty"], "Discard draft")
        press("Room source")
        press("All desktop audio")
        check(room("report")["roomSourceCount"] == 3, "System and both application sources")
        press("Apply room")
        applied = room("report")
        check(applied["paths"] == 6 and applied["roomDeskCount"] == 3, "Unexpected all-desktop patch")
        show("room-desktop")
        press("Undo")
        check(room("report")["paths"] == 3, "Restore one-source setup")
        # Help is its own window. The room stays open in the desk behind it.
        help_page("Room help", "Build a listening room", "help-room")
        press("Timing")
        help_page("Room help", "Sync speaker timing", "help-timing")
        press("Measure")
        help_page("Room help", "Measure at your seat", "help-measure")
        check(room("report")["roomOpen"], "Closing Help closed the room")
        check(not room("report")["roomArmed"], "Speaker learning must be opt-in")
        press("Remember speaker positions")
        check(room("report")["roomArmed"], "Speaker memory switch")
        show("room-learn")
        for button_title, name in [("Play sweeps and measure", "room-progress"),
                                   ("Play sweeps to check sync", "room-checking")]:
            press(button_title)
            # STUDIO_QA holds a display frame. action() still requires an idle audio engine.
            preview = action("report")
            check(preview["measuring"] and not preview["audition"] and not preview["roomWarning"],
                  "Expected a silent measurement preview")
            show(name)
            press("Cancel measurement")
            stopped = room("report")
            check(not stopped["measuring"] and not stopped["roomLearned"], "Cancel altered the room")
        learned = room("learn-speakers")
        check(learned["handled"] and learned["roomLearned"] == 7 and learned["roomPage"] == "Timing",
              "Expected both full-range groups, excluding the subwoofer")
        press("Apply room")
        press("Measure")
        show("room-remembered")
        absent = room("mic-away")
        check(absent["roomMic"] == "" and absent["roomMicSaved"] == -1, "An unrelated mic was selected")
        show("room-no-mic")
        restored = room("mic-return")
        check(restored["roomMic"] == "review.mic" and restored["roomMicChannel"] == 1, "Mic must follow its label")
        press("Microphone")
        press("Travel microphone")
        check(room("report")["roomMic"] == "review.travel", "Explicit microphone choice was lost")
        show("room-timing-only")
        press("Use saved microphone")
        original = room("report")
        check(original["roomMic"] == "review.mic" and original["roomMicChannel"] == 1,
              "Saved mic and channel should be restored together")
        show("room-mic-return")
        changed = room("switch-speakers")
        check(changed["roomRecheck"] == 2 and changed["roomPage"] == "Layout" and changed["roomSend"] == 0,
              "An unapproved swap reached the desk")
        show("room-repair")
        preview = room("repair-preview")
        check(preview["roomProposedLeft"] == 1 and preview["roomLeft"] == 0, "Swapped-channel preview")
        show("room-before-after")
        check(room("repair-exit")["roomProposedLeft"] == -1, "Hover stuck after comparison")
        press("Keep current order")
        check(room("report")["roomLeft"] == 0, "Keep current order")
        press("Undo")
        check(room("report")["roomRecheck"] == 2, "Bring correction back for review")
        press("Use new order")
        fixed = room("report")
        check(fixed["roomLeft"] == 1 and fixed["roomSend"] == 0 and fixed["roomRecheck"] == 0,
              "Accepting should change the draft only")
        show("room-fixed")
        press("Apply room")
        check(room("report")["roomSend"] == 1, "Sends did not follow the corrected speaker")
        press("Room options")
        press("Forget speaker patterns")
        check(room("report")["roomLearned"] == 0, "Forget speaker patterns")
        press("Undo")
        check(room("report")["roomLearned"] == 7, "Undo forgetting")
        press("Undo")
        restored = room("report")
        check(restored["roomLeft"] == 0 and restored["roomSend"] == 0, "Undo the speaker repair")
        press("Layout")
        offline = room("receiver-changed")
        check(offline["deskOffline"] == 1 and offline["deskCenter"] == 2, "Leave a changed AVR offline")
        show("room-offline")
        press("Reconnect Living Room AVR")
        press("Use AVR HDMI 2")
        proposed = room("report")
        check(proposed["draftCenter"] == 3 and proposed["deskCenter"] == 2, "Rebind the center by label in the draft")
        show("room-reconnect")
        press("Apply room")
        rebound = room("report")
        check(rebound["deskCenter"] == 3 and rebound["deskWidth"] == 8 and rebound["deskOffline"] == 0,
              "Reattach an AVR with more channels")
        press("Undo")
        check(room("report")["deskOffline"] == 1, "Restore old AVR and controls")
        action("close-room")
        print("Verified room and EQ", size, len(checks), "reports")
    finally:
        live = running()
        if len(live) == 1 and live[0].processIdentifier() == pid:
            call_tool("quit_app", dict(name=REVIEW, force=False))
            wait_for(lambda: not running(), "Could not quit isolated review")


if __name__ == "__main__":
    for size in sys.argv[2:] or ["small", "large"]:
        check(size in ["small", "large"], "Unexpected review size")
        run(Path(sys.argv[1]).resolve(), size)
