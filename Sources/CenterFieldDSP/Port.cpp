#include "CenterFieldDSP.h"
#include <AudioToolbox/AudioToolbox.h>
#include <atomic>
#include <algorithm>
#include <cmath>
#include <cstring>
#include <new>
#include <vector>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>
#include "RoomClock.hpp"
#include "Resampler.hpp"

namespace {
constexpr uint64_t capacity = 16384, mask = capacity - 1;
constexpr int maxFrames = 8192;
static_assert(std::atomic<uint64_t>::is_always_lock_free && std::atomic<float>::is_always_lock_free);
struct alignas(64) Ring {
    alignas(64) std::atomic<uint64_t> head{0}, overruns{0};
    std::atomic<unsigned> quantum{0};
    alignas(64) std::atomic<uint64_t> tail{0}, underruns{0}, consumed{0};
    std::atomic<float> peak{0};
    std::atomic<int> ready{0};
    std::atomic<bool> limit{false};
    int channels;
};
}

struct CFPort {
    Ring *ring;
    size_t length;
    double ratio, fraction = 0, correction = 0, averageFill = 0;
    bool primed = false, deviceInput = false, deviceOutput = false;
    std::vector<float> identify{};
    size_t cursor = 0;
    int channel = 0;
    RoomClock clock{};
    RateKernel kernel{ratio};
    uint64_t history = 0;

