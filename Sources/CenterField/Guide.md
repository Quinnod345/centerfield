# CenterField User Guide

## Your first mix

Start with a sound you know and one place to hear it. A cable carries audio from left to right.

### Play one app through your speakers

1. Turn your speakers down. Open a music app and play a track.
2. Click + next to Sources and choose the app. If you see it in Quick Add, drag it straight to your speakers.
3. Click the speaker socket on the right. If the speakers aren’t there, click + next to Outputs and choose them.
4. Click Start audio. Allow audio capture if macOS asks. Look for movement under the app and the speakers.
5. Click the cable’s dB label. Lower the fader, then double-click it to return to 0 dB.

### Keep the mix

Click the scene name at the top, give this layout a name and choose Save scene. You can now experiment and return to it later.

> Stop audio before changing equipment. Closing the desk keeps audio running by default. Quitting stops it.

## Apps and devices

A source is a sound you can connect. It can feed several outputs, each at its own level.

### Pick what to capture

- System audio includes apps without their own connected paths. A recognized app with a separate connection leaves the system mix, even if you mute that cable.
- An application captures that app’s audio processes. Use Choose application… to find an unlisted app in Applications. Open the app to hear it.
- An audio device brings in a microphone or interface. Use headphones if you’re monitoring a live microphone in the same room.
- Test signals are steady tones at −36 dBFS. Start with a low listening volume and disconnect the tone before sharing a mix.

### Find an app again

Search by name in Add source. Sources already on the desk stay out of this list. Click their existing socket to add another connection. Use the right-click menu to remove a source and all its paths.

> For a private call, add only the apps you intend to share. System audio can include notifications and the caller’s voice.

## Connect and trace

Each cable is an independent path. Follow a sound from the source socket to its output, including any return from a Mac input.

### Make a connection

1. Pause on a source socket. A dotted ring marks each output that can take a cable. Drag the socket or the whole source and release when the output lights up.
2. For a click-only alternative, click the first socket and then the destination. Press Escape to cancel.
3. Click the cable or its level to expose the fader. Click an empty area to close it.

Quick Add waits for you to finish the connection. Dropping a shortcut on empty space or cancelling the name of a new Mac input leaves the desk unchanged. If you see a crossed socket, check the message above the cables. That path may already exist or feed back into the same device.

### Follow a sound

Rest the pointer on a cable to see its two ends and read its level or status at the top of the desk. Move away to see the previous selection. This works with audio stopped.

Click a source to highlight the outputs it feeds. Click an output to follow every incoming connection. Tab cycles through cables. When no destination is selected, the connection count opens the list of paths.

### Remove or reset a path

Select a cable and press Delete to disconnect it. Reset path in the cable’s options keeps both ends and restores the default gain, filter, mapping and mute state. Undo works for either action.

A desk can contain 16 sources, 8 outputs and 64 paths. A Mac input can feed a physical monitor. CenterField blocks paths back into the same device.

## Create a Mac input

A Mac input combines the sounds you connect into one stereo source that other apps can select as a microphone.

### Make the input

1. Drag an app socket to New Mac input or press ⌘I.
2. Give the input a unique name, such as Presentation. Use up to 64 characters.
3. Connect any other sources to the same input. Set their levels independently.
4. Start audio. In the receiving app, open the microphone or input selector and choose Presentation.

### Listen locally

Open the Mac input’s Output mix and choose a device under Monitor on. A new cable feeds that device. Set its level separately. Sending an app to a Mac input alone keeps the app’s ordinary playback.

> The input exists while audio runs. Choose it inside the receiving app. It can’t be the system-wide default. Renaming preserves its device identity, while deleting and recreating it gives it a new one.

## Share audio on a call

Give the caller your microphone and the app you want to share. Keep the caller’s return out of that mix.

### Build the outgoing mix

1. Create a Mac input named Call mix. Connect the microphone and the presentation app to it.
2. Leave the calling app and System audio out of Call mix. Set the calling app’s speakers to your headphones.
3. Start audio. Choose Call mix as the microphone in the calling app.
4. Speak and play a short clip. Watch the Call mix meters. Use the two cable faders to balance speech and playback.

### Before joining

Make a short local test recording. Check that your voice is clear, the clip is audible and private app sounds are absent. If the calling app suppresses the clip, check its noise suppression and music options.

