# CenterField 1.1.0 desktop release

Keep the desk layout and the audio engine intact. Use the desk’s materials for every in-window control and use macOS for the application menus, window furniture, file picker, text editing and contextual menus.

- [x] Review the installed desk, Output mix, Sends, Add source, Scenes and all control call sites. Record the original source and Work settings before editing.
- [x] Replace unstyled in-window controls, including the output tabs, Presets, From and To selectors, switches, search and name fields, and action lists. Check feedback, keyboard use, VoiceOver labels and reduced motion.
- [x] Add application commands, status item tools, Settings, preferences and About. Preserve native editing and window shortcuts.
- [x] Add offline, searchable documentation, a shortcut reference and contextual help while editing.
- [x] Tune each send, cable and center high-pass filter directly on its curve. Verify frequency accuracy, isolation, quick adjustments, keyboard control, undo and the expansion at both sizes.
- [x] Map the [pointer interactions](interaction.md) to the decision each one supports.
- [x] Check hover, selection, compatible and blocked drops, Escape, Shift, long drags and Undo in native windows. Confirm that hovering does not change the mix or audition.
- [x] Run existing and new tests. Check the actual Mac windows at the minimum and large desk sizes. Verify shortcuts, effects, re-opening and audio routing.
- [x] Verify the signed release on Work, including the existing desk, output mixes, profiles and login behavior.

## What changed

The desk keeps its original layout. The in-window tabs, preset controls, switches, popovers, fields, dials, faders and mapping grid share the same visual treatment. The Mac still handles window chrome, menus, contextual actions, file selection and native text editing. The [interaction guide](interaction.md) explains the purpose of each hover and drag.

Use **⌘,** for Settings, **⇧⌘/** for CenterField Help and **⌘/** for shortcuts. Help includes 24 searchable offline articles, contextual links from editors and a practice filter that operates on a local example. The status item exposes playback, mute, listening, scenes and the current output. About includes the installed build, license and a copy action.

## Measured on 16 December 2026

All 100 tests passed on Personal in debug and release and on Work in release. The 53 core tests and 47 app tests include the original 69 cases. File comparisons confirmed that the mixing engine, DSP, audio rack, relay and original tests are unchanged.

| Check | Result |
| --- | --- |
| Desktop at 920 × 600 and 1280 × 800 | 118 and 120 state checks passed, plus both relaunches and a separate reduced-motion run |
| Fader pickup | Dragging to the same position from the thumb center and its edge produced −7.7 and −6.3 dB. Undo restored unity in both cases at both sizes |
| Visual filter | The largest difference from the processing kernel at 132 points was 0.0127 dB. A 200 Hz hover left the edited send at 72 Hz and the neighboring send at 100 Hz |
| Headphone monitor | An independent process read 162,304 and 164,352 frames. Both sizes passed the source, processed cable, output and return checks with zero monitor underruns or overruns |
| Program isolation | All 96,000 program samples matched the reference bit for bit during headphone changes. All 30 unintended pairs in the six-channel render measured zero |
| App routing | Three consecutive runs passed with separate 750 and 1500 Hz apps, source removal and reconnection, and a forced relay exit. The independent readers measured 1,121,792 program frames, 1,118,208 monitor frames and 216,000 AVFoundation frames |
| Two named inputs | 2,311,680 frames across 2,406 measurement windows and 72 cue changes. Worst unwanted tone was −198 dB relative to the desired signal. Both clients passed before and after relay replacement |

The live checks used the signed app’s relay on Personal and an idle digital loopback. The final runs reported zero late mixer blocks, underruns or overruns at every checkpoint. Both default device IDs stayed the same. No temporary CenterField input or tap remained.

Earlier runs lost a synthetic source, including once after relay recovery. A separate test reproduced a stall in the diagnostic tone writer. After two interruptions, the writer queued 1,280 frames when the playback port required 1,281. The [writer](../Sources/CenterFieldProbe/main.swift) now sizes its lead from the device callback and resets its estimate on starvation. It reported four refills across the final three runs. The audio acceptance limits stayed fixed. The diagnostic executable is separate from the app.

The first native playback run timed out while macOS was waiting for access to the duplex test device. The same review build subsequently reported authorization and passed. A future review build can prompt again. Physical microphone capture, headphone isolation, a connected 5.1 receiver and an actual login cycle remain unmeasured.

## Work installation

The app and relay passed strict signature checks with Developer ID and hardened runtime. All eight installed files matched the packaged release. The running app reported version 1.1.0, build 11, at `/Applications/CenterField.app`. Its saved desk opened idle. The desktop capture showed the existing system-audio route to the MacBook Pro speakers and the saved 35% dialogue focus. The installed menu bar exposed Mix, Connection, Output, Listen, Settings, About, Help and Keyboard Shortcuts. The status item reported “CenterField · Audio stopped.” Personal’s installed app was left in place.

The two configuration files, preferences and login item were byte-identical before and after launch. The three older scenes are still available as speaker mixes, alongside both device profiles. The existing launch agent stayed loaded with the same application path and RunAtLoad setting. The previous app and local settings were verified separately on Work. The project status page points to their location. This was a local installation. No package was submitted for notarization.

## Native checks

The review target uses separate preferences, separate files, simulated devices for the desktop checks and a distinct bundle ID. The test runner sends events to its own AppKit windows and tracking views. It also invokes controls through macOS Accessibility and dispatches menu commands and key equivalents. It does not move the system pointer, change the display or change the Mac’s accessibility preferences.

- The desktop fixture checks pointer dwell and exit, tracing without a selection change, invalid and duplicate connections, Quick Add cancellation, interrupted adjustments, keyboard alternatives, undo history, settings persistence, menu actions, help navigation and saved scenes.
- The filter test changes one channel send by ID and checks the other send throughout. It covers coarse and fine dragging, comparing a dashed curve before committing, cancellation, Undo and Redo, bypass, precise typing and restoring the send list. The separate motion fixture takes the reduced-motion path.
- The audio fixture uses only a dedicated idle BlackHole 2ch device. An independent client measures the levels at each headphone position and on release. The mixer also checks an Option-held cue, a temporary override, cancellation and a release outside the window.
- Automated accessibility checks cover labels, actions and editable fields. They do not substitute for a manual VoiceOver session.

## Reproduce

From the repository root, run the unit tests and the desktop checks on a Mac with the local mac-cua package. The review-only code is compiled under `STUDIO_QA`. Use a new review directory for each suite.

```sh
swift test
swift test -c release
root="$(mktemp -d)"
mkdir "$root/results"
CF_REVIEW_ROOT="$root/results" scripts/build-app.sh release "$root/CenterFieldReview.app"
PYTHONPATH="$HOME/code/mac-cua" "$HOME/code/mac-cua/.venv/bin/python" -B \
    scripts/run-review.py "$root/CenterFieldReview.app" --desktop
```

For playback and live recovery checks, see the [audio procedure and prerequisites](acceptance.md#reproducing-the-checks). The regular review run omits `--desktop` and uses the dedicated device. It must run separately from other audio tests.
