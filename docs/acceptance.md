# CenterField 1.0.0 release checks

Build 10, Apple silicon, macOS 15 or later. The automated suites passed on Personal (macOS 27.2) and Work (macOS 26.5.2). Live tests used synthetic sources on Personal. Work had one stereo output and no dedicated loopback device. Its live capture permissions and physical audio paths remain untested.

## Results

- [x] **69 tests passed on Personal in debug and release.** All 41 previous cases remain byte-for-byte unchanged across five files. The new cases cover the mixer, device changes, graph validation, layout, editing, keyboard controls and persistence. No skips.
- [x] **Two sources and six channels.** The deterministic 750 and 1500 Hz test measured unwanted tones at −218.96 and −227.96 dB relative to the intended tones. Each of six channels carried the expected signal. All 30 unintended channel pairs measured zero against a 0.25 reference. The acceptance limit was −60 dB. The multichannel mix differed from the earlier 5.1 reference by at most 0.00009043 in absolute sample value.
- [x] **Audition isolation.** The reference and audition renders matched bit for bit on all 96,000 program samples. The headphones received the original source, the filtered connection, the output sum and then the initial monitor mix. This check uses the same processing kernel as the live engine.
- [x] **Clock and connection changes.** Matched clocks preserved the input samples exactly across seven callback positions. All 93 six-minute simulations passed at nominal rate and ±250 parts per million, with packet sizes from 128 to 2,048 frames. Separate runs under AddressSanitizer and ThreadSanitizer retired 512 playing ports each without a diagnostic.
- [x] **Independent sources, receiver and monitor.** Three consecutive end-to-end audio runs passed. The 750 Hz app fed a named input. The 1500 Hz app fed an independent BlackHole monitor. Across 18 simultaneous pairs of Core Audio reads, the receiver measured 971,776 program frames and 972,800 monitor frames. The worst unwanted tone measured −201 dB on the program and −174 dB on the monitor. All 36 frequency readings matched 750.000 or 1500.000 Hz at the instrument’s precision. An AVFoundation capture session also selected the named device six times and read 216,000 frames, with worst leakage of −174.64 dB.
- [x] **Live listening and return.** Program amplitude held at 0.01122018 at the reported precision. At the test device’s unchanged −12 dB master setting the monitor measured 0.00199526 normally, 0.00100000 at the source, 0.00050119 after the path, 0.00070795 on the program and 0.00199526 on release. The publisher stayed alive. A continuous second client read two simultaneous named inputs across 72 cue changes. Its 2,315,264 frames yielded 2,409 complete 20 ms windows. The largest level error was 0.00001%, the worst unwanted tone was −198 dB and the largest measured period error was zero frames.
- [x] **Disconnect, recovery and cleanup.** Removing one app silenced only its program. Removing both produced silence. Both reconnected under new process IDs. In each run the probe interrupted one publisher in the single-input case and the second publisher in the two-input case. All six replacements preserved device UIDs. The unaffected publisher retained its process and device IDs. Measurements before and after recovery showed zero late blocks, underruns or overruns. Both default device IDs were unchanged. A final Core Audio inventory showed no CenterField taps or devices and an idle test monitor.
- [x] **Different device rates.** A separate run used the Mac’s idle 96 kHz built-in output only as the clock for two muted relays and kept monitoring on BlackHole. The receiver read both published inputs at 48 kHz. Across 804 complete 20 ms windows and 24 cue changes, maximum level error was 0.24080% against a 1% limit. Worst unwanted tone was −151.22 dB and there were zero late blocks, underruns or overruns.
- [x] **Create and publish in the native window.** A separate run in the isolated app used the 1500 Hz source socket, **New Mac input**, the name “Studio check” and an inline fader adjustment to −7.7 dB. A standalone Swift client discovered that exact UID through AVFoundation and read it through Core Audio. Across 202,240 frames and 210 complete 20 ms windows, the largest level error was 0.241%, left and right were identical and the other tone stayed below −147 dB. At the same time a second reader measured 158,720 monitor frames, verifying all three headphone positions and release. Stopping removed the device. Relaunch restored the name, both paths and their IDs with capture off.
- [x] **Native interaction and persistence.** Both 920×600 and 1280×800 passed. The native test cancelled an invalid route, dropped a new cable 19 points left and 11 points below its socket, traced the destination, selected the cable, dragged its fader to −7.7 dB and selected a 120 Hz high-pass filter and three channel assignments. It moved the headphones across three listening points and released, toggled mute, stepped gain up and down, quit and reopened. Both new processes loaded the exact path IDs and edits, idle with no active cue. The independent monitor captured 159,744 frames at each size. There were no buffer faults. Both window captures were inspected.
- [x] **Installed and running on Work.** The release launched from `/Applications/CenterField.app` on macOS 26.5.2, arm64. All six SHA-256 entries matched the package from Personal. The app and relay both passed strict Developer ID signature checks with hardened runtime. Work ran the same compiled release tests with its own XCTest runner. All 53 core cases and all 16 app cases passed with no skips.
- [x] **Work migration and rollback.** The old release updated a profile timestamp when it quit. Every other setting matched the pre-quit snapshot. Version 1.0 left that final legacy file byte-for-byte intact. The three imported speaker mixes and both profiles matched their original JSON values, including the active speaker settings, 35% dialogue focus and the five saved six-channel sends. The installed window showed a single 0 dB system-to-speakers route. **Scenes → Output mixes** showed Dolby Atmos 2, Stereo and Tmos. The previous 0.3.0 bundle passed verification against all 11 original hashes, and its settings and login files were retained on Work.
- [x] **Login configuration.** The existing per-user agent remained loaded with RunAtLoad and the same application path. Its SHA-256 was unchanged. The agent’s previous invocation exited successfully. The upgrade used a background launch, and the app was left running with recording off. No logout or reboot was performed.

