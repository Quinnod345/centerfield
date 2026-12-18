#!/usr/bin/env python3
"""Measure how the desk moves in the isolated review app and capture the frames it drew.

Three fixtures run from one fresh STUDIO_QA bundle: the offline room, the
offline desk and the live desk on the dedicated loopback. Timing comes from the
app's own motion log or from a clock the review steps by hand, so a capture is
a frame the app drew at a known moment. Results land in motion.json.
"""
import json
import os
import plistlib
import re
import runpy
import subprocess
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

FRAME = 1000 / 60
TITLE = "CenterField Review"


def running():
    return list(NSRunningApplication.runningApplicationsWithBundleIdentifier_(REVIEW))


def untouched():
    """Seconds since this Mac last saw a real key or pointer event. The review sends none."""
    found = re.search(r'"HIDIdleTime" = (\d+)', subprocess.run(["ioreg", "-c", "IOHIDSystem"],
                                                                capture_output=True, text=True).stdout)
    return int(found.group(1)) / 1e9 if found else float("inf")


class Review:
    """One launch of the review app on one fixture."""

    def __init__(self, app, root, folder, fixture):
        self.folder = root / folder
        self.folder.mkdir(exist_ok=True)
        check(not any(self.folder.iterdir()), "Use a new review directory.")
        atomic(self.folder / "fixture", fixture)
        atomic(root / "suite", folder)
        check(not running(), "A review is already open.")
        opened = call_tool("launch_app", dict(name=str(app), activate=False))
        self.pid = opened.get("pid")
        check(self.pid and opened.get("bundle_id") == REVIEW, "Cannot open the review app")
        first = self.folder / "launch.json"
        wait_for(lambda: first.exists() and json.loads(first.read_text())["pid"] == self.pid,
                 "No review window. Check the fixture's error.txt", 25)

    def action(self, name, quiet=True):
        report = self.folder / (name + ".json")
        before = report.stat().st_mtime_ns if report.exists() else 0
        atomic(self.folder / "action", name)
        wait_for(lambda: report.exists() and report.stat().st_mtime_ns != before, "Missing event " + name, 25)
        data = json.loads(report.read_text())
        check(data["pid"] == self.pid, "Stale report for " + name)
        if quiet:
            check(not data["running"], "This fixture must stay silent")
        return data

    def quiet(self, seconds, quiet=True):
        """The report after a window in which nothing should draw.

        Somebody using the Mac is a hand, and a hand may move the desk. A window
        that drew something while the Mac was in use is measured again. One that
        drew something with the Mac untouched stands as measured.
        """
        for _ in range(6):
            self.action("motion-reset", quiet=quiet)
            time.sleep(seconds)
            data = self.action("report", quiet=quiet)
            if data["cableFrames"] == 0 or untouched() > seconds + 1:
                return data
            print("  the Mac was in use during a quiet window, measuring again", flush=True)
        return data

    def state(self):
        return call_tool("get_app_state", dict(pid=self.pid, full_tree=True, capture_mode="none", max_nodes=1050))

    def press(self, title):
        s = self.state()
        parts = [n for n in nodes(s["tree"]) if "AXPress" in n.get("actions", []) and n.get("role") != "AXWindow"]
        matches = [n for n in parts if title in (n.get("title"), n.get("description"), n.get("label"))]
        if len(matches) != 1:
            print("Available", [label(n) for n in parts][:70])
            check(False, f"{len(matches)} matches for {title}")
        result = call_tool("perform_secondary_action", dict(action="AXPress", index=matches[0]["index"],
                                                             state_id=s["state_id"], ax_only=True))
        check(result.get("ok"), "Action failed " + title)
        time.sleep(0.35)

    def windows(self):
        return sorted(w.get("kCGWindowName") or "" for w in window_list() if w.get("kCGWindowOwnerPID") == self.pid
                      and w.get("kCGWindowLayer") == 0)

    def capture(self, name):
        choices = [w for w in window_list() if w.get("kCGWindowOwnerPID") == self.pid and w.get("kCGWindowName") == TITLE]
        check(len(choices) == 1, "Missing the desk window")
        image, meta = capture_window_meta(choices[0]["kCGWindowNumber"], fmt="png", max_width=2400)
        check(image and meta.get("window_bounds"), "Capture failed " + name)
        (self.folder / (name + ".png")).write_bytes(image)
        print("  captured", name, flush=True)

    def quit(self):
        live = running()
        if len(live) == 1 and live[0].processIdentifier() == self.pid:
            call_tool("quit_app", dict(name=REVIEW, force=False))
            wait_for(lambda: not running(), "Could not quit isolated review")