    // Only the consumer moves the tail. Keep the entire left half of the
    // next interpolation window protected until the next read completes.
    void release(uint64_t oldest, uint64_t next, bool protect) {
        history = protect ? std::min(next - oldest, uint64_t(kernel.radius)) : 0;
        ring->tail.store(next - history, std::memory_order_release);
    }
    float *at(uint64_t frame) {
        return reinterpret_cast<float *>(ring + 1) + (frame & mask) * ring->channels;
    }
};
CFPort *cf_port(int channels, double sourceRate, double sinkRate, int fd, bool initialize) {
    if (channels < 1 || channels > CFMaxChannels || !std::isfinite(sourceRate) || !std::isfinite(sinkRate) ||
        sourceRate < 8000 || sinkRate < 8000 ||
        sourceRate > 384000 || sinkRate > 384000) return nullptr;
    size_t length = sizeof(Ring) + sizeof(float) * capacity * channels;
    if (fd >= 0) {
        if (initialize && ftruncate(fd, length)) return nullptr;
        struct stat info{};
        if (fstat(fd, &info) || info.st_size != off_t(length)) return nullptr;
    }
    void *base = mmap(nullptr, length, PROT_READ | PROT_WRITE, fd < 0 ? MAP_ANON | MAP_PRIVATE : MAP_SHARED, fd, 0);
    if (base == MAP_FAILED) return nullptr;
    auto *ring = static_cast<Ring *>(base);
    if (initialize) {
        memset(base, 0, length);
        new (ring) Ring{};
        ring->channels = channels;
    }
    if (ring->channels != channels) { munmap(base, length); return nullptr; }
    try { return new CFPort{ring, length, sourceRate / sinkRate}; }
    catch (...) { munmap(base, length); return nullptr; }
}
void cf_port_free(CFPort *port) {
    if (port) { munmap(port->ring, port->length); delete port; }
}
int cf_write(CFPort *p, const float *in, int n) {
    auto &r = *p->ring;
    const auto start = r.head.load(std::memory_order_relaxed);
    if (n < 1 || start + n - r.tail.load(std::memory_order_acquire) > capacity) {
        r.overruns.fetch_add(1, std::memory_order_relaxed);
        return 0;
    }
    const int first = std::min(n, int(capacity - (start & mask)));
    const int bytes = r.channels * sizeof(float);
    memcpy(p->at(start), in, first * bytes);
    if (first != n) memcpy(p->at(0), in + first * r.channels, (n - first) * bytes);
    r.quantum.store(n, std::memory_order_relaxed);
    r.head.store(start + n, std::memory_order_release);
    return n;
}
bool cf_room_clock(CFPort *p, double guardFrames, double leadFrames) {
    if (!p || p->deviceInput || p->deviceOutput || !p->identify.empty() ||
        !(guardFrames >= 1024 && guardFrames <= 12000) || !(leadFrames >= 0 && leadFrames < 480000))
        return false;
    p->clock.configure(guardFrames, leadFrames);
    return true;
}
void cf_limit_output(CFPort *p, bool enabled) {
    p->ring->limit.store(enabled, std::memory_order_relaxed);
}
int cf_write_at(CFPort *p, const float *data, int n, uint64_t tick) {
    if (p->clock.guard) p->clock.stamp(tick, p->ring->head.load(std::memory_order_relaxed));
    return cf_write(p, data, n);
}
bool cf_identify(CFPort *p, int channel, double rate, float amplitude) {
    if (!p || channel < 0 || channel >= p->ring->channels || !p->identify.empty() ||
        !(rate >= 8000 && rate <= 384000) || !(amplitude > 0 && amplitude <= 0.045f)) return false;
    // Two windowed pulses, slightly different pitches, with energy in both
    // the subwoofer and main speaker ranges. Never depend on a UI timer to end.
    p->channel = channel;
    try { p->identify.resize(size_t(rate * 1.1), 0.f); }
    catch (...) { return false; }
    for (size_t i = 0; i < p->identify.size(); ++i) {
        const double t = i / rate - .075;
        const bool second = t >= .44;
        const double x = t - (second ? .44 : 0.);
        if (x < 0 || x >= .36) continue;
        const double env = .5 - .5 * std::cos(x * 2 * M_PI / .36);
        p->identify[i] = float(amplitude * env * (.54 * std::sin(2 * M_PI * 70 * x) +
                               .46 * std::sin(2 * M_PI * (second ? 660 : 495) * x)));
    }
    return true;
}
int cf_read(CFPort *p, float *out, int n, bool clocked) {
    auto &r = *p->ring;
    const int channels = r.channels;
    if (!p->identify.empty() && n > 0) {
        std::fill_n(out, n * channels, 0.f);
        const auto count = std::min(size_t(n), p->identify.size() - p->cursor);
        for (size_t i = 0; i < count; ++i)
            out[i * channels + p->channel] = p->identify[p->cursor++];
        return n;
    }
    const auto oldest = r.tail.load(std::memory_order_relaxed);
    auto start = oldest + p->history;
    auto available = r.head.load(std::memory_order_acquire) - start;
    double step = p->ratio;
    if (clocked) {
        // Allow HAL devices to negotiate different periods and sample rates.
        // Track long-term drift, ignoring normal block-sized arrival jitter.
        const unsigned need = unsigned(std::ceil(n * step)) + 1;
        const unsigned quantum = r.quantum.load(std::memory_order_relaxed);
        // Capture starts on a device boundary. Reserve room for an entire
        // input callback plus scheduling slack, even when the mixer requests
        // much smaller blocks. Playback already knows its callback size.
        const unsigned packet = p->deviceInput ? quantum : 0;
        const unsigned target = p->deviceOutput ? cf_playback_reserve(need)
            : std::min(12000U, std::max(1024U, std::max(need, packet) + 512));
        if (!p->primed && available < target) {
            std::fill_n(out, n * channels, 0.f);
            r.peak.store(0, std::memory_order_relaxed);
            return 0;
        }
        // Prime once, or resync after a suspended device has filled the ring.
        if (!p->primed || available > std::max(4096U, target * 3)) {
            if (p->primed) r.overruns.fetch_add(1, std::memory_order_relaxed);
            start += available - target;
            available = target;
            p->fraction = 0;
            p->correction = 0;
            p->averageFill = target;
            p->primed = true;
        }
        // A 1024-frame callback feeding 256-frame blocks creates a sawtooth
        // even with identical clocks. Follow persistent drift only. The quiet
        // band reserves more room for bursts than for approaching starvation.
        const double weight = std::min(1., n * step / 24000.);
        p->averageFill += weight * (double(available) - p->averageFill);
        // Depending on callback phase the mean can lie on either side of
        // the initial fill by up to half a producer packet, with zero drift.
        const double low = target - std::max(quantum / 2., target > need + 640 ? 256. : 128.);
        const double high = target + std::max(896., quantum / 2.);
        const double error = p->averageFill - std::clamp(p->averageFill, low, high);
        const double adjust = std::clamp(error / 750000., -.0005, .0005);
        p->correction += weight * (adjust - p->correction);
        step *= 1 + p->correction;
    }
    float peak = 0;
    int count = 0;
    const bool limit = r.limit.load(std::memory_order_relaxed);
    double pos = p->fraction;
    for (; count < n; ++count) {
        const auto index = uint64_t(pos);
        const double mix = pos - index;
        if (index >= available) break;
        if (clocked) {
            if (!p->kernel.direct(mix) && index + p->kernel.radius >= available) break;
            p->kernel.interpolate(start + index, mix, oldest, mask, channels, out, [p](uint64_t i) { return p->at(i); });
        } else {
            // Offline capture reads may drain a port down to its final frame.
            if (mix && index + 1 >= available) break;
            const auto *a = p->at(start + index);
            const auto *b = mix == 0 ? a : p->at(start + index + 1);
            for (int c = 0; c < channels; ++c) out[c] = a[c] + (b[c] - a[c]) * float(mix);
        }
        for (int c = 0; c < channels; ++c) {
            if (limit) out[c] = std::clamp(out[c], -1.f, 1.f);
            peak = std::max(peak, std::abs(out[c]));
        }
        out += channels;
        pos += step;
    }
    const auto used = std::min(available, uint64_t(pos));
    p->fraction = pos - used;
    if (count < n) {
        std::fill_n(out, (n - count) * channels, 0.f);
        if (clocked) {
            r.underruns.fetch_add(1, std::memory_order_relaxed);
            p->primed = false; p->fraction = 0;
        }
    }
    p->release(oldest, start + used, clocked);
    r.consumed.fetch_add(count, std::memory_order_relaxed);
    r.peak.store(peak, std::memory_order_relaxed);
    return count;
}
int cf_ready(CFPort *p) { return p->ring->ready.load(); }
void cf_set_ready(CFPort *p, int value) { p->ring->ready.store(value); }
uint64_t cf_underruns(CFPort *p) { return p->ring->underruns.load(); }
uint64_t cf_overruns(CFPort *p) { return p->ring->overruns.load(); }
uint64_t cf_frames(CFPort *p) { return p->ring->consumed.load(); }
float cf_peak(CFPort *p) { return p->ring->peak.load(); }