## What the audio numbers mean

The live test uses two distinct temporary playback applications, ordinary Core Audio process discovery and a separate receiver process. The probe links the application’s mixer and launches the exact relay from the signed package. The native interaction check uses the same SwiftUI and AppKit views in an isolated review build, with a dedicated audio device and separate storage. The shipping bundle contains no review controls.

Leakage is the magnitude at the **other test frequency** relative to the intended tone. The measurement floors tiny magnitudes at 10⁻¹². These figures describe the digital routing test only. They do not measure broadband noise or analog equipment. The bit comparison is deterministic. The live checks measure levels, pitch, unwanted tones, continuity and device identity.

The test host already had input permission for the command-line receiver. Microphone access was declined for the disposable review app. Its two-tone playback and monitor checks passed with that access off. The Work install does not grant privacy permissions.


## Reproducing the checks

Run from the package root on Apple silicon with the macOS SDK and Swift 6. The offline tests and the two standalone C++ checks need no audio permissions. Build outputs go under `.build`.

```sh
set -e
swift test
swift test -c release
clang++ -std=c++17 -O3 -I Sources/CenterFieldDSP/include \
  scripts/clock-check.cpp -framework AudioToolbox -framework CoreAudio -o .build/clock-check
.build/clock-check
for checker in address thread
do
  clang++ -std=c++17 -g -O1 -fno-omit-frame-pointer -fsanitize="$checker" \
    -I Sources/CenterFieldDSP/include scripts/port-switch-check.cpp \
    Sources/CenterFieldDSP/Mix.cpp Sources/CenterFieldDSP/Port.cpp \
    -framework AudioToolbox -framework CoreAudio -o ".build/port-$checker"
  ".build/port-$checker"
done
```

The live diagnostic uses a dedicated idle **BlackHole 2ch** at 48 kHz, separate from both default devices. The test process needs prior system audio capture access and the receiving client needs prior input access. It uses temporary generated tones and reads only its own named inputs and the dedicated test output. Keep unrelated apps off that device. The script creates two temporary signed playback apps, exercises removal and reconnection, then runs the two-input test. A failed run returns a nonzero status.

```sh
run="$(mktemp -d)"
scripts/build-app.sh release "$run/CenterField.app"
codesign --verify --deep --strict "$run/CenterField.app"
scripts/verify-live.sh release "$run/CenterField.app"
```

The packaging script defaults to local signing. Set `CODESIGN_IDENTITY` to your Developer ID Application identity to reproduce the hardened build. The optional clock check requires an idle built-in default output. It uses that device only as the clock for the muted relays. The monitor stays on BlackHole.

```sh
.build/release/CenterFieldProbe two-inputs-built-in "$run/CenterField.app/Contents/Helpers/CenterFieldRelay"
```

### Native window checks

Use a local mac-cua environment with Accessibility and window capture available. The harness launches an isolated app in the background with its own ID and fresh files. The release app omits the fixture. The test sends mouse and key events through the native window, uses accessibility actions for controls, and reads the test output in a different process. The runner leaves OS permission decisions alone. A duplex playback device can prompt for microphone access even with its input side disabled.

```sh
swift build -c release --product CenterFieldProbe
review="$(mktemp -d)"
mkdir "$review/results"
CF_REVIEW_ROOT="$review/results" scripts/build-app.sh release "$review/CenterFieldReview.app"
PYTHONPATH="$HOME/code/mac-cua" "$HOME/code/mac-cua/.venv/bin/python" -B \
  scripts/run-review.py "$review/CenterFieldReview.app"
scripts/verify-review.py "$review/results"
```

Each size produces a window capture, event reports, the actual saved layout and 32 independent monitor windows. The verifier checks three consecutive settled readings for every listening position, the final return, channel assignments, gain, mute state, filter, new process identity and idle relaunch. The native screenshots need visual inspection too.

### Scope

The named devices are stereo inputs that exist while the engine runs. The tested apps selected them by device identity. macOS reported that they cannot become the system-wide default. The measurements cover synthetic application playback, a digital monitor and simulated multichannel routing. They do not establish analog performance, microphone capture, physical headphone isolation, or the speaker order of a connected 5.1 receiver. No device defaults changed. The package carries a Developer ID Application signature with hardened runtime. No notarization was requested.
