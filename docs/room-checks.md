# Room, timing and EQ acceptance

Release checks for CenterField 1.2 on Apple silicon. Physical listening, real digital loopback and simulated rooms are separate tests. The pass conditions below were set before collecting the final results.

| Check | Passing condition | Result |
| --- | --- | --- |
| AirPlay | List eligible receivers, allow deliberate selection, route the mix through Core Audio, handle missing or changed receivers without playing to an unrelated device. Exercise the output driver digitally. | The live Bonjour test, selection with two fixture outputs and simulated UID reuse passed. Physical receiver unavailable. |
| Room | Build stereo through surround with one AVR or several devices, assign a speaker once, audition, correct, save, restore and undo. Include explicit low-frequency routing. | Native layout, swap, apply and undo passed at two sizes. Desktop audio, per-app mute, sub filtering and the 7.1.4 to mono and stereo fold passed. Digital identification verified. |
| Stability | Across all 720 orders of a labelled six-channel receiver, preserve speaker assignments, trim, sends, EQ and timing. Do not guess when identity is lost. | All 720 labelled orders passed including profile restore. Unknown or changed hardware stayed disconnected. |
| Synchronization | Compensate output and speaker timing at 48 kHz. Render isolated impulses to within one sample. Check clock mismatch and buffer behavior. | Four rendered correction paths over 2.04 s apart aligned with 0 samples residual. Queued sound discarded on mute, removal and remap. All 36 output clocks and 93 input streams passed six simulated minutes each. |
| Calibration | Test known delays, level differences, noise and reflections on unseen fixtures. Accept at least 95% of usable fixtures within 2 ms and reject silent or unrelated captures. Cancel and discard the mic capture safely. | 154/156 usable synthetic returns accepted within 2 ms. All 168 invalid returns rejected. Two noisy bass sweeps declined. Separate digital loopback passed on both channels and rejected the wrong one. |
| Learning | Train locally from examples, separate evaluation data from training, document fit and limits. Rank relevant choices in the top three for at least 90% of held-out context cases. Keep manual choices available. | 57/60 new cold-start contexts placed the expected family in the top three. The evaluation below separates iteration data from the final set. |
| Equalization | Independently render and bypass the input channel, source, path, send, destination and speaker EQs. Check frequency response to within 0.5 dB on reference tones, cutoffs, isolation and clean recall. | All six DSP stages passed, including separate input channels. 49 tone and filter combinations within 0.001 dB. Native edit, preset, search and recall checks passed. |
| Presets | At least 30 distinct new sound curves. Recall and edit the actual curves, save custom settings and read previous documents without discarding the existing filter. | 49 factory curves and 18 output mixes. Rendered all 145 compatible mix and layout combinations. Save, reset, recall, preset personalization and legacy high-pass round trips passed. |
| Mac app | Inspect native controls, hover, drag, keyboard, reduced motion, setup, Help and recovery at two window sizes. Include the existing interaction suite. | 100 room and EQ state reports at each size, including discovery, denied network access, cancellation, microphone recovery, corrected timing, a wider receiver and Undo. 118 and 120 desk checks passed, plus both relaunches and reduced motion. |
| Release | Pass regression and live digital tests. Verify the signed Work install, launch, audio state, settings, rollback and login behavior. | All 185 tests passed in both debug and release on Personal. Signed package and digital checks passed. Work went offline before installation. |
| Physical evidence | Record the actual available transports, receiver, microphone and listening coverage. Treat unavailable hardware as an explicit gap. | No physical receiver reported by either Mac during initial inventory. No room sound played. |

## Additional pass conditions