def room(app, root, out):
    """The room inside the desk: the morph, the kept draft, the replay, a lost output and Reduce Motion."""
    r = Review(app, root, "small", "acoustic-small")
    try:
        idle = r.quiet(2.0)
        out["idle_frames_engine_stopped_2s"] = idle["cableFrames"]
        check(idle["cableFrames"] == 0 and not idle["cableActive"], "An idle desk drew frames")
        before_windows, before_size = r.windows(), (idle["width"], idle["height"])
        r.capture("desk")

        r.action("room")
        time.sleep(0.7)
        opened = r.action("report")
        morph = opened["roomMorph"]
        out["room_open_ms95"] = morph["ms95"]
        out["room_open_frames"] = morph["frames"]
        out["room_open_overshoot"] = morph["peak"] - 1
        out["room_cable_gap_pt"] = morph["apart"]
        out["room_new_windows"] = len(r.windows()) - len(before_windows)
        out["room_window"] = [opened["width"], opened["height"]]
        check(opened["roomOpen"] and morph["opening"], "The room did not open")
        check(0 < morph["ms95"] <= 350, f"Room took {morph['ms95']:.0f} ms to reach 95%")
        check(morph["apart"] < 0.01, "A room cable left its socket on the way")
        check(r.windows() == before_windows, "Opening the room added a window")
        check(opened["width"] >= 1022 and opened["height"] >= 652, "The window did not make room")
        r.capture("room-open")
        for percent in (15, 40, 70):
            check(r.action(f"room-pin-{percent}")["handled"], "Could not hold the room part open")
            r.capture(f"room-morph-{percent}")
        r.action("room-unpin")

        check(r.action("room-drag")["roomLeft"] == 1, "Swap failed")
        r.action("close-room")
        time.sleep(0.7)
        closed = r.action("report")
        out["room_close_ms95"] = closed["roomMorph"]["ms95"]
        out["window_returned"] = [closed["width"], closed["height"]] == list(before_size)
        check(not closed["roomOpen"] and closed["unchanged"], "Closing the room changed the desk")
        check(out["window_returned"], f"Window stayed at {closed['width']}×{closed['height']}")
        check(r.windows() == before_windows, "Closing the room changed the windows")
        r.action("room")
        time.sleep(0.6)
        kept = r.action("report")
        out["draft_kept_after_close"] = kept["roomLeft"] == 1 and kept["roomDirty"]
        check(out["draft_kept_after_close"], "The unapplied swap did not survive closing the room")
        r.capture("room-kept")
        r.press("Undo")
        check(r.action("report")["roomLeft"] == 0, "The window's Undo did not reach the room")

        learned = r.action("learn-speakers")
        check(learned["handled"] and learned["roomPage"] == "Timing", "No measured arrivals in the fixture")
        r.capture("room-timing")
        r.action("motion-reset")
        r.action("motion-freeze")
        play = r.action("replay")
        check(play["replaying"] and play["replayTake"] == "measured" and play["replayPlaying"], "Replay did not start")
        lands, due = play["replayLandsMS"], play["replayDueMS"]
        out["replay_slow"] = play["replaySlow"]
        out["replay_measured_spread_ms"] = play["replaySpread"]
        out["replay_timing_error_ms"] = max(abs(a - b) for a, b in zip(lands, due))
        check(out["replay_timing_error_ms"] < FRAME, "Replay timing drifted from the measured arrivals")
        span = max(lands)
        lead = play["replayToLastMS"] - span
        r.action(f"motion-step-{lead * 0.55:.0f}")
        r.capture("replay-leaving")
        mid = r.action(f"motion-step-{lead * 0.45 + span * 0.5:.0f}")
        out["replay_measured_midway"] = f"{mid['replayLanded']} of {mid['replayVoices']} landed"
        check(0 < mid["replayLanded"] < mid["replayVoices"], "Measured arrivals did not land one after another")
        r.capture("replay-measured")
        over = r.action(f"motion-step-{span * 0.5 + 5:.0f}")
        check(over["replayLanded"] == over["replayVoices"] and not over["replayLocked"] and over["haptics"] == 0,
              "The measured take must not lock")
        r.capture("replay-measured-landed")
        synced = r.action("motion-step-900")
        check(synced["replayTake"] == "synced" and synced["replayPlaying"], "The synced take did not follow")
        out["replay_synced_spread_ms"] = synced["replaySpread"]
        flight = r.action(f"motion-step-{synced['replayToLastMS'] - 110:.0f}")
        check(flight["replayLanded"] == 0 and flight["replayInFlight"] == flight["replayVoices"] and not flight["replayLocked"],
              "The synced rings should all be on the way together")
        r.capture("replay-synced")
        just = r.action(f"motion-step-{flight['replayToLastMS'] - 1:.0f}")
        check(not just["replayLocked"] and just["haptics"] == 0, "Locked before the last speaker landed")
        locked = r.action("motion-step-2")
        out["replay_lock_within_ms"] = 2
        out["replay_locks"] = locked["replayLocks"]
        out["replay_lock_haptics"] = locked["haptics"]
        check(locked["replayLocked"] and locked["replayLanded"] == locked["replayVoices"], "The room did not lock")
        check(locked["replayLocks"] == 1 and locked["haptics"] == 1, "Expected one lock and one tick")
        r.action("motion-step-90")
        r.capture("replay-locking")
        r.action("motion-step-400")
        r.capture("replay-locked")
        done = r.action("motion-step-600")
        check(not done["replayPlaying"] and done["replayLocked"] and done["haptics"] == 1, "The lock ticked more than once")
        check(not done["wantsFrames"], "A finished replay still asked for frames")
        r.action("replay-end")
        r.action("motion-thaw")
        r.action("close-room")
        time.sleep(0.6)

        r.action("motion-reset")
        r.action("motion-freeze")
        lost = r.action("receiver-changed")
        check(lost["deskOffline"] == 1, "The receiver did not go away")
        r.action("motion-step-120")
        r.capture("output-falling")
        hung = r.action("motion-settle")
        hanging = [c for c in hung["cables"] if c["phase"] == "hanging"]
        out["lost_output_plug_offset_pt"] = [round(hanging[0]["dx"], 2), round(hanging[0]["dy"], 2)] if hanging else None
        out["lost_output_settle_ms"] = 120 + hung["settleMS"]
        check(len(hanging) == 2 and all(c["resting"] and abs(c["dx"] + 18) < 0.01 and abs(c["dy"] - 31) < 0.01 for c in hanging),
              "The plugs should hang below their socket")
        check(hung["unchanged"], "Losing an output changed the saved desk")
        r.capture("output-lost")
        r.action("receiver-back")
        r.action("motion-step-90")
        r.capture("output-returning")
        back = r.action("motion-settle")
        out["reseat_ms"] = 90 + back["seatMS"]
        out["reseat_rest_ms"] = 90 + back["settleMS"]
        check(all(c["phase"] == "seated" and abs(c["dx"]) < 0.01 and abs(c["dy"]) < 0.01 for c in back["cables"]),
              "The plugs did not go back in")
        check(out["reseat_ms"] <= 350, f"Reseat took {out['reseat_ms']:.0f} ms")
        check(back["haptics"] == 0 and back["seats"] == 0, "A returning output ticked the trackpad")
        r.capture("output-back")

        # The same states with Reduce Motion, and no travel on the way.
        r.action("motion-reduced-on")
        r.action("motion-reset")
        still = r.action("receiver-changed")
        check(all(c["resting"] for c in still["cables"]) and not still["wantsFrames"], "Reduce Motion left a cable moving")
        check(sum(c["phase"] == "hanging" and abs(c["dy"] - 31) < 0.01 for c in still["cables"]) == 2,
              "Reduce Motion did not reach the hanging state")
        settle = r.action("motion-settle")
        out["reduced_lost_output_travel_ms"] = settle["settleMS"]
        check(settle["settleMS"] == 0, "Reduce Motion still travelled")
        r.capture("reduced-output-lost")
        home = r.action("receiver-back")
        check(all(c["phase"] == "seated" and c["resting"] for c in home["cables"]), "Reduce Motion did not reseat")
        r.action("motion-thaw")
        r.action("room")
        time.sleep(0.6)
        jump = r.action("report")
        out["reduced_room_frames_between"] = jump["roomMorph"]["frames"]
        check(jump["roomOpen"] and jump["roomMorph"]["frames"] == 0, "Reduce Motion still animated the room")
        r.action("motion-freeze")
        r.action("replay")
        r.action("replay-synced")
        quiet = r.action("motion-step-700")
        check(quiet["replayLocked"] and quiet["replayLanded"] == quiet["replayVoices"], "Reduce Motion did not reach the lock")
        r.capture("reduced-replay-locked")
        r.action("replay-end")
        r.action("motion-thaw")
        r.action("motion-reduced-off")
        r.action("close-room")
    finally:
        r.quit()