static int readTimeline(CFPort *p, float *out, int frames, double desired, double scalar) {
    auto &r = *p->ring;
    auto &clock = p->clock;
    const int n = r.channels;
    const auto tail = r.tail.load(std::memory_order_relaxed);
    const auto head = r.head.load(std::memory_order_acquire);
    std::fill_n(out, n * frames, 0.f);
    if (!head || !std::isfinite(desired)) return 0;
    double step = p->ratio * (scalar >= 0.998 && scalar <= 1.002 ? scalar : 1.);
    const double error = desired - clock.position;
    if (!clock.started || std::abs(error) > 384.) {
        // Start inside a buffer when necessary. Waiting for a whole callback
        // would put two otherwise identical speakers one packet out of phase.
        clock.position = desired;
        clock.started = false;
    } else {
        // Follow a persistent phase error continuously, including a device
        // that timestamps buffers but reports no rate scalar.
        step *= 1. + std::clamp(error / 8192., -0.00065, 0.00065);
    }
    int first = 0;
    if (clock.position < tail) {
        const auto lead = (double(tail) - clock.position) / step;
        if (lead >= frames) return 0;
        first = int(std::ceil(lead));
        clock.position += first * step;
    }
    float peak = 0;
    int frame = first;
    const bool limit = r.limit.load(std::memory_order_relaxed);
    for (; frame < frames; ++frame) {
        const double pos = std::max(clock.position, double(tail));
        if (pos >= double(head)) break;
        const auto index = uint64_t(pos);
        const double frac = pos - index;
        if (!p->kernel.direct(frac) && index + p->kernel.radius >= head) break;
        float *sample = out + frame*n;
        p->kernel.interpolate(index, frac, tail, mask, n, sample, [p](uint64_t i) { return p->at(i); });
        for (int c = 0; c < n; ++c) {
            if (limit) sample[c] = std::clamp(sample[c], -1.f, 1.f);
            peak = std::max(peak, std::abs(sample[c]));
        }
        clock.position += step;
    }
    if (frame < frames) r.underruns.fetch_add(1, std::memory_order_relaxed);
    clock.started = frame == frames;
    const auto consumed = std::clamp(clock.position, double(tail), double(head));
    p->release(tail, uint64_t(consumed), true);
    r.consumed.fetch_add(frame - first, std::memory_order_relaxed);
    r.peak.store(peak, std::memory_order_relaxed);
    return frame - first;
}