- For hidden channel swaps, keep the subwoofer out of the proposed permutation. Use two independent captures of each simulated position, with gain, path delay, noise and reflection jitter varied. Require at least 90 exact recognitions out of 100 full-range speakers in 20 held-out rooms and zero wrong accepted positions. Decline indistinguishable channels, a changed microphone, digital copies without reflections and unrelated rooms. Verify all 120 permutations of the five recognized positions in a 5.1 layout. Keep proposed repairs out of the saved mix until the listener accepts them.
- Test gain and signal error at nine frequencies from 20 Hz to 20 kHz across eight clock and rate pairs. Require at most 0.15 dB of gain error, signal error below −38 dB, aliasing below −70 dB and zero leakage between channels. Check reconstructed peaks with the limiter on and off.
- On a 7.1.4 and stereo output together, run at least 3,000 blocks with eight bands active on every EQ. Include device conversion. The median must fit half the block period and the 99th percentile must fit a whole period. Report deadline misses and the maximum separately.
- Run the same graph on the app’s mixer thread for 3,000 blocks at playback speed. Feed three tones and read two simulated outputs on separate 48 and 44.1 kHz schedules. Require nonzero, finite samples at both outputs, no overflows or underruns and at most three late mixer ticks per run. Report the actual count and whether macOS granted real-time scheduling.
- During an independent sweep through the corrected output, check the actual added delay and level on digital loopback. Keep the verification separate from a predicted spread. Discard each result as soon as the corresponding draft or device list changes.
- Compare the countdown with the production sweep schedule for the dry and corrected passes, including the longer subwoofer sweep and a wireless pair. Both estimates must agree with the audio engine within one frame. Hide the estimate when an output is missing.
- Independently test six spaces from the Aachen Impulse Response database. Group the measurements by room, microphone channel, head and orientation. Take every consecutive triple of measured distances, then rotate the channels, vary level, latency and noise and compare to the same acoustic paths. Require at least 65 complete correct maps of 72 and zero wrong maps. Reject every duplicate or different-room proposal. At least 95% of the 216 arrival comparisons must repeat within 2 ms. A rejected reading counts as a miss.

## Interaction direction

The room plan answers which speaker is playing. A timing view shows why two speakers land at different times and what a correction changes. In the EQ, the response curve is the control. Show the work at the point where the listener can change it, keep the resting desk compact and let a user inspect a change before applying it.

## Wireless discovery