def desk(app, root, out):
    """A cable in the hand: the jack that wakes, the seat, a missed drop and the level editor."""
    r = Review(app, root, "large", "desktop-small")
    try:
        r.action("motion-reset")
        first = r.action("report")
        check(first["paths"] == 2 and first["unchanged"], "Unexpected desk fixture")
        near = r.action("pointer-approach")
        out["aim_before_snap"] = near["aim"]
        check(near["dragging"] and near["carrying"] and "output" in near["aim"] and near["target"] == "",
              f"The jack should be awake before it takes the plug, got {near['aim']} / {near['target']!r}")
        r.capture("cable-aimed")
        check(not r.action("pointer-cancel")["dragging"], "Cancel left a cable in the hand")
        time.sleep(0.5)
        gone = r.action("report")
        check(gone["unchanged"] and gone["loose"] == 0 and not gone["carrying"] and gone["haptics"] == 0 and gone["seats"] == 0,
              "A cancelled cable left something behind")

        held = r.action("pointer-seat")
        check(held["target"] == "output" and held["carrying"], "The plug was not offered to the socket")
        r.capture("cable-held")
        r.action("motion-freeze")
        r.action("motion-reset")
        seat = r.action("pointer-drop")
        out["seats"] = seat["seats"]
        out["seat_haptics"] = seat["haptics"]
        check(seat["paths"] == 3 and seat["seats"] == 1 and seat["haptics"] == 1,
              f"One seat, one tick. Got {seat['seats']} and {seat['haptics']}")
        r.action("motion-step-50")
        r.capture("cable-seating")
        r.action("motion-step-70")
        r.capture("cable-twang")
        rest = r.action("motion-settle")
        out["seat_to_rest_ms"] = 120 + rest["settleMS"]
        check(out["seat_to_rest_ms"] <= 450, f"The cable took {out['seat_to_rest_ms']:.0f} ms to stop")
        check(all(c["resting"] for c in rest["cables"]) and rest["cables"][-1]["phase"] == "seated" and not rest["wantsFrames"],
              "A seated cable kept moving")
        check(rest["haptics"] == 1, "The seat ticked again while settling")
        r.capture("cable-seated")
        r.action("motion-thaw")
        time.sleep(1.5)
        after = r.quiet(2.0)
        out["frames_after_settle_2s"] = after["cableFrames"]
        check(after["cableFrames"] == 0, "A settled desk kept drawing")

        r.action("pointer-outside")
        miss = r.action("pointer-drop")
        check(miss["paths"] == 3 and miss["seats"] == 0 and miss["haptics"] == 0, "A missed drop must not tick")
        out["missed_drop_haptics"] = miss["haptics"]

        # This fixture's speakers are offline. A plug dropped there is kept, hangs and claims nothing.
        r.action("pointer-compatible")
        waiting = r.action("pointer-drop")
        time.sleep(1.2)
        waiting = r.action("report")
        out["drop_on_missing_output"] = f"{waiting['seats']} seats, {waiting['haptics']} ticks"
        check(waiting["paths"] == 4 and waiting["seats"] == 0 and waiting["haptics"] == 0,
              "A plug dropped on a missing output must not seat or tick")
        check(sum(c["phase"] == "hanging" and c["resting"] for c in waiting["cables"]) == 2, "The plug should hang and stop")
        r.capture("cable-waiting")
        check("path" not in waiting["selection"], "A dropped cable opened its level editor")
        r.action("undo")
        gone = r.action("undo")
        check(gone["paths"] == 2, "Undo both new cables")
        check("path" not in gone["selection"], "Undo opened another cable's level editor")

        # The same seat on the running clock, let go while the cable still
        # swings. The frozen clock above redraws the desk at every step, so it
        # cannot see a layer that stands still: the hand's cable left on screen
        # beside the seated one, or a ring that does not open.
        r.action("motion-reset")
        r.action("pointer-plug")
        time.sleep(1.0)
        plugged = r.action("report")
        out["plug_seats"] = plugged["seats"]
        check(plugged["paths"] == 3 and plugged["seats"] == 1 and plugged["haptics"] == 1 and not plugged["carrying"],
              f"A quick drop should seat once. Got {plugged['seats']} seats and {plugged['haptics']} ticks")
        check("path" not in plugged["selection"], "A dropped cable opened its level editor")
        out["seat_frames"] = plugged["cableFrames"]
        check(plugged["cableFrames"] >= 8, f"The seat drew only {plugged['cableFrames']} frames")
        out["frames_one_layer_stood_still"] = plugged["cableLag"]
        check(plugged["cableLag"] == 0,
              f"The layer over the nodes missed {plugged['cableLag']} frames the cables drew")

        # Disconnect it. The cable goes, and no other cable's editor opens in its place.
        r.action("tab"), r.action("tab")
        picked = r.action("tab")
        check("path" in picked["selection"], "Could not select the new cable")
        cut = r.action("delete")
        time.sleep(0.9)
        cut = r.action("report")
        check(cut["paths"] == 2 and "path" not in cut["selection"],
              f"A disconnect should leave nothing selected, got {cut['selection']}")
        out["selected_after_disconnect"] = cut["selection"]

        # The level pill opens into its editor from where the pill sat.
        check("path" not in r.action("escape")["selection"], "Undo left a cable selected")
        time.sleep(0.6)
        r.capture("level-pill")
        r.action("motion-reset")
        r.action("select")
        time.sleep(0.5)
        chosen = r.action("report")
        opened = chosen["unfold"]
        check("path" in chosen["selection"] and opened, "The level editor did not open")
        out["unfold_frames_between"] = opened["frames"]
        out["unfold_ms95"] = opened["ms95"]
        out["unfold_starts_at"] = opened["first"]
        check(opened["first"] == 0 and abs(opened["last"] - 1) < 0.005,
              f"The editor did not open from its pill: {opened['first']} to {opened['last']}")
        out["unfold_overshoot"] = opened["peak"] - 1
        check(opened["frames"] >= 4 and 0 < opened["ms95"] <= 350,
              f"The unfold drew {opened['frames']} steps and took {opened['ms95']:.0f} ms")
        for percent in (0, 30, 60):
            check(r.action(f"unfold-pin-{percent}")["handled"], "Could not hold the editor part open")
            r.capture(f"level-unfold-{percent}")
        r.action("unfold-unpin")
        r.capture("level-editor")
        r.action("motion-reset")
        r.action("escape")
        time.sleep(0.5)
        away = r.action("report")
        folded = away["fold"]
        check("path" not in away["selection"] and folded, "The level editor did not close")
        out["fold_frames_between"] = folded["frames"]
        out["fold_ms95"] = folded["ms95"]
        check(folded["first"] == 0 and abs(folded["last"] - 1) < 0.005 and folded["frames"] >= 4 and 0 < folded["ms95"] <= 350,
              f"The fold drew {folded['frames']} steps and took {folded['ms95']:.0f} ms")
        time.sleep(1.0)
        out["frames_after_fold_2s"] = r.quiet(2.0)["cableFrames"]
        check(out["frames_after_fold_2s"] == 0, "A closed editor left the desk drawing")

        # Reduce Motion: the editor is simply there, and simply gone.
        r.action("motion-reduced-on")
        r.action("motion-reset")
        r.action("select")
        time.sleep(0.4)
        plain = r.action("report")
        out["reduced_unfold_steps"] = plain["unfold"].get("frames", 0)
        check("path" in plain["selection"] and not plain["unfold"], "Reduce Motion still unfolded the editor")
        r.capture("reduced-level-editor")
        r.action("escape")
        time.sleep(0.3)
        gone = r.action("report")
        check("path" not in gone["selection"] and not gone["fold"].get("frames"), "Reduce Motion still folded the editor")
        r.action("motion-reduced-off")
    finally:
        r.quit()