> Monitoring all of Call mix also plays your microphone back to you. To hear just the presentation, send only that app to your headphones.

## Record a mix

CenterField supplies the audio. Your recording or streaming app writes the file or sends the stream.

### Record an app and a microphone

1. Connect both sources to a new Mac input named Recording.
2. Open its Output mix and select Signal. Start audio and check both channels while you speak.
3. Choose Recording as the input in the recorder. Grant the recorder microphone access if requested.
4. Record ten seconds. Stop the recording, play the file back and check the balance before the full take.

### Monitor only once

If you already hear the mix through CenterField, turn off software monitoring in the recording app. Keep the recorder’s own playback out of Recording.

> Finish the take before stopping audio or recalling a scene that removes the input. Either action can disconnect the recorder.

## Listen on headphones

Audition one part of the mix without changing the signal sent to a Mac input or another monitor.

### Choose where to listen

Open Headphone listen at the lower left or use Settings → Headphones. Select the device your headphones are plugged into. This replaces that device’s mix while you listen. Choosing speakers plays the cue in the room.

### Compare three points

1. Start audio. Drag the headphones onto a source to hear the original sound.
2. Move onto a cable to hear its gain, mute, filter and channel assignments.
3. Move onto an output to hear the combined mix after output processing. Release to return to the monitor.

### Keep listening

Hold Option as you release to keep the cue. You can also select a source, path or output and press L. Press Escape to return. The small dial beside the headphones sets the cue level. Double-click to reset it to −12 dB.

> A multichannel cue is folded into stereo. Use the individual speaker tests to check physical channel order.

## Connect an AirPlay speaker

Play one cable through a wireless receiver, or include it with wired speakers in a Listening Room. Start with the volume low.

### Connect the receiver

1. Wake the speaker and check that this Mac can reach it on the network. Open Add Output with ⌘O, or open Listening Room with ⌘R.
2. If the receiver already appears as an audio output, choose it. If it offers Connect, click it and allow time for the receiver to wake up.
3. If it’s missing, click Find speakers. Allow Local Network access if prompted. The search listens for AirPlay announcements for one minute. Stop search leaves existing connections alone.
4. A speaker under Nearby still needs an audio connection. Click its name to open Sound, choose the speaker there and follow any pairing instructions. You can also use Control Center → Sound without searching.
5. Back in CenterField, choose the connected output, patch a source and start audio. Refresh devices if the output is slow to appear. In a room, review positions and click Apply room first.

### Check the audio path

The receiver has to appear as an audio output on the Mac. Some receivers and groups share one system route. If macOS offers only a stereo pair, you can adjust that pair here. The speakers inside the group are controlled by the receiver.

Choosing a system output can also move playback from other apps. If the same music plays twice, check the original app and the cables reaching the receiver.

> Wireless audio can arrive well after a wired speaker. An AirPlay speaker settles on a new delay each time it connects. A room measured with a microphone follows that change by itself. Measure again after changing which receiver or group the Mac plays to. For a live microphone, monitor on wired headphones.

## Build a listening room

A room tells CenterField which physical channel plays each part of a soundtrack. A single receiver and several separate outputs share the same map.

### Lay out the speakers

1. Press ⌘R. Choose a source. All desktop audio combines System audio with the applications already on the desk. It leaves out microphones, test signals and Mac inputs.
2. Select the outputs on the left. Choose the layout that matches your seats and speakers. Everywhere sends the same stereo mix to each output. A single assigned channel on an output gets a mono mix.
3. Click Auto map to make a fresh proposal. The plan uses speaker labels, channel order and names. For each position, check the output and physical channel on the right. Empty positions are silent.
4. Lower the receiver volume, pause other playback and click Test speaker. Listen for two notes. If left comes from the right, drag one speaker onto the other to swap them. You can also select a position and choose a physical channel.
5. Check Timing, then click Apply room or press ⌘Return. Start audio on the desk. Save a scene to keep this setup.

If a new pair fits the room, a suggestion appears beside Layout. For example, add a ceiling pair to a 5.1 receiver and hover over Try 5.1.2 to see the new positions. Click the suggestion to edit the draft. Undo restores the previous layout.

### Choose what a stereo track does

Fill from stereo adds a center, quieter surrounds and height channels where the layout calls for them. The sub gets a low-passed copy. Derived sub low-pass sets its upper edge. If your receiver already expands stereo, switch this off to avoid doing it twice.

