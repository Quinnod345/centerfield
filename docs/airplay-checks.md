# AirPlay and theater checks

CenterField 1.3.3, build 17, measured on Personal (Apple silicon, macOS 27.2) on 18 December 2026, with a HomePod mini and an Apple TV 4K in another room from the Mac. Both ran tvOS 27.2.1.

Two questions were open after [1.3.2](motion-checks.md#real-speakers). Can a room that includes an AirPlay speaker be measured at all, when 1.3.2 refused the HomePod? And can a Mac be a home theater whose speakers are whatever is in the house, AirPlay included, fed from Dolby Atmos? This page records what was measured, what 1.3.3 changes and what macOS does not allow.

## Short answers

| Question | Answer | Evidence |
| --- | --- | --- |
| Can a room with an AirPlay speaker be measured? | Yes, from 1.3.3 | In the app, the Mac's speakers and the HomePod measured 404.12 ms apart, and its own check then read 0.06 ms apart with the delay in |
| Does the timing survive a reconnect? | Yes, within about 3 ms, without measuring again | Three reconnects: 3.00, 1.08 and 0.08 ms apart |
| Does macOS send Dolby Atmos to an output with enough channels? | Yes | Apple's Atmos example stream filled all 8 channels of a 5.1.2 output. Its plain 5.1 version filled 6 |
| Can CenterField read those channels one by one? | Yes, already | 8 of 8 channels read, each with its speaker label |
| Can AirPlay speakers be in that theater today? | Not on purpose | macOS drops its AirPlay output when the sound output moves elsewhere. [Once it stayed](#the-airplay-output-that-stayed), and the HomePod then played the surrounds straight from CenterField, 5 ms from the Mac's speakers |
| Could they be? | Yes, with a sender of CenterField's own | [Played end to end](#a-theater-played-end-to-end) with test senders: the Mac's speakers, the HomePod and the Apple TV each played one channel of a 5.1.2 mix, and the mixer's delays brought them from 4.7 s apart to within 12 ms |

## What macOS publishes for AirPlay

Read from Core Audio with the receivers idle, connected and playing.

- With no receiver chosen there is no AirPlay device, box, endpoint or transport manager. An app cannot list receivers through Core Audio or connect to one. The receiver list AVFoundation keeps is closed to other apps: a discovery session returned no devices while the public route detector reported that routes exist.
- Choosing a receiver in Control Center → Sound creates one two-channel device named AirPlay and makes it the Mac's sound output. Choosing a second receiver replaces the first.
- The device goes when the sound output is moved elsewhere. Moving it by hand or with a tool removed the device within three seconds, also while CenterField was playing through it. Placing it in an aggregate device and choosing the aggregate removed it too: the aggregate fell from four channels to two. One evening the output moved by itself and [the device stayed](#the-airplay-output-that-stayed).
- Its UID is new on every connection, in the form `<sender UUID>-<connection number>-Audio`. The UUID was the same for both receivers. Nothing on the device, its stream or its controls names the receiver.
- It reports a different delay on each connection. Nine values between 307.7 and 452.7 ms were seen for the one HomePod.

So through Core Audio a Mac has at most one stereo AirPlay output, it has to be made the system output to exist, and it cannot be told apart from another receiver's.

## What 1.3.3 changes

**A faint speaker is swept again, and trusted by agreement.** From the next room the HomePod's sweep reached the microphone 52 dB below the Mac's own speakers and under the room's noise. One sweep pair cannot prove a speaker that faint, and 1.3.2 was right to refuse it. 1.3.3 sweeps such a speaker again in a second pass: louder by what its first reading needs, up to 24 dB, and eight times. Each pair is timed on its own. Noise lands somewhere new every time and a speaker lands in the same place, so the arrival is kept when at least four of the eight pairs hear one within the same 2 ms. A speaker heard clearly on the first pass is never played louder. The measuring panel says “Listening again” while it happens.

**Each pair offers its strongest arrivals, not only its first choice.** Through a doorway the sound comes by several paths a few milliseconds apart, none much stronger than the rest, and noise decides which one a single pair calls the arrival. So each pair offers up to six, and the arrival kept is the one the most pairs heard. The first build of 1.3.3 compared first choices only, and the app refused the HomePod on [its first try](#measuring-the-homepod).

**A far speaker does not turn the near ones down.** A reading made by agreement carries no level. The first full run trimmed the Mac's speakers by the full 12 dB to meet a HomePod in another room, which helps nobody.

**A measured AirPlay speaker follows the delay it reports.** The reading keeps what the output reported while it was timed. When the output reconnects and reports something else, the room's delays move by the difference and keep the gaps the listener settled on. Other measured and hand-set timings still stay fixed.

**The system AirPlay output keeps one identity.** 1.3.2 treated each connection as a new output, so a saved mix lost its AirPlay speaker on every reconnect. 1.3.3 saves it as this Mac's AirPlay output. It cannot know which receiver is behind it. After choosing a different receiver, check sync or measure again.

The rules are held by [FaintSpeakerTests](../Tests/CenterFieldCoreTests/FaintSpeakerTests.swift).

## Measuring the HomePod

`CenterFieldProbe survey` sweeps a room several times in one session and prints every reading, trusted or not. The Mac's speakers and the HomePod were one room of two speakers. HomePod volume 85%.

| Sweeps | The Mac's speakers | The HomePod |
| --- | --- | --- |
| Usual level, 8 rounds | 117.35 ms every round, match 1.00 | Arrivals from 475 to 2,376 ms. One of eight was within 1.5 ms of the true arrival. Match 0.01 to 0.09 |
| 24 dB louder, 8 rounds | 117.35 ms every round | 6 of 8 within 1.5 ms of 518.75 ms, those 0.21 ms apart. Match 0.26 to 0.59 |
| 24 dB louder, 10 rounds | 117.35 ms every round | 7 of 10 within 1.5 ms of 518.90 ms |
| 24 dB louder, 10 rounds | 117.35 ms every round | 9 of 10 within 1.5 ms of 518.83 ms |

No single pair ever reached the 0.8 the app asks of one. The repeats agree all the same, and the three louder sessions put the HomePod 401.40, 401.54 and 401.48 ms after the Mac's speakers.

`CenterFieldProbe seat` then ran the whole measurement the app runs: sweep, the louder repeats, the delays, and a fresh sweep with the delays in.

| Run | Measured apart | With the delays in | Trim on the Mac's speakers |
| --- | --- | --- | --- |
| Before the level change | 393.04 ms | 0.75 ms | −12.0 dB |
| 1.3.3 | 392.73 ms | 1.29 ms | 0.0 dB |

The replay's ticks came next. With the delays in, one tick was heard, 1.23 ms from where the rings start. In the measured take the picture shows two arrivals 392.73 ms apart and the microphone heard only the near one: the HomePod's tick is too quiet to hear from the next room. That part is not proven.

### In the evening, and in the app

The same room was measured again that evening with the release build, opened on scratch settings so no saved mix was touched. It failed first: “AirPlay · Right. The sweeps didn’t agree.” A survey showed why. Every pair had found the HomePod, but at four different arrivals:

| | The HomePod's arrival, eight louder pairs |
| --- | --- |
| First choices | 501.94, 502.06, 508.77, 508.90, 520.52, 523.04, 523.17 and 523.27 ms. No four within 2 ms |
| All the arrivals one pair heard | 543.27, 523.04, 525.71, 532.08, 521.44 and 572.75 ms |

The afternoon's surveys had put it at 518.8 ms. The paths between two rooms change with doors and people, and which one is strongest changes with them. With every pair's strongest arrivals compared instead:

| Run | Result |
| --- | --- |
| Survey, three of eight pairs drowned by a noise in the house | Agreed on 522.29 ms. Six pairs heard that arrival |
| `seat` | 404.12 ms apart measured, 0.08 ms apart with the delays in |
| The app, Measure | First pass 7 s, then “Listening again” for 33 s. 404.12 ms apart |
| The app, Play sweeps to check sync | “Measured 0.06 ms apart at your seat. Timing checked.” The replay locked and read In sync |
| The notarized app, on a new connection | Measured 337.08 ms apart after “Listening again”. Its check then read “Measured 0.56 ms apart at your seat. Timing checked.” |

The gap differs between the rows because the HomePod settles on a new delay each time it connects. The saved AirPlay output in those scratch settings came from an earlier connection. The app opened it on each new connection without being told, which is the one identity at work.

## After a reconnect

The timed room was saved. The HomePod was then disconnected and connected again, and `CenterFieldProbe follow` bound the saved room to the new connection and swept it with its delays in, without measuring.

| Connection | The HomePod reported | Followed | Left as saved |
| --- | --- | --- | --- |
| When timed | 352.7 ms | | |
| First reconnect | 352.7 ms | 3.00 ms apart | 3.04 ms apart |
| Second | 377.7 ms | 1.08 ms apart | 23.83 ms apart |
| Third | 347.7 ms | 0.08 ms apart | 6.17 ms apart |

Across seven connections the HomePod's sound reached the microphone between 155.5 and 160.4 ms after the delay it reported. That 5 ms is what following cannot remove. It is small for a speaker in another room. For speakers in one room it is worth a fresh measurement.

## Dolby Atmos to an output with more channels

The idea: make an output with as many channels as the theater has speakers the Mac's sound output, let macOS render Atmos to it, and let CenterField take each channel to a real speaker.

The output used was an 8-channel virtual device from Loopback, already set in Audio MIDI Setup to L, R, C, LFE, Ls, Rs and two top-middle speakers, which is 5.1.2. `CenterFieldProbe theater` opens the system mix at the default output's full width, with the original muted, and prints each channel's peak twice a second. CenterField read the device as eight labelled channels: left, right, center, LFE, both surrounds and both heights.

| Played | Reached the mixer |
| --- | --- |
| An 8-channel file, one tone on each channel in turn, laid out as 5.1 with two front heights | All 8 channels, one at a time and in order. The six bed channels at −12.0 dB, and the heights on the device's two top speakers at −15.1 dB |
| The same walk laid out as 7.1 | Six channels. macOS folded the two rear channels into the surrounds at −15.1 dB. The heights stayed silent |
| Apple's Dolby Atmos example stream, played with AVPlayer, which chose the Atmos audio | All 8 channels. Dialogue in the center at −12 dB, the surrounds between −20 and −36 dB and both heights between −38 and −64 dB |
| The same stream's Dolby Digital 5.1 audio | Six channels. Both heights silent |

The last two rows are the proof. The same programme lights the height speakers only from its Atmos audio, so macOS is rendering Atmos to the layout of an ordinary virtual output, and CenterField receives every channel apart.

A room in CenterField already takes a multichannel source to speakers on several outputs, each with its own delay. So a theater of wired, HDMI, USB and Bluetooth speakers needs nothing new but a multichannel output to play into.

## AirPlay speakers in the theater

Core Audio's one AirPlay output cannot be relied on here. It has to be the Mac's sound output to exist, and so does the multichannel output.

The way round is to send to the receivers directly, as Airfoil does. A test with [pyatv](https://pyatv.dev) 0.18.0, an open-source AirPlay client, asked whether that works on this network. The Mac's sound output stayed on its own speakers throughout.

| Test | Result |
| --- | --- |
| Chirps sent straight to the HomePod | Nine chirps heard, 1,500.0 ms apart as sent. The HomePod needed no pairing |
| Different chirps sent to the HomePod and the Apple TV at once, 45 s | Both played. 29 pairs of chirps kept the same gap to within 1.2 ms |
| The same again, 24 s | The gap moved by 5.2 ms. Both speakers' chirps came 0.12% further apart than sent, by the same amount, which points at the test sender's pacing |
| The fixed gap between the two, from one run to the next | 657 and 658 ms |
| Pairing | The Apple TV asked for a four-digit code once. The HomePod did not |

Sound came out of the HomePod about 2.8 s after the send and out of the Apple TV about 2.0 s after. That is AirPlay's buffered mode, against 0.3 to 0.45 s for the system output.

So two AirPlay speakers can each be given their own channel while the Mac's output is free, they keep time with each other, and the gap between them repeats, which is what a microphone measurement needs.

## A theater played end to end

One run joined the links. Loopback's 5.1.2 device was the Mac's sound output. `CenterFieldProbe channels` ran the mixer on the system mix: front left to the Mac's own speakers, left surround and right surround to the two channels of BlackHole. Two test senders each read one BlackHole channel as it played and sent it on, one to the HomePod and one to the Apple TV. The programme was an 8-channel file with a chirp every 3 s on five channels, rising or falling and each at its own moment, so the microphone could tell the speakers apart. Chirps on center and front right went to no speaker, as decoys.

| Measured | Result |
| --- | --- |
| What the mixer put on each AirPlay feed | Only its own channel's chirp, exactly 3,000.000 ms apart. Neither decoy |
| What the microphone heard | Three speakers, one chirp train each. Neither decoy |
| The two AirPlay speakers against each other, 45 s | Within 0.17 ms |
| With no delays set | The HomePod 4,665.45 ms and the Apple TV 4,698.75 ms behind the Mac's speakers |
| With the mixer delaying the Mac's speakers 4,698.75 ms and the HomePod 33.3 ms | The HomePod 1.30 ms and the Apple TV 11.63 ms from the Mac's speakers |

Then Apple's Dolby Atmos example stream played through the same chain, its surrounds on the two AirPlay speakers and the Mac's speakers left out. The microphone heard each speaker play its own channel. The HomePod played the left surround 4.7484 s after it left the mixer, and the match stood 87 times over the room's noise. The Apple TV played the right surround 4.7817 s after, 204 times over. The 33.3 ms between the two is the gap the chirps had measured, and the mixer was holding the HomePod's channel back by that much, so the two surrounds came out together.

What the run says about building it:

- The senders, the MP3 encoder between them and the capture that fed them are test scaffolding outside the app. CenterField did the routing and the delays and nothing else.
- A sender has to read with the output's own cycle and pace itself from the audio clock. The first capture used here dropped audio, and the speakers wandered by 90 ms either way until it was replaced. The Apple TV's stream then still ran 0.012 to 0.019% slow against the Mac and stepped by 4 to 6 ms now and then, which is the 11.63 ms above: it grew in the 80 s between measuring and checking.
- The speakers were 4.7 s behind the Mac. About 2 s of that was the rig's own buffering. The mixer's longest delay is 5 s (`SpeakerTiming.maximumMS`), so the wired speakers in such a theater sit close to the limit.
- The theater output does not have to be the Mac's sound output when the player can choose its device. `channels from=<device>` reads a pass-through device from its input side, and the same chirps arrived by that route. Most players cannot choose, so the system route is the one that matters.

## The AirPlay output that stayed

During the last check in the app, a pair of AirPods connected to the Mac and took the sound output by themselves. The AirPlay device did not go. Control Center showed the HomePod as not chosen, yet the device stayed in Core Audio and kept playing: the app's sync check above ran through it while the AirPods were the sound output. It then outlived a move to the Mac's speakers, the AirPods disconnecting, a move to Loopback's 8-channel device and the app quitting. It was last heard 13 minutes after the AirPods arrived. The tests ended there, when the Mac was taken off the receivers' network.

That is the state a theater needs, so it was used. Loopback's 5.1.2 device was the sound output, `CenterFieldProbe channels` sent front left to the Mac's speakers and both surrounds to the AirPlay device, and no sender ran.

| Played | The microphone heard |
| --- | --- |
| The chirp file, no delays | The Mac's chirp and both surround chirps, and neither decoy. The HomePod's two landed 342.62 and 340.24 ms behind the Mac's speakers |
| The same, the Mac's speakers held back by the 337.08 ms the app had measured | The HomePod 5.57 and 5.22 ms behind the Mac's speakers |
| Apple's Dolby Atmos example stream, surrounds only | Both surrounds from the HomePod, 0.3987 s after they left the mixer, 55 and 54 times over the room's noise |

A HomePod mini is one speaker, so it played the two surround channels together. The 5 ms left over is inside the spread of the paths between the two rooms.

So macOS's own AirPlay output can sit in a theater beside a many-channel sound output, timed by the delay the app measures, with nothing built. How to get there on purpose is not known. It happened once, the cause was not found, and the receivers were out of reach before it could be tried again. Until it can be repeated it is a lead and not a feature.

## Not built, and not measured

- A way to keep macOS's AirPlay output alive on purpose. If the state above can be repeated, one receiver can join a theater in stereo with nothing more to build.
- A sender inside CenterField. The tests used a Python client outside the app. It is what two or more receivers need, each with its own channel.
- An output of CenterField's own with many channels. The tests used Loopback's. BlackHole 16ch would serve as well.
- Lip sync. Two to five seconds of buffering means the picture has to wait for the sound. Whether video players hold the picture back that long for an output that reports such a delay was not tested.
- A whole 5.1.2 room. The end-to-end run had three speakers and sent three channels.
- The far speaker's replay tick, and AirPlay timing with the microphone in the same room as the speaker.
- Bluetooth. No paired speaker would connect.

The runs played sweeps and chirps in the house at up to 85% on the HomePod and 80% through the test senders. The Mac's sound output, its volume and the Loopback device were put back as found after every run but the last, which ended when the Mac was taken away. **Wi-Fi 6E mode** stays off for this network: with it on, the Mac joins on 6 GHz and [cannot reach either receiver](motion-checks.md#real-speakers).

## Release checks

Run on the final code on 18 December 2026. Every check passed.

| Check | Result |
| --- | --- |
| `swift test`, debug and release | 142 tests in each, no failures. Three are new for the arrival that recurs |
| Release build, signed with Developer ID | Valid on disk and satisfies its designated requirement, the relay too |
| Notarization | Accepted. Gatekeeper reports “Notarized Developer ID” and the stapled ticket validates |
| Motion, desktop, panels and spoken names | All pass. 119 and 121 state checks at the two window sizes, 99 room and EQ reports at each, 464 spoken phrases with no unnamed control |
| First launch of the release on scratch settings | Opens idle. The real settings were unchanged |
| `arrival`, `ticks` and `room` on the loopback | Three live connections within 3.32 ms of the mixer's prediction. Ticks within 0.02 ms of the rings. Six of six room checks |
| `verify-room.sh` and `verify-live.sh` | Pass, the address and thread sanitizer runs included |
| Live review at both window sizes | Pass, with no underruns or overruns |

The notarized bundle is kept at `.build/dist/1.3.3-notarized/CenterField.app`.

## Reproduce

Choose the receiver in Control Center → Sound first. The runs make sound and need the terminal to have microphone access.

```sh
swift build -c release --product CenterFieldProbe
.build/release/CenterFieldProbe survey "MacBook Pro Speakers" "AirPlay" 8
CF_SEAT_SAVE=/tmp/room.json .build/release/CenterFieldProbe seat "MacBook Pro Speakers" "AirPlay"
# Disconnect the receiver and connect it again, then:
.build/release/CenterFieldProbe follow /tmp/room.json
```

For the channel read, make a multichannel output the Mac's sound output, name any other output for the mixer to hold open, and play something:

```sh
.build/release/CenterFieldProbe theater "MacBook Pro Speakers" 30
```

`CF_SWEEP_BOOST` raises the survey's sweeps, in decibels: one figure for every speaker, or one for each in order, such as `0,24`.

For the mixer's part of a theater, name each output with the positions it plays on its channels in order. A plus sign adds a delay in milliseconds:

```sh
.build/release/CenterFieldProbe channels 60 "BlackHole 2ch=leftSurround+33.3,rightSurround" "MacBook Pro Speakers=left+4698.75"
```