int cf_read_at(CFPort *p, float *out, int frames, uint64_t tick) {
    if (!p->clock.guard) return cf_read(p, out, frames, true);
    const double origin = p->clock.origin.load(std::memory_order_acquire);
    if (!origin) {
        std::fill_n(out, frames * p->ring->channels, 0.f);
        return 0;
    }
    // Microphone rings use the device's native frame rate. Time in the
    // shared epoch is expressed in 48 kHz frames.
    const double due = (tick * p->clock.framesPerTick - origin - p->clock.guard - p->clock.lead) * p->ratio;
    return readTimeline(p, out, frames, due, 1.);
}

struct CFDriver {
    CFPort *port;
    AudioObjectID device;
    bool input;
    AudioDeviceIOProcID callback{};
    AudioUnit outputUnit = nullptr;
    float scratch[maxFrames * CFMaxChannels]{};
};
static OSStatus transfer(AudioObjectID, const AudioTimeStamp *time, const AudioBufferList *input,
                         const AudioTimeStamp *recorded, AudioBufferList *output, const AudioTimeStamp *, void *ref) {
    auto &d = *static_cast<CFDriver *>(ref);
    const auto *list = d.input ? input : output;
    if (!list || !list->mNumberBuffers) return noErr;
    const int channels = d.port->ring->channels;
    int frames = maxFrames;
    for (UInt32 j = 0; j < list->mNumberBuffers; ++j) {
        const auto &b = list->mBuffers[j];
        if (!d.input && b.mData) memset(b.mData, 0, b.mDataByteSize);
        if (b.mNumberChannels && b.mData)
            frames = std::min(frames, int(b.mDataByteSize / (sizeof(float) * b.mNumberChannels)));
    }
    if (frames < 1) return noErr;
    if (d.input) std::fill_n(d.scratch, frames * channels, 0.f);
    else if (d.port->clock.guard) {
        auto &clock = d.port->clock;
        const double epoch = clock.origin.load(std::memory_order_acquire);
        if (!epoch) std::fill_n(d.scratch, frames * channels, 0.f);
        else {
            const double due = clock.target(time, mach_absolute_time(), epoch);
            const double scalar = time && (time->mFlags & kAudioTimeStampRateScalarValid) ? time->mRateScalar : 1.;
            readTimeline(d.port, d.scratch, frames, due, scalar);
        }
    } else cf_read(d.port, d.scratch, frames, true);
    int first = 0;
    for (UInt32 j = 0; j < list->mNumberBuffers && first < channels; ++j) {
        const auto &b = list->mBuffers[j];
        auto *samples = static_cast<float *>(b.mData);
        const int stride = b.mNumberChannels;
        if (samples) {
            for (int f = 0; f < frames; ++f) {
                for (int c = 0; c < std::min(stride, channels - first); ++c) {
                    auto &x = d.scratch[f * channels + first + c];
                    if (d.input) x = samples[f * stride + c];
                    else samples[f * stride + c] = x;
                }
            }
        }
        first += stride;
    }
    if (d.input) {
        auto &clock = d.port->clock;
        if (clock.guard) {
            const bool valid = recorded && (recorded->mFlags & kAudioTimeStampHostTimeValid) && recorded->mHostTime;
            const auto written = d.port->ring->head.load(std::memory_order_relaxed);
            const auto stamp = valid ? recorded->mHostTime * clock.framesPerTick :
                mach_absolute_time() * clock.framesPerTick - frames / d.port->ratio;
            clock.origin.store(stamp - double(written) / d.port->ratio, std::memory_order_release);
        }
        cf_write(d.port, d.scratch, frames);
    }
    return noErr;
}
static OSStatus renderOutput(void *user, AudioUnitRenderActionFlags *, const AudioTimeStamp *time,
                             UInt32, UInt32, AudioBufferList *out) {
    return transfer(0, time, nullptr, time, out, time, user);
}