For a discrete surround track, choose the matching source layout on the desk. Height positions play individual channels or a stereo fill. They do not decode object audio.

### Recover a changed receiver

CenterField follows device identity and channel labels when the order changes. If labels disappear or a numbered channel gets a different label, check the device first. Choose Use channel numbers to test the existing order in the draft. Confirm every position before applying. Two identical unlabelled channels can’t be distinguished by name.

If the same receiver comes back with a new identity, select the disconnected output on the left and choose Reconnect. Choose the receiver from the list. By position follows the labels, including on a wider layout that has all the old positions. By number keeps the same channel numbers when labels are unavailable. Reconnect preserves the cables, controls, EQ, sends and timing. Check the map and measure again before applying.

If Reconnect is missing, the original output may still be connected, its replacement may already be in use or the new layout may have fewer positions. Save a scene before removing any output.

If the receiver still reports the old order but the speakers sound wrong, open Measure. A room with remembered speaker positions can check for swaps using the same microphone at the same seat.

> Undo works inside the draft. Apply room makes one desk edit. Room options → Remove room removes the cables the room added and restores the earlier cable maps. It keeps output timing and EQ.

## Sync speaker timing

When the same kick drum sounds twice, delay the earlier speaker until both hits arrive together.

### Start with the device estimates

1. Press ⌘R and assign the speakers. Open Timing and click Auto sync.
2. Original shows the delay each device reports. With delay shows where the signal should land after the correction. The estimated spread is the gap between the first and last corrected arrivals.
3. Review the delays and click Apply room. If the device gives an unreliable estimate, use Measure or set the delay by hand.

### Read the result

If the left speaker takes 12 ms and the right takes 32 ms, the left needs 20 ms of delay. Adding the same delay to both moves the whole mix later. It won’t change their alignment.

The room keeps the devices on a common clock while they play. If every channel uses Auto sync, the estimates update together when all the devices reconnect and report reliable delays. Manual edits and microphone measurements stay fixed, with one exception: a measured AirPlay speaker moves with the delay it reports, so the room stays in step when it reconnects. Measure after changing the output mode, moving speakers or regrouping wireless devices.

### Adjust one channel

Drag a delay or trim value to adjust it. Delay and trim affect all cables using that physical channel. Reset timing clears the corrections and readings for the assigned speakers. Apply room to hear the change.

> Sync waits for the slowest speaker. This can put the whole room behind a video. For lip sync, use your player’s video delay if available or leave out the slowest output.

## Measure at your seat

Use a microphone to compare when sound actually arrives and how loud each speaker is at one listening position.

### Before playing anything

1. In Listening Room, test the assignments in Layout. A microphone at one point can compare arrival times and levels, but it can’t tell left from right.
2. Stop desk audio and pause music, calls and recordings. Set a low listening volume. Place the microphone at ear height at your usual seat. Turn off noise suppression, automatic gain and input monitoring if you can.
3. Open Measure. Choose the physical microphone and its input channel. Keep the room quiet and the microphone still.
4. Check the estimated time, then click Play sweeps and measure. Allow microphone access if macOS asks. Each speaker plays two short sweeps. A speaker the microphone can barely hear, such as one in another room, is then swept again several times and louder. Its timing is kept only when those sweeps agree, and its level is left out so the speakers beside you aren’t turned down to match it. Stay still until the countdown ends. Press Escape or click Cancel measurement to stop.
5. Review Timing. Apply room only when the readings make sense. Restart desk audio to hear the result.

### Check for swapped cables

1. Start with a layout you have verified by ear. Turn on Remember speaker positions before measuring. Apply room to save a compact pattern of the early echoes from each eligible speaker.
2. When you reconnect the receiver, place the same microphone in the same spot, facing the same way. Even turning it a little can change the pattern. CenterField looks for the original microphone and channel, following the label if the input order changes. If you choose a different microphone, you can still measure timing and level. Click Play sweeps and measure again to compare the speakers. Each output needs at least two full-range speakers for this check. Check the subwoofer separately by ear.
3. If Possible swap appears, review the old and proposed channel numbers. Hover over a row to find its position. Hover over Use new order to compare the whole plan.
4. Choose Keep current order to keep your assignments, or Use new order to move the speaker controls, EQ, sends and channel assignments together in the draft. Test each speaker before clicking Apply room.

