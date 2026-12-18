#!/usr/bin/env python3
"""Write down what a screen reader is given on each surface, and fail on a control it cannot name.

VoiceOver builds what it says from the accessibility tree: a name, a value, a
role and a hint. This run opens one fresh STUDIO_QA bundle on the room fixture,
visits the desk, a level editor, the room, its timing page, the replay,
Settings and Help, and writes each surface out in reading order as those
phrases. It reads the tree only. It does not start VoiceOver, so it cannot hear
how a phrase sounds or catch a focus order VoiceOver chooses differently.

    PYTHONPATH="$HOME/code/mac-cua" "$HOME/code/mac-cua/.venv/bin/python" -B \\
        scripts/verify-spoken.py "$review/CenterFieldReview.app"

The transcript is written to spoken.txt in the review root. Read it: a control
with a name can still have a poor one.
"""
import os
import plistlib
import runpy
import sys
import time
from pathlib import Path

os.environ["MAC_CUA_CURSOR"] = "0"
from ApplicationServices import (AXUIElementCopyActionNames, AXUIElementCopyAttributeValue,
                                 AXUIElementCreateApplication, AXUIElementSetMessagingTimeout)

motion = runpy.run_path(str(Path(__file__).with_name("verify-motion.py")))
Review, check, REVIEW = motion["Review"], motion["check"], motion["REVIEW"]

CONTROLS = {"AXButton", "AXSlider", "AXCheckBox", "AXPopUpButton", "AXMenuButton", "AXTextField", "AXRadioButton",
            "AXIncrementor", "AXDisclosureTriangle", "AXLink", "AXComboBox", "AXSwitch", "AXToggle"}
READ = CONTROLS | {"AXStaticText", "AXImage", "AXHeading", "AXValueIndicator", "AXProgressIndicator", "AXGroup"}
# The window's own traffic lights and scroll bars are named by the system.
SYSTEM = {"AXCloseButton", "AXMinimizeButton", "AXZoomButton", "AXFullScreenButton", "AXToolbarButton", "AXIncrementArrow",
          "AXDecrementArrow", "AXIncrementPage", "AXDecrementPage"}


def get(element, name):
    error, value = AXUIElementCopyAttributeValue(element, name, None)
    return value if error == 0 else None


def actions(element):
    error, names = AXUIElementCopyActionNames(element, None)
    return [n for n in (names or []) if n.startswith("AX")] if error == 0 else []


def plain(value):
    if value is None or str(value).startswith("<AX"):
        return ""
    return " ".join(str(value).split())


def walk(element, depth=0, out=None):
    out = [] if out is None else out
    out.append(element)
    if depth < 60 and len(out) < 6000:
        for child in get(element, "AXChildren") or []:
            walk(child, depth + 1, out)
    return out


def surface(pid):
    """Every element a screen reader would stop on, in tree order, as (role, name, value, hint, control)."""
    app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 4.0)
    rows, hidden = [], []
    for window in get(app, "AXWindows") or []:
        rows.append(("AXWindow", plain(get(window, "AXTitle")), "", "", False, False))
        for element in walk(window)[1:]:
            role, subrole = get(element, "AXRole"), get(element, "AXSubrole")
            name = plain(get(element, "AXTitle")) or plain(get(element, "AXDescription"))
            # Anything with a name is read, whatever it is. Without one, only these kinds are.
            if subrole in SYSTEM or role in ("AXScrollBar", "AXWindow") or (role not in READ and not name):
                continue
            if get(element, "AXHidden") is True:
                hidden.append(name or plain(get(element, "AXValue")))
                continue
            value = plain(get(element, "AXValueDescription")) or plain(get(element, "AXValue"))
            if get(element, "AXSelected") is True and role != "AXRow":
                value = (value + ", " if value and value not in ("0", "1") else "") + "selected"
            hint = plain(get(element, "AXHelp"))
            does = actions(element)
            control = role in CONTROLS and any(a in does for a in ("AXPress", "AXIncrement", "AXDecrement", "AXConfirm", "AXPick"))
            if role == "AXGroup" and not name:
                continue
            if role == "AXStaticText" and not (name or value):
                continue
            # A slider that gives a bare number leaves the listener to guess the unit.
            bare = role in ("AXSlider", "AXIncrementor") and not plain(get(element, "AXValueDescription")) \
                and not isinstance(get(element, "AXValue"), str)
            rows.append((role, name, value, hint, control, bare))
    if hidden:
        print("  hidden from the reader:", ", ".join(hidden)[:160], flush=True)
    return rows


