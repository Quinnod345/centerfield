<img src="assets/icon.svg" width="72" height="72" alt="">

# CenterField

CenterField is a native Mac audio mixer. Connect an app, an audio input or the system mix to speakers, an interface, an AirPlay output or a named input for another app. Each cable has its own level, mute, filters, EQ and channel assignments.

## Make a mix

1. Open CenterField. A new desk starts with System audio connected to the default output. An existing setup opens with its saved sources and speaker mix. Audio starts idle.
2. Use **+** beside Sources or drag an app from Quick Add. Drop on **New Mac input**, name it, then choose **Start audio**. Select that name as the microphone in the receiving app. The input is available while the engine runs.
3. Click an output to trace everything feeding it. Click a cable or its dB label to edit it. Click a source socket and then a destination if you prefer to connect without dragging.
4. To hear the published mix locally, connect its socket back to a physical monitor or use **Output mix → Monitor on**. That return has independent gain and filtering. A separate direct path from the same source will add to the return.
5. Use **Scenes** to save or recall the entire layout. Earlier speaker presets are under **Scenes → Output mixes**. They apply to the selected output.

## Follow a cable

Pause on a source or output to trace it. Rest on a cable to see its ends, gain and status. Move away and the previous selection returns. A dotted ring around an output socket means it can take the cable. A blocked socket explains the conflict above the desk.

Drag a cable’s dB label sideways to trim it. Hold Shift before dragging a label, fader, dial or filter for finer changes. Escape cancels an adjustment in progress. Undo restores the previous value after release. See [pointer behavior](docs/interaction.md) for the other controls.

## Use an AirPlay output

Press **⌘O** and choose a receiver under AirPlay. For a missing receiver, **Find speakers** listens for local AirPlay announcements for one minute. Choose a nearby receiver to open Sound and connect it there, then add the connected output in CenterField. You can also use **Control Center → Sound** directly. Only **Find speakers** requires Local Network access.

A receiver needs to expose an audio device on this Mac. If macOS lists a receiver but never connects to it, the Mac may not be able to reach it on the network: some routers keep their 6 GHz band apart from the bands a speaker uses. Turning off Wi-Fi 6E mode for that network in Wi-Fi settings moves the Mac to a band they share. A group presented as one stereo pair has two channels available to the mixer. CenterField leaves the system default alone. Changing the receiver in macOS can change where other apps play.

Recent versions of macOS publish one AirPlay output, for the receiver chosen in Control Center, and normally only while it is the Mac's sound output. CenterField saves it as this Mac's AirPlay output, so a mix and its room come back when the receiver reconnects. A room measured with a microphone follows the delay the receiver reports on each connection. [AirPlay and theater checks](docs/airplay-checks.md) has the measurements and what macOS does not allow.

## Set up a room

1. Press **⌘R** and select the source and speakers. **All desktop audio** includes the system mix and separate apps. Use **Everywhere** for stereo in several rooms or choose a theater layout. Hover over a suggested layout to preview where the new channels would go.
2. Click **Auto map**. The app combines speaker labels with the names of separate devices. Lower playback volume and use **Test speaker** to check physical positions. Drag a speaker onto another to swap them. Leave **Fill from stereo** off if the receiver already expands stereo.
3. Open **Timing**. **Auto sync** estimates delays from the connected devices. For actual arrival times, stop desk audio and open **Measure**. Check how long the sweeps will take, lower your speakers and keep the microphone still at ear height. **Play sweeps and measure** sets delay and trim in the draft. **Play sweeps to check sync** makes a fresh measurement with those corrections in place. **Replay** then shows and plays each speaker reaching your seat, slowed down, first as measured and then with the delays.
4. Choose **Apply room** and start audio. Save a scene to recall the complete setup. The slowest speaker sets the timing for the group. This can put sound behind a video.

For a receiver that changes order, CenterField follows channel labels. If the same receiver appears under a different identity or with more channels, select the disconnected output and use **Reconnect** to review the proposed mapping. Ambiguous devices stay offline.

**Remember speaker positions** saves a compact pattern of reflections with the room after you check the first layout by ear. When the receiver reconnects, put the same microphone in the same spot, facing the same way. CenterField looks for the saved microphone and channel even if the Mac reordered the inputs. A new measurement can reveal a speaker swap even when the labels stayed the same. Compare the two maps before applying. A different microphone can still measure timing and level. The subwoofer stays separate. A single microphone cannot establish left and right on the first visit.

## Listen and check levels

Choose a headphone device in the lower left. Drag the headphones onto a source for the original signal, a cable for the processed signal, or an output for the combined mix. Release to return. Option-release holds the listen point. Escape clears it. The cue replaces the selected physical monitor only. Selecting speakers here makes the cue audible in the room.

**Output mix** includes speaker trims, solo, mute, calibration, center and dialogue controls, bass filtering, channel sends and presets. The **Signal** tab shows channel peaks, frame counts and engine timing. A speaker test plays a brief tone on the selected physical channel. Check the monitoring volume first.