Moving the microphone, furniture or speakers can change the echoes. If the readings are too similar or the room has changed, check the positions by ear. To start over, choose Room options → Forget speaker patterns and apply the room. Saved scenes keep their own copies. Replace those scenes if you want to remove their patterns too.

### Check the result before applying

Keep the microphone still. With two or more speakers assigned, return to Measure and choose Play sweeps to check sync. This plays a fresh test with the current delays and trims. It skips the music, EQ and channel sends.

Timing now shows the measured difference between the first and last arrivals. The check leaves the corrections alone. Edit a delay, change a speaker or close the room and the check clears. Measure again if the difference is still too large.

### What the correction changes

CenterField compares both sweeps and checks the signal against noise and reflections. It delays earlier speakers and turns louder full-range channels down toward the quietest. The subwoofer keeps a separate level because it uses a different frequency range.

If a reading fails, the existing corrections stay in place. Check the selected input, mute switches and wiring. Move the microphone away from walls. Lower the volume if the signal clipped, or bring it up a little if it was too quiet.

> The recording stays in memory on this Mac and is discarded after analysis. The desk saves the readings and corrections. Remember speaker positions also saves a pattern of relative echo strengths and a code for the microphone channel.

## Watch the replay

See and hear when each speaker reaches your seat, slowed down far enough to follow.

### Play it

1. Press ⌘R, open Timing and click Replay. It needs at least two assigned speakers, each with an arrival time from a measurement or a device estimate.
2. One ring leaves each speaker and lands on the seat when that speaker's sound arrives. Original plays first and shows the room before any delay. With delay follows and shows the same room with its delays.
3. Click Original or With delay to play that take, or Play again to repeat it. Click Timing or press Esc to go back to the list.

After Play sweeps and measure, the replay starts by itself with what the microphone just heard.

### Read it

The number at the top is the time between the first and the last speaker at your seat. Beside it is how much the replay is slowed. Both takes use the same speed, so you can compare them. The strip under the room marks each landing on one time line.

Rings that land one after another are speakers out of step. When With delay lands them within a millisecond, one ring closes around the seat, a lock appears beside the number and the trackpad ticks once.

### Hear it

With desk audio stopped, each speaker plays a short tick timed to reach your seat when its ring does. The gaps you hear are slowed by the same amount as the picture. Set a low listening volume first.

While desk audio is playing, the replay stays silent and shows the picture only. Stop audio and click Play again to hear the ticks. A wireless speaker can take a few seconds to play its first tick.

### What it leaves alone

The replay changes nothing in the room. Editing a delay, changing a speaker or leaving Timing ends it. Click Apply room when the timing looks right.

> The replay plays arrival times the room already has. It doesn't listen through the microphone and records nothing.

## Levels and filters

Click a cable to set its gain or remove low frequencies. Other paths from the same source keep their own settings.

### Set the level

Drag the metal fader left for less sound or right for more. At 0 dB the path has unity gain. The left stop is silence. Double-click the fader to reset it. The speaker button mutes a cable without losing its level.

For a quick adjustment, drag the dB label on a closed cable sideways. A fader shows where a click will land and marks the old value as you drag. Hold Shift before starting a drag on a label, fader or dial to make smaller changes. Press Escape before releasing to cancel. After release, one Undo restores the starting value.

The ↑ and ↓ keys change a selected cable by 1 dB by default. Choose a smaller or larger step in Settings → General.

### Cut low rumble

Open Filter. Choose a frequency or drag the curve. Off passes the full signal. A higher cutoff removes more of the low end.

### Check the result

Listen to the source, then the cable. If the sound gets thin, lower the cutoff. If loud passages distort, lower the incoming faders and check Signal on the output.

## Tune a high-pass filter

A high-pass filter lets the highs through and turns down the lows. On a send it changes only the copy. The source channel keeps its original sound.

### Open the curve

1. Open Output mix → Sends. Click a send’s small curve or frequency. You can also drag the small curve for a quick change.
2. Drag the orange point left to keep more bass, or right to cut more. A dashed line marks your starting curve while you drag.
3. Move over the graph to read the change in dB at any frequency. The curve shows the effect of this filter alone. It stays useful with audio stopped.

### Dial it in

Rest on a frequency button to compare the dashed curve with the solid one. Click to apply it or move away to keep the current sound. A crossed speaker means this route is silent. You can still set its cutoff.

