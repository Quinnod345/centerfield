# Motion and arrival checks

CenterField 1.3.2, build 16, measured on Personal (Apple silicon, macOS 27.2) on 18 December 2026.

This release makes the desk answer the hand and the sound. A new cable's sound arrives with its light, a cable has weight, a lost output keeps its place, the Listening Room opens inside the desk window and a measured room can be replayed until it locks. The [interaction guide](interaction.md#what-moves-and-why) states the rules. This page records how each one was measured.

The 28 pass conditions were fixed before the work began. A condition passes only on a number measured in the engine or the running app, or on a frame the app itself drew.

1.3.1 fixed [four faults found in use](#four-faults-found-in-use) on the day 1.3.0 was installed. 1.3.2 [opens the desk with nothing chosen](#what-132-changes), explains the replay in Help, names every control for a screen reader and is notarized. It is also the first build played through [real speakers](#real-speakers). Every condition was run again on 1.3.2 and the table holds those figures.

## Results

| # | Condition | Result |
| --- | --- | --- |
| | **Sound arrives** | |
| 1 | A new cable is silent for its hold, then ramps with no click | Through the loopback, everything but the cable already playing sat 150.7 dB below the new tone during the hold. The fade followed its curve to within −95.4 dB |
| 2 | Sound lands within one frame (16.7 ms) of the light for wired, Bluetooth and AirPlay delays | 0.000 ms apart at 9, 170 and 2,000 ms of output delay in the engine tests. Live, three connections on the wired loopback landed −1.03, −1.36 and +0.58 ms from the prediction, and six heard through the Mac's own speakers and microphone landed within 2.8 ms. Two AirPlay speakers were then timed with that microphone from another room, which cannot resolve one frame: see [Real speakers](#real-speakers). No Bluetooth output would connect, so that delay is simulated only |
| 3 | Other cables' audio is bit-identical while one is added | Bit-identical in the engine test. Live, the steady 750 Hz cable showed nothing above −150.7 dB while the second was added three times, with no underruns or overruns |
| 4 | Live loopback matches the prediction | Worst error 1.36 ms across three arrivals |
| | **A desk with weight** | |
| 5 | A cable settles in 450 ms or less and then stops completely | At rest 336.7 ms after seating, then 0 frames drawn in 2 s |
| 6 | The pluck grows with signal level and stays bounded | The twang grows at each of 11 levels, from 2.4 pt on a quiet cable to 5.9 pt at full level. The hardest release reaches 6.7 pt |
| 7 | The jack you aim at wakes at least 80 ms early, never two at once | Shortest lead 83 ms across three outputs, four hand speeds and three paths. In the app the aimed socket was awake before the plug snapped |
| 8 | Every existing pointer test passes untouched | Of the 185 earlier tests, 182 pass unchanged. Three assumed the desk opened with a cable chosen and now choose one first. The desktop suite passed 119 and 121 state checks, both relaunches and the reduced-motion run. It follows two changed rules: a dropped cable seats closed and Undo chooses nothing (1.3.1), and the desk opens with nothing chosen (1.3.2), so it checks that and picks a cable with Tab before it drags the fader. The unmodified live suite passed at both sizes |
| 9 | Light crosses each cable in that output's delay | Crossing equals the delay from 60 ms up, tested to 2 s. A faster output crosses in 60 ms, the shortest the eye can follow: the 37.4 ms loopback path drew a 60 ms crossing |
| 10 | Silence draws 0 frames | 0 frames in 2 s with the engine stopped, after a seat, after the editor folds and while running with the only cable muted. 336 frames in 2 s with sound |
| | **It keeps your place** | |
| 11 | A lost output's plug hangs below its socket | The plug came to rest at the offset [DeskMotion](../Sources/CenterField/DeskMotion.swift) names, 787 ms after the output went |
| 12 | The plug reseats in 350 ms or less on return | 206.7 ms |
| 13 | An unapplied room draft survives closing the room | Kept in the motion run and in both panel runs, which then discard it from Room options |
| | **The room locks** | |
| 14 | Replay timing matches the measured arrivals within one frame | Under a billionth of a millisecond across a 1.75 ms measured spread, slowed 200× |
| 15 | In sync lands within one frame | 0.017 ms of spread with the delays. Not locked 1 ms before the last landing, locked 1 ms after it, with one lock ring and one trackpad tick |
| 16 | Tick audio within 1 ms of schedule | 0.000 ms through the loopback in both takes, in an aligned room and one left a millisecond out. The first tick was at most 0.03 ms from where the rings start |
| | **One place** | |
| 17 | The room opens in the desk window | 0 new windows |
| 18 | The morph reaches 95% in 350 ms or less with the cable attached throughout | 284.3 ms opening and 287.4 ms closing, with 0 pt between cable and socket in every frame |
| 19 | Every existing room test passes in the new home | 99 room and EQ state reports at each size, and every earlier room test |
| 20 | The window grows to fit, then returns | 920 × 600 grew to 1,022 × 652 and returned |
| | **Supports** | |
| 21 | One named spring set | 16 scattered animation values before, 0 after. A test fails if one returns |
| 22 | The level pill unfolds into its editor from the pill's own rectangle | Starts exactly on the pill, 32 in-between frames, 95% in 207.2 ms, 0.24% overshoot. Folds back in 198.1 ms |
| 23 | Exactly one haptic per seat, none without a visible seat | 1 seat, 1 tick, on the stepped clock and again for a quick drop on the running clock. A missed drop and a drop on a missing output: 0 |
| 24 | Reduce Motion reaches the same states with 0 pt of travel | 0 ms of travel for a lost output, 0 in-between frames for the room and the editor |
| | **End to end** | |
| 25 | Build with 0 errors | Debug and release |
| 26 | Every test passes, with at least 30 new ones | 240 passed in debug and in release with no failures or skips. 55 are new: 7 for the 1.3.1 fixes and 1 for the 1.3.2 launch rule |
| 27 | Frames of all five moments captured from the real app | 38 frames from one fresh review bundle. For 1.3.1 the 12 that the fixes touch were inspected again, with contact sheets drawn from 390 frames captured on the running clock: a quick drop, a filter switched off and on, and one drop beside a System audio source replayed before and after its fix |
| 28 | The release bundle builds, verifies and launches | Developer ID signature with hardened runtime passed strict verification, and Apple's notary service accepted the bundle. It launched idle, opened the room in its one window and quit |

## What 1.3.2 changes

**The desk opens with nothing chosen.** 1.3.1 stopped a level editor opening after a drop or a disconnect, but the app still opened with the first cable's editor showing, and recalling a scene chose a cable too. Both now leave nothing chosen. With nothing chosen, Tab chooses the first cable and the arrow keys and Delete do nothing. `testTheDeskOpensWithNothingChosen` holds the rule, and the desktop suite and the spoken check both fail if an editor is open at launch.

**Help explains the replay.** “Watch the replay” in Help says how to open it, what the rings and the two takes show, and how to read the number at the top. The room's Help button opens it while a replay is showing, and the Help menu lists it.

**A screen reader is given every control by name.** See [What a screen reader is told](#what-a-screen-reader-is-told).

**The release is notarized.** See [Notarization](#notarization).

## Real speakers

Until 1.3.2 every arrival was measured on a digital loopback. These runs play through speakers and time the sound with the MacBook Pro's own microphone.

`CenterFieldProbe heard <output>` keeps one tone playing, adds a second several times and finds the moment the second tone rises at the microphone. It compares that with the mixer's prediction, after taking off the delay the microphone reports for itself. The rise is found by fitting a step to the tone's power in a window, and the fit is calibrated against the mixer's own fade. `CenterFieldProbe seat <output>` measures a room with sweeps, applies the delays, then plays the replay's ticks and listens for them.

| Speaker | What was measured | Result |
| --- | --- | --- |
| The Mac's own speakers, with the microphone beside them | 6 arrivals. The speakers reported 22.1 ms | Between 1.3 ms before the prediction and 2.8 ms after it. Middle 0.1 ms early |
| HomePod over AirPlay, in another room | 32 arrivals in three runs. The HomePod reported a delay of 312.7 ms, and 397.7 ms after the stall described here | 31 arrivals landed 52.2 to 74.1 ms after the prediction, and those in each run held within 14.1 ms of each other. The middle of each run was 63.9, 65.5 and 62.1 ms. One arrival landed 145.9 ms late with 50 overruns counted, when macOS buffered the stream again after a network stall and the HomePod's reported delay changed. The app follows that change while it runs. The probe reads the delay once |
| Apple TV over AirPlay, in another room | 6 arrivals. It reported 2,011.6 ms | Between 46.3 ms before the prediction and 9.7 ms after it. Middle 14.8 ms early |
| The Mac's own two speakers, as a room | Sweeps, the delays, then the replay's ticks slowed 1,000× | Left arrived at 117.33 ms and right at 117.79 ms, 0.46 ms apart. With the delays, 0.02 ms apart. In the measured take two ticks were heard 459.10 ms apart where the picture shows 458.33. In the synced take one tick was heard. The first tick was 1.23 and 2.12 ms from where the rings start |
| The Mac's speakers and the HomePod, as one room | Sweeps | Refused. “The two sweeps didn’t agree.” The microphone is not in the room with the HomePod, so the app declined to guess. [1.3.3 measures this room](airplay-checks.md#measuring-the-homepod) by sweeping a faint speaker again |
| Bluetooth | Ten paired speakers and headphones were asked to connect | None answered. Nothing was measured |

**What the AirPlay figures can and cannot say.** The 9, 170 and 2,000 ms cases in the table above prove the mixer lands sound within a frame of the light when the output's reported delay is true. These runs ask whether a real speaker's report is true. For the Mac's own speakers it is, to within 3 ms, which is also what the method resolves with the microphone beside the speaker. Both AirPlay speakers were in another room, so each figure includes the sound's travel to the microphone and the time a tone takes to stand up out of the room's noise, which was 11 to 14 dB below it. The HomePod figures are therefore an upper bound: the sound was no more than 74 ms behind its light, and how much of that is the house is not known. The Apple TV's spread of 56 ms is wider than one frame. Neither result shows one-frame accuracy on AirPlay, and neither rules it out. A measurement with the microphone beside the speaker would settle it.

**AirPlay would not connect from the 6 GHz band.** On this network the Mac joins Wi-Fi on 6 GHz. From there the receivers were listed but never answered, and every connection gave up after 30 seconds, in Control Center as well as in CenterField. With **Wi-Fi 6E mode** switched off for the network the Mac joined on 5 GHz and both connected at once. The README's [AirPlay section](../README.md#use-an-airplay-output) carries the note. The setting was returned to Automatic after these runs and has since been turned off for good on this network.

The runs played tones, sweeps and ticks in the house: up to 85% volume on the HomePod, 90% on the Apple TV and 75% on the Mac. The system output and its volume were put back afterwards.

## What a screen reader is told

[verify-spoken.py](../scripts/verify-spoken.py) opens one fresh review bundle and writes out, in reading order, the name, value, role and hint that the accessibility tree gives for each element on eight surfaces: the desk as it opens, a level editor, the room, its timing page, both replay takes, Settings and Help. It fails on a control with no name.

The final run read 464 phrases. It found no control without a name, no slider that says a bare number and no image without a description.

Reading the first transcript by hand found five faults, all fixed in 1.3.2:

- The EQ button on a source read as the source itself. It now reads “Equalizer for Music, 0 active bands”.
- The replay's spread repeated its hint two or three times. It now reads once, as “In sync, 0.02 milliseconds between the first and last speaker, slowed 200 times”.
- Path level and Center send said a bare number. They now say decibels and percent.
- The three numbers on the timeline's scale read as stray text. They are now one element, “Arrival scale”, with its range.
- The lock was silent. The app now announces “In sync” when the rings lock.

This run reads the tree. It does not start VoiceOver, so it cannot hear how a phrase sounds or catch a reading order VoiceOver chooses differently.

## Notarization

[notarize.sh](../scripts/notarize.sh) sends a Developer ID build to Apple's notary service through the developer account signed in to Xcode, waits for the answer and staples the ticket. It reads no password or key.

Apple accepted 1.3.2 (16). The stapled bundle validates, Gatekeeper reports “Notarized Developer ID”, and the app and its relay pass strict signature checks with the hardened runtime. Xcode signs the bundle again on the way. The identity, the app's one entitlement and the relay's identifier are unchanged, and with the signatures removed both executables are byte-identical to the build the suites ran on. The notarized bundle then launched idle in an empty home with nothing chosen, opened the room in its one window and quit, and the two-application recovery test passed with its relay.

## Two faults the live checks found

**Sound landed 26.6 ms late.** The first live arrival missed its prediction by more than a frame. The prediction used the delay the device reports and left out the audio the mixer holds ahead of each output. An output's delay is now the device's figure plus that buffer, and in a room the shared room buffer instead. The mixer and the arrival model read the size from one function in [CenterFieldDSP.h](../Sources/CenterFieldDSP/include/CenterFieldDSP.h). On the loopback the path measures 37.4 ms plain and 42.7 ms in a room.

**The level editor never animated.** Its geometry tests passed, but the running app drew the editor in one step. SwiftUI does not hand a transition's progress to the view inside it, so the shell never received the in-between values. The editor now drives its own progress, and the motion run counts the frames it draws.

## Four faults found in use

Quinn found these in the installed 1.3.0 on the day it shipped. 1.3.1 fixed them.

**A filter flashed when it was switched off or on.** The plot animated the cutoff as a number, from its value down to zero. The spring carried it past zero, so the curve slid into the left wall, the plot went blank with no outline, lit up as a solid block for a few frames and then settled. A switch now leaves the cutoff where it is and animates how much of the cut applies, so the curve lifts to flat where it stands. [FilterSwitchTests](../Tests/CenterFieldTests/FilterSwitchTests.swift) draw every frame of the switch both ways and fail on a frame brighter than the filter switched on, a step backwards or a jump. The old drawing fails them 139 times.

**A dropped cable stayed in the hand's place beside the seated one.** Whenever the desk was already drawing, the held cable stayed on screen until the new cable came to rest, about a third of a second, and the ring at the socket appeared without opening. The hand's cable, the ring and the arrival glow belong to a layer drawn over the nodes. SwiftUI kept that layer's last picture because nothing it had been given had changed, and drew it again only when the desk started or stopped drawing. Both cable layers now draw from the frame time and a change counter in [CableStage](../Sources/CenterField/CableStage.swift), and seating a cable tells the upper layer to draw in the same pass.

**A level editor opened by itself.** Dropping a cable opened that cable's editor, and disconnecting a cable opened another cable's. A new cable now seats closed, and when the chosen cable goes, nothing is chosen. The [interaction guide](interaction.md#what-moves-and-why) states the rule.

**Two lines of text crossed.** After a drop, “Release to monitor” faded out through the output's own description fading in. On a System audio source beside an app that had just been given a cable of its own, “All apps” faded through “Other apps” in the same place. The line under a source's name and the line under an output's name now change in one frame.

The first motion run could not see the second fault. It seated the cable on a clock stepped by hand, and every step redraws the whole desk. The run now also drops a cable on the running clock, once on the silent desk while the cable still swings and once with sound moving. It counts the frames the cables drew while the layer over them had stood still for two frames or more. The two layers run on display timelines of their own and can be one frame apart, so a single frame is not counted.

| Check | 1.3.1 and later | The 1.3.0 drawing, same run |
| --- | --- | --- |
| Frames the upper layer stood still, quick drop on a silent desk | 0 | 378 |
| Frames the upper layer stood still, drop with sound moving | 0 | 1,001 |
| Chosen after a drop, a disconnect and Undo | Nothing | The new cable, then another cable |
| Filter switch, frames that flash or step back | 0 | 139 failures |
| Frames that show two wordings of the System audio line, same drop replayed | 0 | 11 |

The figure of 1,001 was counted from the first frame the layer missed, before the one-frame allowance was added.

The System audio line was counted by replaying one drop on a desk with a System audio source and an app, capturing the window at about 60 frames a second and comparing the line in each frame with its first and its last wording. The motion run does not repeat this count.

## A change to an earlier check

`CenterFieldProbe room` read a speaker delay by the moment each channel crossed a fixed level. A new connection now fades in, so the quieter channel crossed that level later and the probe read 556 samples where 600 were set. It now reads the half-way point of each fade and reports 600. The limits are unchanged. The rest of that probe, the offline engine checks in `scripts/verify-room.sh` and the two-application recovery test in `scripts/verify-live.sh` pass as before, the last with the relay from the signed 1.3.2 bundle.

`scripts/verify-panels.py` follows the room into the desk window. It captures the desk window, expects a reopened room to keep its draft, discards that draft from Room options and expects Help to leave the room open.

## How the motion run measures

[verify-motion.py](../scripts/verify-motion.py) drives one fresh review bundle through three fixtures: the offline room, the offline desk and the live desk on the loopback. Timing comes from the app's own motion log or from a clock the review steps by hand, so each capture is a frame the app drew at a known moment. It sends events to the app's own views and never moves the system pointer.

A seat is measured twice: once on the stepped clock for its timing and frames, and once on the running clock for what the stepped clock redraws away. The app counts the frames the cables drew while the layer over them had stood still for two frames or more, and the run fails on any.

A window that should draw nothing is measured again only if it drew something while somebody was really using the Mac, since a hand is allowed to move the desk. A frame drawn with the Mac untouched stands. The Mac was in use during these runs. On 1.3.0, one motion run drew a single stray frame in such a window, and one run of the live review suite failed a hover check after the review window became active part-way through. Neither repeated: the same window measured 0 frames 14 times in a row, and both suites passed on the next fresh bundle.

Two suites failed their first 1.3.1 run for reasons outside the app. The desktop suite still expected Undo to choose a cable. The live review read silence from the loopback because the installed 1.3.0 was running a System audio source, which also sent the test tones to the speakers. Both passed once the script followed the new rule and the installed app had been quit.

`CenterFieldProbe arrival` keeps one cable playing, adds a second three times and times each onset against the mixer's prediction using the capture's own host timestamps. `CenterFieldProbe ticks` plays the replay through the real speaker delay lines and compares each tick with its schedule and with the picture.

## Not measured here

- Bluetooth arrival, beyond the simulated delay. No paired Bluetooth speaker or headphones would connect.
- AirPlay arrival to one frame. Both receivers are in another room from the Mac's microphone.
- A room of more than one device, measured with the microphone in the room.
- How the trackpad tick feels. The runs count ticks and tie each to a visible seat or lock.
- VoiceOver's own speech and reading order. The spoken check reads what VoiceOver is given.

Each fresh review bundle raised the macOS microphone prompt when its loopback fixture started audio. The prompt was declined every time, as in the [1.0 record](acceptance.md), and playback then started normally. Nothing was granted.

## Personal installation

1.3.2 (16), notarized, was installed on 18 December 2026 in place of 1.3.1 (15). Build 15 had been quit with its audio stopped before the speaker runs, and its files matched the kept 1.3.1 bundle, so nothing was lost with it. All nine installed files match the notarized bundle. Gatekeeper reports “Notarized Developer ID”, the stapled ticket validates and the strict signature check passes. The app opened in the background from `/Applications/CenterField.app` with the saved desk, nothing chosen and audio stopped, and was left running that way.

`configuration.json` and `studio.json` were byte-identical before the quit, after it and after the first launch of 1.3.2.

The 1.3.1, 1.3.0 and 0.3.0 bundles are kept at `.build/dist/<version>/CenterField.app` for rollback, and the notarized 1.3.2 at `.build/dist/1.3.2-notarized/CenterField.app`. Read [Recovery](configuration.md#recovery) before going back.

## Reproduce

Run from the package root with the local mac-cua environment. Use a new review directory for each suite and keep other audio off the loopback. See the [audio prerequisites](acceptance.md#reproducing-the-checks).

Quit any installed CenterField first, or stop its audio. A running System audio source takes every other app's output for itself. The loopback then reads silence, the probes and the live review fail, and the test tones come out of that Mac's speakers instead.

```sh
swift test
swift test -c release
scripts/verify-room.sh

review="$(mktemp -d)"
mkdir "$review/results"
CF_REVIEW_ROOT="$review/results" scripts/build-app.sh debug "$review/CenterFieldReview.app"
PYTHONPATH="$HOME/code/mac-cua" "$HOME/code/mac-cua/.venv/bin/python" -B \
    scripts/verify-motion.py "$review/CenterFieldReview.app" room desk live

spoken="$(mktemp -d)"
mkdir "$spoken/results"
CF_REVIEW_ROOT="$spoken/results" scripts/build-app.sh release "$spoken/CenterFieldReview.app"
PYTHONPATH="$HOME/code/mac-cua" "$HOME/code/mac-cua/.venv/bin/python" -B \
    scripts/verify-spoken.py "$spoken/CenterFieldReview.app"

swift build -c release --product CenterFieldProbe
.build/release/CenterFieldProbe arrival
.build/release/CenterFieldProbe ticks
.build/release/CenterFieldProbe room
```

The motion run writes its numbers to `motion.json` and its frames beside each fixture's reports. The frames need a person's eye as well. The spoken check writes `spoken.txt`, which needs reading too.

The speaker runs make sound in the room and need the terminal to have microphone access. `outputs` lists what is connected. An AirPlay receiver appears only after it is chosen in Control Center → Sound.

```sh
.build/release/CenterFieldProbe outputs
.build/release/CenterFieldProbe audible "AirPlay"
.build/release/CenterFieldProbe heard "AirPlay" 6 0
.build/release/CenterFieldProbe seat "MacBook Pro Speakers"
```
