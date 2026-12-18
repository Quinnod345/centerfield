# Configuration and migration

Each Mac keeps its own layout in `~/Library/Application Support/CenterField/studio.json`. Edits save automatically with a short delay. Closing the window or quitting flushes pending changes. Writes use atomic replacement. Opening a saved mix and quitting without edits leaves the file alone.

## First launch after upgrading

With no studio file, CenterField reads the existing `configuration.json` in the same directory. It retains the original file for rollback. The previous selection becomes a set of source-to-output connections. A saved app that is closed stays assigned to that app. A saved output that is missing stays assigned to its device UID.

The original named scenes become **Output mixes**. They carry one device's speaker settings. Choose an output and apply a mix to it. Settings are aligned to the destination channel count, so a stereo edit leaves the saved surround mix intact. New **Saved scenes** include the whole layout.

## What the studio file contains

| Field | Contents |
| --- | --- |
| `field` | Sources, outputs, signal paths, EQ, speaker timing, the listening room, headphone device and cue level |
| `scenes` | Named snapshots of the full routing graph, including room assignments and any remembered speaker patterns |
| `mixes` | Portable speaker mixes imported from previous releases |
| `profiles` | Per-device mix, channel roles and timing keyed by device identity |
| `tones` | Custom EQ curves and recent preset choices for local recommendations |
| `version` | Document schema version |

The schema and validator live in [Field.swift](../Sources/CenterFieldCore/Field.swift). The room, timing, EQ and preset fields are optional. An older layout opens with its original high-pass filters, flat additional EQ and no added delay.

Connections keep stable endpoint IDs, gain, mute, high-pass frequency and optional channel assignments. Channel indexes in the file are zero-based. The interface displays them starting at one. A Mac input's device UID derives from the local user ID and the output's UUID. Renaming it keeps that identity. Deleting and recreating it creates a different device.

## Reconnecting a receiver

[Hardware.swift](../Sources/CenterFieldCore/Hardware.swift) resolves the current input and output devices. [SpeakerBinding.swift](../Sources/CenterFieldCore/SpeakerBinding.swift) moves settings and connections with unambiguous channel labels. A change to the order of devices in Audio MIDI Setup has no effect on the saved identity. A missing device, conflicting identity or incompatible channel count leaves the affected route offline. For wireless outputs, [WirelessAudio.swift](../Sources/CenterFieldCore/WirelessAudio.swift) also checks the receiver name and available route information. A generic route without an identifier can require selection again after relaunch.

If the device identity changed, open **Listening Room → Layout**, select the disconnected output and choose **Reconnect**. A replacement can have more channels if its labels cover every old position. For equally sized layouts without usable labels, check each channel by number. Test the speakers and measure timing again. **Apply room** moves the assignments, sends, EQ and controls together. You can undo this as one edit. For a smaller layout, restore the receiver’s original output mode or save a scene before replacing it.

## What stays on this Mac

The file contains no recorded audio, active capture, test tone playback state, momentary listen point, permission decisions or undo history. A test source in a saved layout stays idle until playback starts. Microphone recordings are discarded after analysis. Applied timing includes the readings behind the corrections. A new check of the corrected spread is temporary.

**Remember speaker positions** is optional. It stores a pattern of early reflections and a hash identifying the microphone channel. The input follows a complete channel label if one is available. For unlabelled inputs, the saved identity includes the device, channel number and channel count. If the original channel is missing or ambiguous, the app waits for a choice. Other inputs can still measure timing and level. **Room options → Forget speaker patterns** clears the draft reference. Apply the room to save the change. Replace or remove any scenes whose saved patterns you also want to clear.

**Settings → Presets** can pause learning or clear recent choices while keeping custom curves. Suggestions use context such as the type of source or speaker. [SoundAdvisor.swift](../Sources/CenterFieldCore/SoundAdvisor.swift) defines the stored choice fields and history limit. The preset model never needs a recording.

## Recovery

If an existing studio file cannot be decoded or validated, CenterField displays a save warning and protects that file against automatic overwrite. Quit before replacing or restoring a file. Keep a separate copy of the current studio when testing an older app. An older version may discard unfamiliar fields when saving. To roll back, use the studio saved with that version.