Click the frequency, type a number and press Return. Use the plus and minus controls for 1 Hz changes. With the graph in focus, the arrow keys change 1 Hz and Shift changes 10 Hz per press. Hold Shift as you start a drag for finer control.

Switch High-pass off to compare. Switch it back on to restore the cutoff during this session. Press Space with the graph in focus for the same comparison. Press Escape during a drag to cancel it. Undo reverses a whole drag after you release.

### Read the slope

The point sits about 6 dB down. Farther below the cutoff the level falls by about 24 dB per octave. At a 100 Hz cutoff, a 50 Hz tone drops by about 25 dB, while a 200 Hz tone loses about half a decibel.

### Choose where to cut

A send accepts up to 250 Hz. The center bass filter under Mix accepts up to 300 Hz and acts on the combined center channel. Filter on a cable accepts up to 2,000 Hz and affects every channel on that cable.

> A filter only reduces the lows on its own route. It doesn’t redirect bass to the subwoofer.

## Edit an EQ curve

Select a source, cable or output and press ⌘E. The selector above the graph tells you exactly where you’re working. Every channel and send has its own EQ too.

### Choose where to listen

- Input channel tunes one channel before it joins the rest of the source. Use the selector to give two microphones on one interface separate curves.
- Source changes the sound everywhere the source goes.
- Path affects just one cable. Use this to soften an app in your headphones while keeping its recording bright.
- Send shapes only the copy going to another channel. Open Output mix → Sends and click EQ on its row.
- Output shapes the whole destination.
- Channel changes one speaker. Open Output mix → Channels and click EQ beside the channel you want.

### Shape the curve

1. Pick a numbered band below the graph, or drag its point. Move left or right for frequency and up or down for gain. Hold Shift for fine movement. Hold Option to adjust Q.
2. A bell affects a range around a frequency. Higher Q makes that range narrower. Shelves raise or lower a whole end of the spectrum. Low cut, high cut, notch and band pass remove parts of the signal.
3. Double-click a point to switch that band off or on. Use the values below the graph to set the frequency, gain and Q precisely. Shapes without gain leave that control unavailable.
4. Watch the spectrum while the desk plays. Reduce the preamp if boosts make the sound harsh or the output peaks reach zero. Compare with Bypass at a similar loudness.

### Keep the good take

Copy EQ and Paste EQ transfer the curve between targets inside CenterField. Save stores a named curve for later. Reset EQ returns the current target to flat. Undo restores the previous edit.

> Bypass affects this EQ only. A cable or send’s high-pass filter and the center bass filter have their own controls and stay in place.

## Find the right sound

Open Equalizer and start with the suggestions beside the curve. Move over a preset to preview its shape and read the reason for it. Click to hear it. Undo brings back your previous curve.

### Narrow the list

Use the filter beside search to choose a group, show Saved or switch to Suggested and saved. Search across the library or choose Show all presets to get back to the full list. Save your own settings with a unique name. Right-click a saved curve to remove it.

### Teach CenterField your preferences

Suggestions use the selected part of the mix, app or device name and speaker role. A local model ranks factory curves for that context. For example, a call microphone and a subwoofer get different starting points. The suggestions never change your mix on their own.

In Settings → Presets, Learn from my preset choices lets recent selections influence the order on this Mac. Turn it off to use context alone. Clear choices forgets the history and keeps your saved curves. No audio is recorded for recommendations.

### Save a curve or a mix

Save in Equalizer keeps the bands and preamp for use anywhere. An output mix also keeps speaker controls and sends. Save a scene to recall an entire desk, including the room, connections and their EQ.

## Map channels

Open a cable’s Auto or Custom control to decide which input channels reach each output channel.

### Read the matrix

Columns are the incoming channels. Rows are the output speakers. A lit socket connects the column to the row. Point at a socket to highlight both labels. The line below the grid says what a click would do. Click a socket to add or remove the assignment. Multiple inputs can reach one output.

### Return to automatic mapping

Auto sends mono to both front speakers and stereo to the front pair. Matching multichannel layouts follow speaker roles where available, then channel numbers. A room uses its own speaker plan. A mono destination accepts up to the first two source channels.

> An empty custom map is silent. Select Auto to recover the normal routing.

### Capture surround audio

Choose the matching multichannel output as the Mac’s default audio output first. Right-click the application or System audio source and choose the device layout. Changing the source layout resets individual input channel curves and the channel assignments on its cables. Save a scene first. The whole source EQ stays in place. Use Stereo mixdown when that device is unavailable.