def phrase(row):
    role, name, value, hint, _, _ = row
    kind = {"AXButton": "button", "AXSlider": "slider", "AXCheckBox": "checkbox", "AXPopUpButton": "pop-up button",
            "AXMenuButton": "menu button", "AXTextField": "text field", "AXRadioButton": "radio button",
            "AXStaticText": "", "AXImage": "image", "AXHeading": "heading", "AXGroup": "group", "AXWindow": "window",
            "AXLink": "link", "AXSwitch": "switch", "AXToggle": "toggle", "AXIncrementor": "stepper",
            "AXDisclosureTriangle": "disclosure", "AXProgressIndicator": "progress", "AXValueIndicator": "indicator",
            "AXComboBox": "combo box", "AXUnknown": ""}.get(role, role)
    said = [part for part in (name, value if value != name else "", kind) if part]
    return ", ".join(said) + (f"  ({hint})" if hint else "")


def run(app):
    info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
    check(info["CFBundleIdentifier"] == REVIEW and info.get("CFReviewRoot"), "Need a dedicated STUDIO_QA build.")
    root = Path(info["CFReviewRoot"])
    r = Review(app, root, "large", "acoustic-large")
    transcript, unnamed, bare, pictures, total = [], [], [], [], 0

    def visit(title):
        nonlocal total
        time.sleep(0.9)
        rows = surface(r.pid)
        transcript.append(f"\n== {title} ==")
        seen = {}
        for row in rows:
            transcript.append("  " + (phrase(row) or f"[{row[0]} with nothing to say]"))
            role, name, value, _, control, is_bare = row
            total += 1
            if control and not name:
                unnamed.append(f"{title}: {role} {value!r}")
            if is_bare:
                bare.append(f"{title}: {name or role} says {value!r}")
            if role == "AXImage" and not name:
                pictures.append(f"{title}: an image with no description")
            if control:
                seen.setdefault((role, name, value), 0)
                seen[(role, name, value)] += 1
        same = [f"{count} × {phrase((k[0], k[1], k[2], '', True, False))}" for k, count in seen.items() if count > 1]
        if same:
            transcript.append("  -- said the same way more than once: " + "; ".join(same))
        print(f"{title}: {len(rows)} phrases", flush=True)
        return rows

    try:
        desk = visit("The desk as it opens, nothing chosen")
        check(not any(row[1] == "Path level" for row in desk), "A level editor was open at launch")
        check("path" in r.action("tab")["selection"], "Tab did not choose a cable")
        editor = visit("A level editor, after Tab chooses the first cable")
        check(any(row[1] == "Path level" for row in editor), "Tab did not open the level editor")
        r.action("escape")
        r.action("room")
        visit("The Listening Room")
        check(r.action("learn-speakers")["handled"], "No measured arrivals in the fixture")
        visit("The room's Timing page, with measured arrivals")
        r.action("motion-freeze")
        check(r.action("replay")["replaying"], "The replay did not start")
        visit("The replay, Original take")
        check(r.action("replay-synced")["replayTake"] == "synced", "No synced take")
        # Step the held clock past the last landing, so the lock is on screen.
        r.action("motion-step-4000")
        visit("The replay, With delay take, after the last speaker lands")
        r.action("replay-end")
        r.action("motion-thaw")
        r.action("close-room")
        r.action("settings")
        visit("Settings")
        r.action("dismiss-panels")
        r.action("help")
        visit("Help")
        r.action("dismiss-panels")
    finally:
        r.quit()
    summary = [f"{total} phrases on 8 surfaces",
               f"{len(unnamed)} controls with no name", *("  " + line for line in unnamed),
               f"{len(bare)} sliders that say a bare number", *("  " + line for line in bare),
               f"{len(pictures)} images with no description", *("  " + line for line in pictures)]
    (root / "spoken.txt").write_text("\n".join(summary + transcript) + "\n")
    print("\n".join(summary))
    check(not unnamed, "A screen reader cannot name every control")
    print("PASS spoken ·", root / "spoken.txt")


if __name__ == "__main__":
    check(len(sys.argv) == 2, "Usage: verify-spoken.py <CenterFieldReview.app>")
    run(Path(sys.argv[1]).resolve())