// A generic IOProc on a duplex interface negotiates input access even when
// the block ignores every input. Explicitly open the output half of AUHAL.
static OSStatus openOutput(CFDriver *d) {
    AudioComponentDescription desc{kAudioUnitType_Output, kAudioUnitSubType_HALOutput,
                                   kAudioUnitManufacturer_Apple, 0, 0};
    AudioComponent component = AudioComponentFindNext(nullptr, &desc);
    if (!component) return kAudioUnitErr_Uninitialized;
    auto &unit = d->outputUnit;
    OSStatus status = AudioComponentInstanceNew(component, &unit);
    if (status) return status;
    UInt32 no = 0, yes = 1;
    status = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Input, 1, &no, sizeof(no));
    if (status) return status;
    status = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Output, 0, &yes, sizeof(yes));
    if (status) return status;
    status = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                  &d->device, sizeof(d->device));
    if (status) return status;
    AudioStreamBasicDescription format{};
    UInt32 size = sizeof(format);
    status = AudioUnitGetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 0, &format, &size);
    if (status) return status;
    const auto channels = UInt32(d->port->ring->channels);
    format.mFormatID = kAudioFormatLinearPCM;
    format.mFormatFlags = kAudioFormatFlagsNativeFloatPacked;
    format.mFramesPerPacket = 1;
    format.mBytesPerPacket = format.mBytesPerFrame = sizeof(float) * channels;
    format.mChannelsPerFrame = channels;
    format.mBitsPerChannel = 32;
    status = AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &format, size);
    if (status) return status;
    AURenderCallbackStruct cb{renderOutput, d};
    status = AudioUnitSetProperty(unit, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0, &cb, sizeof(cb));
    if (status) return status;
    status = AudioUnitInitialize(unit);
    if (status) return status;
    return AudioOutputUnitStart(unit);
}
CFDriver *cf_driver(CFPort *p, AudioObjectID id, bool input, int32_t *error) {
    p->deviceInput = input;
    p->deviceOutput = !input;
    auto *d = new CFDriver{p, id, input};
    if (!input) {
        *error = openOutput(d);
        if (*error == noErr) return d;
        cf_driver_stop(d);
        return nullptr;
    }
    *error = AudioDeviceCreateIOProcID(id, transfer, d, &d->callback);
    if (*error == noErr) *error = AudioDeviceStart(id, d->callback);
    if (*error != noErr) {
        if (d->callback) AudioDeviceDestroyIOProcID(id, d->callback);
        delete d;
        return nullptr;
    }
    return d;
}
void cf_driver_stop(CFDriver *d) {
    if (!d) return;
    if (d->outputUnit) {
        AudioOutputUnitStop(d->outputUnit);
        AudioUnitUninitialize(d->outputUnit);
        AudioComponentInstanceDispose(d->outputUnit);
    } else if (d->callback) {
        AudioDeviceStop(d->device, d->callback);
        AudioDeviceDestroyIOProcID(d->device, d->callback);
    }
    delete d;
}