## Shape an output

Select the output and open Output mix. The Mix tab changes everything feeding that destination. The cable faders still set the balance between sources.

### Stereo

Front level changes the original left and right signal. Dialogue focus adds the sound shared by both channels to each side. Start low and compare with zero. A wide stereo recording can sound narrower as focus rises.

### Surround

Center send adds a blend of the fronts to a mapped center speaker. Keep the original center channel on to retain dialogue already present there. Center bass filter reduces low frequencies on that channel. Set the filter to Off for full range.

### Leave headroom

The limiter caps output samples at full scale. If the sound is harsh, lower the incoming levels. The limiter can’t repair distortion already present in a source.

> To change one app without affecting everything else at this output, select its cable instead.

## Choose a preset

Open Output mix and click the preset control beside the tabs. A checkmark shows a matching mix. The name changes back to Presets when you change a setting and the mix no longer matches.

Move over a choice or use the arrow keys to see what it would change. Check the note below the list before replacing sends. Browsing leaves playback alone. Click or press Return to apply, or press Escape to close the list.

### Start from a factory mix

- Flat restores the front level and removes added focus, trims and sends.
- Center Boost emphasizes the center most strongly.
- Dialogue favors speech with a smaller lift.
- Night reduces front level and lowers bass and surrounds on mapped receivers.
- Rear Air adds low-level copies to the surround pair.
- Front Wash spreads more of the front pair across the surrounds.

### Compare on your own speakers

The top section suggests mixes for the source and available speakers. EQ only changes the curve across the output and keeps all sends and trims. Look under More mixes or choose Output → Apply Preset in the menu bar to reach other compatible choices. Rear Air and Front Wash require a surround pair.

- Screening room puts dedicated curves on front, center, surround, height and bass channels. Quiet floor reduces low vibration. Overhead detail and Soft rears work with the matching speakers in your layout.
- Orchestra, Play by play and Live session keep discrete channels and shape the mix for scores, sports and acoustic recordings.
- On stereo, try Bookshelf on a small pair, Near field for desk monitors or After hours for a quieter mix. Singer’s cue and Video call focus on voices.

Full factory mixes replace output, channel and send EQ, trims, solos, mutes and sends. They retain the original center, enable the limiter and keep room timing and calibration levels. Use Undo to get the previous mix back.

> Your saved output mixes keep their original channel count. Applying a surround mix to stereo skips channels that don’t fit and leaves the saved version intact.

## Check your speakers

Use Channels in Output mix to test your wiring and balance the speakers on one physical output.

### Confirm the speaker order

1. Lower the receiver volume and pause other playback. The test tone can play even when desk audio is stopped.
2. Click the play button on one row. Two short notes play on just that physical channel. Click again to stop it early.
3. Confirm that the speaker matches its label. Repeat for each channel, including the center and subwoofer.

### Balance the room

Move a channel fader to trim it. M mutes that speaker. S solos it. You can solo a pair together. When any channels are soloed, the others go quiet. Clear solos before judging the full mix.

The reset arrow restores one trim and clears its mute and solo. Reset all restores every channel on this output. Neither action removes sends.

> If a speaker and its label disagree, press ⌘R. Check the physical channels in Layout, then drag two speakers to swap them.

## Add channel sends

Sends copy one channel to another on the same output. The original stays in place.

### Add one copy

1. Open Output mix → Sends. Choose the source channel on the left and a different destination on the right.
2. Click Add send. A new copy starts at −18 dB.
3. Adjust the gain. Click the little curve to tune the high-pass filter. Click EQ for a full curve on the copy. Use the send switch to compare the result without losing either setting. The minus button removes the send.

### Route a group

Quick route appears when the device has the required speaker roles. It can copy the front pair to surrounds, surrounds to fronts or center to both fronts. Front-to-surround copies start with a 100 Hz filter. Existing sends keep their values.

> Sends take a copy before the other sends are added. A second send won’t forward the first one. Each output can have up to 48 sends.

## Read the meters

The desk shows where sound is moving. Output mix → Signal gives you a closer look at one destination.

### Follow the level

Watch the source first, then the destination. The channel meters report peaks in dBFS. Zero is full scale. A reading of −∞ means no measured signal. If a channel keeps reaching zero, turn its sources down.