def live(app, root, out):
    """Sound moving: frames only while it does, and a new cable's light on its way to the socket."""
    r = Review(app, root, "preview", "small")
    try:
        r.press("Start audio")
        wait_for(lambda: any("Stop audio" in label(n) for n in nodes(r.state()["tree"])),
                 "Review could not start playback. Check device permissions", 50)
        time.sleep(0.8)
        r.action("motion-reset", quiet=False)
        time.sleep(2.0)
        playing = r.action("report", quiet=False)
        cable = playing["cables"][0]
        out["frames_with_sound_2s"] = playing["cableFrames"]
        out["light_crossing_ms"] = cable["transitMS"]
        out["output_delay_ms"] = cable["delayMS"]
        out["draw_median_ms"] = playing["drawMedianMS"]
        out["draw_worst_ms"] = playing["drawWorstMS"]
        check(playing["running"] and cable["level"] > 0, "No signal on the cable")
        check(playing["cableFrames"] > 30, f"Sound moved but only {playing['cableFrames']} frames were drawn")
        check(abs(cable["transitMS"] - max(60, cable["delayMS"])) < 0.5, "Light does not cross in the output's delay")
        r.capture("sound-steady")

        r.action("motion-freeze", quiet=False)
        r.action("motion-reset", quiet=False)
        new = r.action("connect", quiet=False)
        check(new["paths"] == 2 and new["seats"] == 1 and new["haptics"] == 1, "The new cable did not seat once")
        fresh = new["cables"][-1]
        check(fresh["landsInMS"] > 0, "The mixer gave no arrival for the new cable")
        # A dropped cable seats closed, so nothing covers the light on its way.
        check("path" not in new["selection"], "A dropped cable opened its level editor")
        r.action(f"motion-step-{max(1, fresh['landsInMS'] - 110):.0f}", quiet=False)
        r.capture("arrival-1")
        early = r.action("motion-step-55", quiet=False)["cables"][-1]
        check(0 < early["reach"] < 1, f"The light should be part of the way across, got {early['reach']:.2f}")
        out["arrival_reach_midway"] = early["reach"]
        r.capture("arrival-2")
        r.action("motion-step-45", quiet=False)
        r.capture("arrival-3")
        landed = r.action("motion-step-40", quiet=False)["cables"][-1]
        check(landed["reach"] == 1 and landed["landsInMS"] <= 0, "The light did not reach the socket")
        r.capture("arrival-landed")
        r.action("motion-step-400", quiet=False)
        r.capture("arrival-after")
        r.action("motion-thaw", quiet=False)

        check(r.action("undo", quiet=False)["paths"] == 1, "Undo the new cable")

        # The same drop on the running clock, with sound moving. The desk is
        # already drawing here, which is when a layer that stood still kept
        # the hand's cable on screen beside the seated one until the twang ended.
        r.action("motion-reset", quiet=False)
        r.action("connect", quiet=False)
        time.sleep(1.0)
        again = r.action("report", quiet=False)
        check(again["paths"] == 2 and again["seats"] == 1 and again["haptics"] == 1 and not again["carrying"],
              f"A drop with sound running should seat once. Got {again['seats']} seats and {again['haptics']} ticks")
        check("path" not in again["selection"], "A dropped cable opened its level editor")
        out["frames_one_layer_stood_still_with_sound"] = again["cableLag"]
        check(again["cableLag"] == 0, f"The layer over the nodes missed {again['cableLag']} frames with sound running")

        # Silence with the mixer still running: mute the one cable left.
        check(r.action("undo", quiet=False)["paths"] == 1, "Undo the new cable")
        r.action("select", quiet=False)
        check(r.action("mute", quiet=False)["muted"], "Could not mute the cable")
        time.sleep(1.2)
        silent = r.quiet(2.0, quiet=False)
        out["frames_in_silence_2s"] = silent["cableFrames"]
        check(silent["running"] and silent["cableFrames"] == 0, f"Silence drew {silent['cableFrames']} frames")
        r.capture("sound-silent")
        r.action("mute", quiet=False)
        r.press("Stop audio")
        wait_for(lambda: any("Start audio" in label(n) for n in nodes(r.state()["tree"])), "Stop failed")
    finally:
        r.quit()


if __name__ == "__main__":
    app = Path(sys.argv[1]).resolve()
    info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
    check(info["CFBundleIdentifier"] == REVIEW and info.get("CFReviewRoot"), "Need a dedicated STUDIO_QA build.")
    root = Path(info["CFReviewRoot"])
    parts = {"room": room, "desk": desk, "live": live}
    results = json.loads((root / "motion.json").read_text()) if (root / "motion.json").exists() else {}
    for name in sys.argv[2:] or list(parts):
        check(name in parts, "Unexpected part " + name)
        print("Checking", name, flush=True)
        parts[name](app, root, results)
        atomic(root / "motion.json", json.dumps(results, indent=2))
    for key, value in results.items():
        print(f"{key:36} {value}")