To use a native multichannel source, choose the matching default output in macOS and right-click the source to select its channel layout. Use **Channel mapping** to choose individual assignments. A manual map with no assignments is silent. Automatic mapping sends a mono source to both sides of a stereo pair, uses the front pair for stereo and matches multichannel sources by index.

## Tune an EQ or filter

Press **⌘E** to open the parametric equalizer. The target menu reaches individual input channels, sources, cables, sends, outputs and physical speaker channels. Each has its own eight bands, preamp and bypass. Drag a point for frequency and gain. Hold Option to adjust Q or Shift for fine changes. The spectrum follows the selected target during playback.

Hover over a preset to compare its curve. Click to apply it or choose **Save** for a custom curve. The library has 49 factory curves and 18 full output mixes, filtered by speaker support. Suggestions use the source, device, position and recent picks on this Mac. **Settings → Presets** can show just suggestions, pause personalization or forget choices.

Open **Output mix → Sends**. Drag the little curve to adjust just that copy, or click it to expand the graph. The point marks the cutoff. Drag it to the right to remove more low end. The dashed line holds your starting curve until you release. Move over the graph to read the change in dB at a specific frequency.

Type an exact value into the frequency field, or use the arrow keys on the graph. Hold Shift for 10 Hz steps or start a drag with Shift for finer adjustments. Space toggles bypass. Escape takes you back to the same send. The center bass filter and each cable have the same editor.

## Around the Mac

**CenterField → Settings** controls menu bar visibility, what happens when the desk closes, keyboard gain steps, desk appearance and headphone monitoring. **CenterField → About CenterField** shows the installed version, build and license.

The menu bar icon lets you show the desk, start or stop audio, mute a connection, change a scene, edit an output or switch your headphone listen point. App menus also include connection selection, presets, channel trims, sends, signal details and device refresh.

**Help → CenterField Help** opens the [offline guide](Sources/CenterField/Guide.md). Search for tasks or symptoms such as “Zoom”, “echo” or “dropouts”. The question mark in an editor opens the relevant page. Use Back and Forward to revisit your search.

## Mac audio behavior

- Requires macOS 15 or newer. CenterField uses Core Audio process taps, a local mixer and a bundled relay for each named stereo input. It installs no system driver and leaves default audio devices alone.
- The receiving app needs its own input selector. The tested input appears through Core Audio and AVFoundation, and macOS reports it as ineligible for the system-wide default.
- Connected app sources are excluded from System audio when their audio processes are known. A monitored app's direct playback is muted while tapped. A source sent only to a named input keeps its direct playback. Connect the system mix intentionally when sharing sound.
- macOS can request system audio recording access when capture starts. Selecting an audio input requires microphone access. Some duplex interfaces can trigger a microphone prompt even for playback. Device permissions are managed in **System Settings → Privacy & Security**.
- By default, closing the desk leaves audio running and the menu bar controls available. You can change both in Settings. Stop audio or quit to remove published inputs. The app restores the saved layout on launch with capture and headphone audition off.

## Shortcuts

| Keys | Action |
| --- | --- |
| ⌘D | Start or stop audio |
| ⌘N / ⌘O / ⌘I | Add source / add output / new Mac input |
| ⌘R / ⌘E | Listening Room / Equalizer |
| ⌘S / ⌥⌘L | Scenes / headphone output |
| ⇧⌘M / ⇧⌘I | Output mix / signal details |
| ⌘1 / ⌘, | Show the desk / Settings |
| ⇧⌘/ / ⌘/ | CenterField Help / keyboard shortcuts |
| ⌘F | Search Help |
| ⌘. | Return to the monitor mix |
| Tab / Shift-Tab | Select the next / previous cable |
| ↑ / ↓ | Adjust the selected cable by the step in Settings |
| M / L | Toggle mute / listen |
| Delete / ⌘Z / ⇧⌘Z | Remove cable / undo / redo |
| Double-click a fader or dial | Reset its value |

## Build and verify

Use Swift 6 with the macOS SDK. The package has no external Swift dependencies.

```sh
swift test
swift test -c release
scripts/verify-room.sh
scripts/build-app.sh release .build/CenterField.app
codesign --verify --deep --strict .build/CenterField.app
```

Choose an unused destination for each build. The script signs locally by default. Set `CODESIGN_IDENTITY` to an available signing identity for a hardened build. It signs the relay first and verifies the finished bundle. It performs no upload, notarization or installation. The build includes the icon, guide and license. Rebuild the icon with `scripts/build-icon.sh` using `rsvg-convert` and `iconutil`.

To notarize a Developer ID build, run `scripts/notarize.sh <signed.app> <new-path.app>`. It uploads through the developer account signed in to Xcode, waits for Apple's answer and writes the stapled app to the new path. It reads no password or key.

[Configuration and migration](docs/configuration.md) · [Pointer and motion rules](docs/interaction.md) · [Motion and arrival verification](docs/motion-checks.md) · [Room, EQ and sync verification](docs/room-checks.md) · [Audio measurements](docs/acceptance.md) · [Desktop verification](docs/desktop-checks.md)