### Check the device

The mixer runs at 48 kHz. A physical device can use a different rate. The panel shows both when the device reports its rate. The frame count advances as the audio path runs.

### Diagnose interruptions

Late blocks indicate missed timing. An underrun means a reader needed audio before it arrived. An overrun means buffered audio couldn’t be kept. These counters cover all active devices. If they keep rising, reduce the load on the Mac, check device connections and restart audio between takes.

> A moving meter on a Mac input confirms sound in CenterField. Check the receiving app’s own meter to confirm it selected that input.

## Scenes and output mixes

A scene remembers the entire desk. An output mix changes the settings of just one destination.

### Save a scene

1. Click the name at the top of the desk or press ⌘S.
2. Enter a name and click Save scene. Sources, outputs, cables, room assignments, timing, EQ, channel settings and the headphone device and level are included.
3. Click a saved scene to recall it. A dot beside the name means you’ve changed the working mix.

### Update a scene

Use the scene’s options button to update it from the current desk or remove it. Saving under a new name lets you keep both versions. Undo can restore a removed scene during this session.

### Apply one output mix

Select an output before opening Scenes. Under Output mixes, click a saved mix. This is where speaker presets from older releases appear. The rest of your connections stay in place.

> Recalling a full scene can remove a published input. Finish recordings first. The working desk saves automatically, separately from your named scenes.

## Settings

Press ⌘, or choose CenterField → Settings. Changes take effect immediately.

### General

Keep the CenterField icon in the menu bar for routing controls while another app is open. Turn off background playback if closing the desk should also stop audio and remove your published inputs. The keyboard gain step sets how much ↑ and ↓ change a cable.

### Desk

Quick Add shows suggested apps when there’s room. The grid and moving cable highlights can be switched off separately. Meters still show levels. Reduce Motion in macOS takes priority over animated cables.

### Headphones

Choose a monitor and set the listening level. These choices belong to the current layout. Selecting a new device can add a monitor to the desk. None clears the cue destination without removing the output.

### Presets

Choose whether the EQ list opens with just suggestions and saved curves. You can also stop learning from your picks or clear the list of recent choices.

> Restore defaults resets General, Desk and Presets on this Mac. It leaves saved scenes, devices, routing and headphone levels alone.

## Menu bar controls

Click the CenterField icon in the Mac menu bar to use the mixer while another app is in front. The status line reports whether audio is running.

### Work with the desk closed

Start or stop audio, check which paths are muted, switch scenes or stop listening. Show CenterField brings the routing window back. If the icon is hidden, click CenterField in the Dock and enable it in Settings → General.

### Find commands in the app

- Mix adds sources, outputs and Mac inputs. Open Scenes to save a layout.
- Connection selects a path, changes its level or mute, and resets or removes it.
- Output opens a selected mix or signal view and lets you apply a preset.
- Listen controls headphone audition. View changes the desk’s grid, suggestions and cable motion.

> When a sheet is open, finish that edit before changing another part of the desk. Help stays available while you work.

## Keyboard shortcuts

Use the shortcuts below in the desk. In a name or search field, ordinary typing and text editing take priority.

### Desk and audio

- ⌘1 | Show CenterField
- ⌘D | Start or stop audio
- ⌘N | Add a source
- ⌘O | Add an output
- ⌘I | Create a Mac input
- ⌘S | Save or recall a scene
- ⌘R | Open Listening Room
- ⌘Return | Apply a room draft
- ⌘E | Edit the selected EQ
- ⇧⌘M | Open Output mix
- ⇧⌘I | Inspect the output signal
- ⌥⌘L | Choose the headphone output
- ⌥⌘R | Refresh audio devices

### Connections

- Tab | Select the next cable
- ⇧Tab | Select the previous cable
- ↑ or ↓ | Raise or lower the cable level
- M | Mute or unmute the cable
- L | Listen to the selection or return
- ⌘. | Return to the monitor mix
- Esc | Close a picker, end listening or cancel a connection
- Delete | Disconnect the selected cable
- ⌘Z | Undo
- ⇧⌘Z | Redo

### Windows and help

- ⌘, | Open Settings
- ⌘/ | Show keyboard shortcuts
- ⇧⌘/ | Open CenterField Help
- ⌘F | Search the open guide
- ⌘[ or ⌘] | Go back or forward in Help
- ⌘W | Close the current window or sheet
- ⌘Q | Quit and stop routing

