#pragma once

#include <stdint.h>
#include <stdbool.h>
#include <CoreAudio/CoreAudio.h>

#ifdef __cplusplus
extern "C" {
#endif

// Interleaved Float32. The block clock is independent of each HAL device clock.
enum { CFMaxInputs = 16, CFMaxOutputs = 8, CFMaxPaths = 64, CFMaxChannels = 32,
       CFMaxSends = 48, CFBlock = 256, CFSampleRate = 48000, CFProbeLead = CFSampleRate };
typedef struct CFStudio CFStudio;
typedef struct CFPlan CFPlan;
typedef struct CFPort CFPort;
typedef struct CFDriver CFDriver;

CFPlan *cf_plan(void);
void cf_plan_free(CFPlan *);
void cf_input(CFPlan *, int slot, int channels, float toneHz, float amplitude);
void cf_output(CFPlan *, int slot, uint64_t identity, int channels, int l, int r, int center,
               float dry, float focus, float cutoff, bool preserve, bool limit);
void cf_trim(CFPlan *, int slot, int channel, float gain);
void cf_send(CFPlan *, int slot, uint64_t identity, int from, int to, float gain, float cutoff);
// from >= CFMaxInputs reads an earlier output. This only permits acyclic routes.
void cf_path(CFPlan *, int slot, uint64_t identity, int from, int to, float gain, float cutoff);
void cf_map(CFPlan *, int slot, int sourceChannel, int destinationChannel, float scale);
// A connection arrives once: silent for `hold` mixer frames, then a raised
// cosine over CFArrivalRamp frames. Give each new connection a higher serial
// than any before it in the session. Serial zero never holds. A path keeps
// its serial through later commits, so fader and mute edits never repeat it.
enum { CFArrivalRamp = 960 };
void cf_arrival(CFPlan *, int slot, uint64_t serial, int hold);
void cf_bass(CFPlan *, int slot, int destinationChannel, float hz);
// Coefficients are normalized on the control queue. No coefficient design,
// allocation, or property queries on the mixer thread.
enum { CFEQBands = 8, CFDelayMax = CFSampleRate * 5 };
typedef struct CFCoefficients { double b0, b1, b2, a1, a2; } CFCoefficients;
// Stages 0...5 are source, path, output, send, output channel and input channel.
void cf_equalizer(CFPlan *, int stage, int slot, int channel, uint64_t owner, uint64_t revision,
                  float gain, const CFCoefficients *bands, int count);
void cf_timing(CFPlan *, int slot, int channel, uint64_t owner, int frames);
void cf_cue(CFPlan *, int output, int stage, int target, float gain);

CFStudio *cf_studio(void);
void cf_free(CFStudio *);
// Single control thread. A plan with new bindings returns only after the
// previous ports are no longer in use. Ordinary parameter edits never wait.
bool cf_commit(CFStudio *, const CFPlan *);
void cf_run(CFStudio *);
void cf_halt(CFStudio *);
// Offline render and the device mixer share this exact processing entry point.
float *cf_in_buffer(CFStudio *, int slot);
const float *cf_out_buffer(CFStudio *, int slot);
void cf_render(CFStudio *, int frames);
float cf_level(CFStudio *, int stage, int index, int channel);
uint64_t cf_blocks(CFStudio *);
uint64_t cf_late(CFStudio *);
bool cf_realtime(CFStudio *);
bool cf_spectrum(CFStudio *, int stage, int slot, int channel, uint32_t owner, float *db, int bins);
// A temporary measurement session has one capture stream and never routes
// the microphone to an output. Queue all segments before starting its clock.
// A faint speaker is swept several times, so a session holds more segments
// than a room has speakers.
enum { CFMaxProbes = 64 };
bool cf_probe_segment(CFStudio *, int output, int channel, int inputChannel,
                      const float *signal, int samples, int tail);
int cf_probe_position(CFStudio *);
int cf_probe_length(CFStudio *);
const float *cf_probe_result(CFStudio *, int segment);
// Read after halting a completed probe. The snapshot excludes callbacks
// draining a stopped mixer while the drivers close.
typedef struct CFProbeHealth { uint64_t underruns, overruns; } CFProbeHealth;
const CFProbeHealth *cf_probe_health(CFStudio *, bool input, int slot);
// A replay rig plays short ticks on chosen speaker channels at exact mixer
// frames. Each tick passes through the trim and delay line the program uses
// for that speaker, so what is heard is the room as it is tuned. Queue every
// tick before starting the clock. It opens no input and mixes nothing else.
enum { CFMaxTicks = 64 };
bool cf_tick(CFStudio *, int output, int channel, int frame, const float *signal, int samples);
int cf_tick_position(CFStudio *);
int cf_tick_length(CFStudio *);
// Offline only. Cross-correlate the known stimulus against the captured audio.
bool cf_correlate(const float *recording, int frames, const float *reference, int count, float *result);

// A port has exactly one writer and one reader. A shared port is inherited
// through an unlinked file descriptor. No audio is written to a named file.
// Frames a playback port keeps in hand before a device callback that asks
// for `need` source frames takes them. A callback may arrive just before the
// mixer wakes, so three mixer blocks sit beyond it to absorb the jitter. The
// desk adds this to the device's own delay, so a light lands with its sound.
static inline unsigned cf_playback_reserve(unsigned need) {
    unsigned target = need + 3 * CFBlock;
    if (target < 1024) target = 1024;
    return target > 12000 ? 12000 : target;
}
CFPort *cf_port(int channels, double sourceRate, double sinkRate, int descriptor, bool initialize);
void cf_port_free(CFPort *);
// Set only before starting a dedicated output. Plays once, then stays silent.
bool cf_identify(CFPort *, int channel, double rate, float amplitude);
// Configure an output before opening HAL. Both offsets are in mixer frames.
bool cf_room_clock(CFPort *, double guardFrames, double leadFrames);
// Reconstructed peaks between samples honor the sink's limiter setting.
void cf_limit_output(CFPort *, bool enabled);
int cf_write_at(CFPort *, const float *, int frames, uint64_t mixTick);
int cf_read_at(CFPort *, float *, int frames, uint64_t mixTick);
void cf_attach(CFPlan *, bool input, int slot, CFPort *);
int cf_write(CFPort *, const float *, int frames);
int cf_read(CFPort *, float *, int frames, bool clocked);
int cf_ready(CFPort *);
void cf_set_ready(CFPort *, int value);
uint64_t cf_underruns(CFPort *);
uint64_t cf_overruns(CFPort *);
uint64_t cf_frames(CFPort *);
float cf_peak(CFPort *);
CFDriver *cf_driver(CFPort *, AudioObjectID, bool input, int32_t *error);
void cf_driver_stop(CFDriver *);

#ifdef __cplusplus
}
#endif