A same-Mac audio announcement was visible to another Bonjour client while Core Audio reported zero AirPlay outputs or boxes. This is why the app separates nearby speakers from routable hardware. Find speakers listens for the two [AirPlay discovery services](https://support.apple.com/guide/deployment/dep9151c4ace/web). A name is only a label. Choosing it opens Sound. The desk still requires an actual connected audio device before it can assign a cable.

The [discovery test](../Tests/CenterFieldTests/AirPlaySearchTests.swift) registers both services through the Mac’s DNS-SD daemon with local-only scope and a reserved loopback port. There is no listener or media stream. It checks arrival, duplicate names, withdrawal, rapid cancellation, handoff to an audio device in the inventory and cleanup. It exercises the same discovery code as the app. The separate window checks use fixture services and a denied-access state so the review bundle never needs to request Local Network access. The system manages [Local Network permission](https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy).

## Model evaluation

**Routing.** A multinomial naïve Bayes model in [RoomMapper.swift](../Sources/CenterFieldCore/RoomMapper.swift) estimates speaker groups from the device names. The assignment solver considers the whole layout together. Listener corrections and reliable device labels take priority. The five-device test maps all eight positions in a 5.1.2 layout in either device order. Unknown pairs leave the sub unassigned. The 720-order test exercises labelled channel recovery separately from name inference.

**Delay and trim.** [SweepAnalyzer.swift](../Sources/CenterFieldCore/SweepAnalyzer.swift) estimates arrival time by cross-correlating two sweeps. The logistic model fits direct sound on 144 generated captures, then measures how much repeatable echo detail adds using those examples and 110 more. The second stage leaves the first six coefficients fixed. A bass measurement uses the original score. Run `CENTERFIELD_REFIT=1 swift test -c release --filter SweepModelTests.testTrainingCorpus` to refit the model and compare its coefficients with the app.

The original synthetic test retained 94/96 usable captures within 2 ms of the known arrival. Worst accepted error was five frames at 48 kHz. The other two were noisy bass sweeps. The [reverberation test](../Tests/CenterFieldCoreTests/ReverberantSweepTests.swift) recognized all 60 usable captures at the expected frame. The tests rejected 96/96 original negatives and 72/72 additional negatives, including shifted and phase-reversed returns, incomplete sweeps and sustained tones. The synthetic test seeds differ from training. They were used to compare revisions, so the new height array provides a separate final check.

**Hidden swaps.** The listener first confirms a baseline by ear. [SpeakerRecognition.swift](../Sources/CenterFieldCore/SpeakerRecognition.swift) compares relative early reflections from a new scan to these examples. Matching must be mutual and distinct in both directions for the entire eligible group. The first version recognized 80 of 100 positions in the first evaluation set, with no wrong matches. Concentrated floor reflections caused declines. After compressing strong peaks, both that set and the development set reached 100/100. They are regression tests. With the revised matcher frozen, a new set of 100 synthetic rooms returned 500/500 correct positions and zero matches to unrelated rooms. All 120 permutations of a five-speaker group passed with the sub unchanged. Identical channels and digital copies with no useful echoes were declined.

The synthetic rooms use wall, floor and ceiling reflections, small microphone offsets, noise, volume changes and different transport delays. A separate test with measured responses exposed a weakness in this version. The final matcher also passes all 700 synthetic positions. A different seat, room treatment, receiver DSP or microphone can change the answer. The app requires a review before changing the order.

**Presets.** [SoundAdvisor.swift](../Sources/CenterFieldCore/SoundAdvisor.swift) classifies context from source and device metadata. A weighted nearest-neighbor ranking learns from explicit choices. Initial top-three family results on four successive sets were 28/30, 25/30, 29/30 and 34/40. After tuning, those 130 examples passed as regressions. The classifier, library and ranker were frozen before [60 new examples](../Tests/CenterFieldCoreTests/RecommendationBenchmarkTests.swift) were run without choice history. The expected family appeared in the first three suggestions in 57 cases (95%). The misses were “Sunday matinee”, “Acoustic bass DI” and “Reference mains”. These are authored examples of likely intent. Actual listener preferences remain unmeasured.

## Replaying measured speaker responses

The [BBC R&D binaural room impulse responses](https://github.com/bbc/bbcrd-brirs/tree/c88a293ed81f4aa820bcbc4138f951552819e001) were recorded in a listening room in Salford with an array of loudspeakers and a rotating dummy-head microphone. The files are available under [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/). The CenterField app contains no BBC recordings. The [offline test](../scripts/room-response-check.swift) convolves its own sweeps with one measured ear channel at a time, introduces different volume, noise and latency, then swaps the front and surround pairs. This tests the analyzer with measured acoustics. It does not play through the listener’s receiver.

Each group of five speakers used 12 starting angles on each of two ear channels. The pass conditions for each group were at least 22 complete maps out of 24 at the same orientation, at least 20 at a two-degree change and no wrong proposals, including deliberate duplicate channels. A partial map counts as a decline.

The first run measured timing on all 120 initial responses but discarded 53 reflection patterns. None of the 24 maps was complete. The old noise estimate treated quiet, dense reflections as background. The revised extractor estimates noise from differences between the two sweeps. The match threshold, separation requirement and full-group check were unchanged. The second group used five different speakers, a different starting angle and new random seeds after this change was frozen.

| Change in microphone angle | Original set after correction | Second set | Wrong accepted maps |
| --- | --- | --- | --- |
| Same angle | 24/24 | 24/24 | 0 |
| 2° | 22/24 | 24/24 | 0 |
| 4° | 22/24 | 24/24 | 0 |
| 10° | 0/24 | 0/24 | 0 |
| 90° | 0/24 | 0/24 | 0 |
| Two channels playing through one speaker | 0/24 | 0/24 | 0 |

All 48 duplicate cases were rejected. The measured change in transport delay stayed within 2 ms of the injected change in every repeat at the original angle. The same physical room underlies both sets. These results explain why the app asks the listener to keep the microphone in the same spot, facing the same way.

### New height speakers

After freezing the confidence model and the matcher, the final check used four different height speakers and a fifth directly overhead. It started at a new 22° azimuth, with 30° steps, both ear channels and new noise, gain and delay seeds. The original acceptance conditions stayed in place. This is another group of measured speakers in the same BBC room.

All 24 layouts matched at the original angle. All 24 also matched at both 2° and 4° changes. The matcher declined every 10° and 90° change and all 24 duplicate-channel cases. No incorrect proposal was accepted. All 120 timing comparisons at the original angle repeated within 2 ms.

### Different acoustic spaces

The additional check uses the [Aachen Impulse Response database, version 1.4](https://www.iks.rwth-aachen.de/forschung/tools-downloads/databases/aachen-impulse-response-database/) from RWTH Aachen University. The archive stays outside the repository. The test reads 160 mono acoustic paths from six spaces. Eight other paths lack three distances with a common microphone and orientation. Each group contributes all consecutive triples, so some trials share recordings. These are 72 virtual three-channel layouts made from measured paths. The recordings do not represent 72 separate receiver installations.

The test uses the first 720 ms of each impulse response, convolves it with CenterField’s actual sweep, normalizes unrelated recording levels, then varies the delay, level and noise independently. The first run accepted 43 correct rotations, missed one comparison and could not establish 28 baselines. Timing repeated within 2 ms in 162 of 216 cases. It accepted no incorrect map. The weak direct peak in a reverberant room often gave a low score even when the two sweeps agreed on the pattern of reflections.

A joint fit with a new feature for signed echo agreement recovered 68 maps and 212 timing comparisons but lost one original noise case. Fitting the echo coefficient separately recovered the original performance at the same confidence and level thresholds. No measured recording was used for fitting. These six rooms helped identify the feature and evaluate the two approaches.

| Acoustic space | Initial correct maps | Final correct maps |
| --- | ---: | ---: |
| Booth | 4/4 | 4/4 |
| Office | 2/4 | 4/4 |
| Meeting room | 12/12 | 12/12 |
| Lecture hall | 1/16 | 14/16 |
| Stairway | 20/26 | 26/26 |
| Aula Carolina | 4/10 | 9/10 |
| Total | 43/72 | 69/72 |

There were zero incorrect proposals. Three trials still lacked a usable baseline. All 69 usable baselines rejected both the duplicate speaker and the different room. Timing repeated within 2 ms in 213/216 comparisons. This measures agreement between two passes on an acoustic path, not absolute physical distance or an in-home calibration.

## Audio measurements

- The [eight-channel test](../Tests/CenterFieldCoreTests/CalibrationLoopTests.swift) feeds a simulated six-channel receiver and a slower stereo pair into the production mix engine. The first spread was 1,987.833 ms. A separate pass through the corrected delay and trim measured zero frames of spread. Eight discrete program impulses also aligned within the same frame. The measurement input stayed out of the outputs.
- The buffer-only control missed the 1 ms clock target in 24 of 36 output cases. Worst drift was 25.36754 ms. Using the device timestamps and rate estimates brought worst drift to 0.00032 ms and worst absolute error to 0.05129 ms over six simulated minutes. Both Macs passed all 36 output and 93 input cases. Wireless buffering can still change while a receiver is playing.
- A second set of 36 six-minute simulations added between 1.6 and 2.2 seconds of receiver latency to the output timestamps. The [clock test](../scripts/room-clock-check.cpp) also drops some timestamps and corrupts others. All 36 passed the 1 ms target. Worst absolute error was 0.792 ms and worst drift was 0.091 ms. These are simulated callback clocks, not measurements of a real wireless speaker.
- The displayed sweep duration agreed with the engine within one frame on both passes of the eight-speaker test. It covers the signal and the quiet gaps. Permission prompts and analysis time are separate. An unavailable speaker removed the estimate.
- The original rate converter missed 55 of 82 cases, with up to 11.74 dB of loss. The windowed-sinc converter passed all 82 on both Macs. Maximum gain error was 0.00092 dB, signal error −76.42 dB, alias −94.64 dB and cross-channel spill zero.
- The [load test](../scripts/room-load-check.cpp) renders 3,000 blocks with three sources, six paths, eight sends and 49 eight-band EQs across 7.1.4 and stereo. With output callbacks included, the M4 Max measured 0.444 ms median, 0.661 ms at the 99th percentile and 1.453 ms maximum. Work’s M5 Pro measured 0.929, 1.358 and 2.942 ms respectively in the first build. No block exceeded 5.333 ms in these runs.
- During a separate M4 Max run with a release build compiling, six of the 3,000 serial blocks exceeded the budget. Median was 0.556 ms, 99th percentile 2.879 ms and maximum 37.882 ms. This benchmark runs as fast as possible on an ordinary thread. To test actual scheduling, the paced check runs the same graph with two independent simulated output clocks. macOS granted the mixer real-time scheduling. On the M4 Max, 3,008 blocks completed in the first run and 3,009 during a Swift compilation. Both had zero late ticks, underruns or overruns.
- An earlier digital run reported a single missed output buffer. We reproduced a false rejection by delaying driver shutdown 65 ms. The capture had zero drops and five empty reads followed it. The mixer now records counters with the last microphone frame. The same delay produced five empty reads after each of three valid passes and all three recordings checked out. A drop on the last recorded frame still rejects the result. The [regression tests](../Tests/CenterFieldCoreTests/CalibrationLoopTests.swift) cover both directions and identify the affected device. AddressSanitizer and ThreadSanitizer each checked the capture handoff and 512 live port replacements without a finding.
- In five consecutive release runs through the non-default BlackHole device, both channels measured 74.67 ms and the corrected sweep measured the requested +12.500 ms and −6.000 dB every time. Each run rejected the wrong input. Cancellation discarded an active measurement in 63.3–66.6 ms. An independent reader observed 599, 600, 599, 599 and 599 frames of added program delay against a 600-frame target, with −6.000 dB preamp and −9.000 dB bell response. No drops. The two-note test stayed on the chosen channel and ended in silence. The device’s own −12 dB master was left in place.
- The packaged relay passed three runs with two separate test apps. The tests captured each program through its own process tap, checked the published inputs with independent readers, changed the headphone cue and restarted one publisher while retaining the other. No late blocks, overruns or underruns were reported on the monitored mixer paths. Each run removed the temporary devices and left the original Mac defaults in place.

## Release verification

On Personal, the 68 app and 117 core tests passed in each configuration. The separate review bundle exercised 438 state checks across two sizes, both relaunches and the reduced-motion filter. The reviewer used its own storage and fixture devices. Live measurements used the release probe, and live two-application routing used the signed relay from the packaged app.

The app and its embedded relay carry Developer ID signatures with the hardened runtime. The extracted archive passed strict signature verification and matched the packaged app file for file. This build is for local use. It has not been submitted for notarization.

Personal reported no AirPlay, HDMI, DisplayPort or six-channel output before and after testing. Work also reported no receiver during initial inventory. Playback through a physical receiver, actual wireless delay and microphone measurements in the listener’s room were not verified for this release. [1.3.2 measured them](motion-checks.md#real-speakers).

## Repeat the checks

Run `swift test`, `swift test -c release` and `scripts/verify-room.sh` for the offline checks. The script builds the clock, sample-rate, load and sanitizer checks in a temporary directory. [Desktop verification](desktop-checks.md) covers the isolated Mac build. Run `scripts/verify-panels.py` with a fresh isolated review bundle and the two arguments `small large` to exercise Listening Room and Equalizer.

For digital audio, use an idle BlackHole 2ch device at 48 kHz with a different default input and output. Run `swift run -c release CenterFieldProbe room` in an already authorized environment. Run `scripts/verify-live.sh release /path/to/CenterField.app` to include the signed helper in the two-application recovery test.

To repeat the six-space test, use Python 3 with NumPy and SciPy. Run `scripts/verify-responses.sh /path/to/air_database_release_1_4.zip` with the [original RWTH archive](https://www2.iks.rwth-aachen.de/air/air_database_release_1_4.zip). The script verifies the SHA-256 digest and reads the measurements into a temporary directory. None of these files are needed for normal playback or calibration.

To repeat the measured-response test, place the ten original WAV files from [the pinned BBC SSR directory](https://github.com/bbc/bbcrd-brirs/tree/c88a293ed81f4aa820bcbc4138f951552819e001/ssr-scenes/irs) together outside the repository. The filenames follow `BBCRD_LR_CODE_SSR.wav`. The first set uses `M+030`, `M-030`, `M+000`, `M+110` and `M-110`. The second uses `M+045`, `M-045`, `U+000`, `M+135` and `M-135`. Run `scripts/verify-responses.sh /path/to/irs`. It checks the file hashes, selects only measured orientations and uses the production analysis code. It never opens an audio device.

To repeat the separate height check, use the same pinned BBC directory and the codes `U+030`, `U-030`, `T+000`, `U+110` and `U-110`. Run `scripts/verify-responses.sh --height /path/to/irs`.