### While using a control

With keyboard navigation enabled, use ← and → on focused tabs and faders. In a picker use ↑ and ↓ to highlight an option, then Return to choose it. Double-click a fader or dial to reset its value.

## Audio permissions

macOS manages capture permissions for each app. CenterField never grants access on your behalf.

### System audio and applications

Connect the app or System audio and start audio. If macOS asks, allow system audio recording to use that source. If you previously declined, open System Settings → Privacy & Security and look for Screen & System Audio Recording or System Audio Recording Only.

### Microphones and audio interfaces

Connect an input device and start audio to request microphone access. Check Privacy & Security → Microphone if it was denied. Some interfaces with both input and output can trigger a microphone prompt during playback.

### Receiving app

Your recorder or call app needs its own microphone access to read a Mac input. Choose the input again in that app. If macOS asks you to relaunch an app, finish any recordings before quitting.

### Room measurement

Only start a measurement when you’re ready to play test sweeps. Choose a specific microphone in Listening Room → Measure. You can use Auto sync in Timing without a microphone.

### Local network

Find speakers uses Bonjour to look for nearby AirPlay receivers. CenterField discards the search results when the search ends. To change access, open System Settings → Privacy & Security → Local Network. An audio output already connected in Sound works without a search.

> For a quick test without capturing an app or microphone, connect one test signal to a monitor at low volume.

## No sound

Work from left to right to find the first place the signal stops.

### No movement at the source

Start audio and play something in the source app. Check its own mute and volume. A disconnected application must be open. Check capture access if the source is available but stays silent.

### Source moves but the output is quiet

1. Click the output to trace its incoming paths. Select the expected cable.
2. Clear mute, raise the gain from −∞ and choose Auto in Channel mapping.
3. Open Channels. Clear mutes and solos. Check the physical output volume.
4. Press Escape to end any held headphone cue. Check that you chose the correct monitor.

### CenterField shows sound but another app hears nothing

Select the named input in that app after starting audio. Check its microphone permission and mute button. If the device list is stale, reopen the app’s audio settings. A new input with an old name has a different identity.

## Echo or doubled sound

If the sound suddenly gets loud or starts feeding back, stop audio first. Lower the monitor volume before testing again.

### Two copies of the same sound

Click the monitor to trace incoming paths. A direct cable from the app and another from a Mac input containing that app add together. Mute one path. Also check whether the recorder is playing back its own input.

### A caller hears their own voice

Keep the calling app and System audio out of the microphone mix. Add only the microphone and the specific app you want to share. Listen to the call through headphones.

### A microphone picks up the speakers

Use headphones or remove the microphone’s path to the room speakers. A high-pass filter can reduce rumble, but it won’t break a feedback loop.

## Missing devices

CenterField remembers devices by identity. It keeps the layout when hardware is unplugged.

### A monitor says Disconnected

Reconnect the same device. Use Mix → Refresh Audio Devices. For an AirPlay receiver, check Control Center → Sound. For a changed channel order, open Listening Room and check the assignments. Select the old output and look for Reconnect. If the receiver now has fewer channels, restore its output mode or save a scene before replacing it.

### A Mac input is missing

Start audio and wait for the input to appear in the receiving app. Reopen its input list. CenterField leaves your default devices alone. Apps that only use the system default may not be able to select the input.

### A saved app is unavailable

Open the source app and play audio. For a multichannel app, reconnect the matching default output or right-click the source and select Stereo mixdown. The saved app stays separate from System audio.

## Save and restore

CenterField automatically saves the desk on this Mac. Audio and headphone audition always start off on launch.

### Keep a copy

1. Quit CenterField to finish saving.
2. In Finder, choose Go → Go to Folder. Enter ~/Library/Application Support/CenterField/.
3. Copy studio.json to a safe location. It contains the working mix, named scenes, imported output mixes and device profiles. It contains no recorded audio.

### Restore a saved desk

Quit CenterField first. Keep the current studio.json in a separate location before putting a known good copy in the folder. Open CenterField and check your devices before starting audio.

### After upgrading

The first launch imports earlier speaker settings from configuration.json if there’s no studio file. Leave that file in place for older releases. If CenterField reports that it can’t read the studio, it protects the existing file from automatic writes.

> General and Desk preferences are separate from studio.json. Undo history lasts for the current session.
