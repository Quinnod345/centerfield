#include "CenterFieldDSP.h"
#include "Processors.hpp"
#include "Probe.hpp"
#include "Spectrum.hpp"
#include <memory>
#include <new>
#include <algorithm>
#include <atomic>
#include <chrono>
#include <cmath>
#include <cstring>
#include <mach/mach.h>
#include <mach/mach_time.h>
#include <mutex>
#include <pthread.h>
#include <thread>

namespace {
constexpr int width = CFMaxChannels, block = CFBlock;
struct Curve {
    float b0 = 1, b1 = 0, b2 = 0, a1 = 0, a2 = 0;
    Curve(float hz = 0, bool lowPass = false) {
        if (hz <= 0) return;
        const double k = std::tan(M_PI * std::min(hz, 20000.f) / CFSampleRate);
        const double s = 1 / (1 + M_SQRT2 * k + k * k);
        b0 = s; b1 = -2 * s; b2 = s;
        if (lowPass) { b0 = k * k * s; b1 = 2 * b0; b2 = b0; }
        a1 = 2 * (k * k - 1) * s;
        a2 = (1 - M_SQRT2 * k + k * k) * s;
    }
};
struct Stage {
    float a = 0, b = 0;
    float filter(float x, const Curve &c) {
        const float y = c.b0 * x + a;
        a = c.b1 * x - c.a1 * y + b;
        b = c.b2 * x - c.a2 * y;
        return y;
    }
};
struct State {
    Stage first, second;
    float pass(float x, const Curve &c) {
        return c.b1 == 0 ? x : second.filter(first.filter(x, c), c);
    }
};
struct Send {
    uint64_t id = 0;
    int from = 0, to = 0;
    float gain = 1;
    Curve curve;
    Equalizer eq;
};
struct Assignment { int from, to; float scale; };
struct Path : Send {
    int count = 0;
    Assignment map[width * 2];
    int bass = -1;
    Curve crossover;
    uint64_t serial = 0;
    int hold = 0;
};
// Keyed by path, not slot. Removing an earlier path moves the others up.
struct Arrival { uint64_t id = 0; int wait = 0, fade = 0; };
struct Input {
    int channels = 0;
    float toneHz = 0, amplitude = 0;
    Equalizer eq, channelEQ[width];
};
struct Output {
    uint64_t id = 0;
    int channels = 0, left = -1, right = -1, center = -1;
    float dry = 1, focus = 0;
    Curve guard;
    bool preserve = true, limit = true;
    float trim[width];
    int count = 0;
    Send sends[CFMaxSends];
    Equalizer eq, speakerEQ[width];
    Delay delays[width];
};
struct Cue {
    int destination = -1, stage = -1, target = -1;
    float gain = 1;
};
struct Meter {
    std::atomic<float> peak[width + 1]{};
    void measure(const float *buffer, int channels, int frames) {
        float values[width]{}, maxValue = 0;
        for (int i = 0; i < frames; ++i)
            for (int j = 0; j < channels; ++j)
                values[j] = std::max(values[j], std::abs(*buffer++));
        for (int j = 0; j < channels; ++j) {
            peak[j].store(values[j], std::memory_order_relaxed);
            maxValue = std::max(maxValue, values[j]);
        }
        peak[width].store(maxValue, std::memory_order_relaxed);
    }
};
struct PathMemory {
    uint64_t id = 0;
    float gain = 0, cutoffKey = 0;
    State filters[width], bass;
};
struct OutputMemory {
    State center;
    float cutoffKey = 0;
    struct { uint64_t id = 0; float key = 0; State filter; } sends[CFMaxSends];
};
inline bool valid(int n, int count) { return n >= 0 && n < count; }
float clip(float f) { return std::clamp(f, -1.f, 1.f); }
}

struct CFPlan {
    Input inputs[CFMaxInputs];
    Output outputs[CFMaxOutputs];
    Path paths[CFMaxPaths];
    Cue cue;
    bool replacePorts = false;
    CFPort *sources[CFMaxInputs]{}, *sinks[CFMaxOutputs]{};
};

struct CFStudio {
    CFPlan next{}, live{};
    std::mutex gate;
    std::atomic<bool> dirty{false}, running{false}, realtime{false};
    std::atomic<uint64_t> blocks{0}, late{0};
    std::thread clock;
    CFPort *sources[CFMaxInputs]{}, *sinks[CFMaxOutputs]{};
    double phases[CFMaxInputs]{};
    float input[CFMaxInputs][block * width]{};
    float output[CFMaxOutputs][block * width]{};
    float path[block * width]{}, headphones[block * 2]{};
    Meter inputMeters[CFMaxInputs], pathMeters[CFMaxPaths], outputMeters[CFMaxOutputs];
    PathMemory pathMemory[CFMaxPaths];
    OutputMemory outputMemory[CFMaxOutputs];
    EQProcessor<width> inputEQ[CFMaxInputs], pathEQ[CFMaxPaths], outputEQ[CFMaxOutputs];
    EQProcessor<1> inputChannelEQ[CFMaxInputs][width];
    EQProcessor<1> sendEQ[CFMaxOutputs][CFMaxSends], speakerEQ[CFMaxOutputs][width];
    std::unique_ptr<float[]> delayStorage[CFMaxOutputs][width];
    DelayLine delays[CFMaxOutputs][width];
    ProbeRoll probes;
    TickRoll ticks;
    Spectrum scope;
    Arrival arrivals[CFMaxPaths];
    int arriving = 0;
    uint64_t arrived = 0;

    // Called only by the control queue. Pointers stay valid for the session,
    // including while a pending plan replaces a previous plan.
    bool reserve(const CFPlan &p) {
        for (int i = 0; i < CFMaxOutputs; ++i) {
            for (int c = 0; c < p.outputs[i].channels; ++c) {
                if (p.outputs[i].delays[c].frames && !delayStorage[i][c]) {
                    delayStorage[i][c].reset(new (std::nothrow) float[CFDelayMax]());
                    if (!delayStorage[i][c]) return false;
                }
            }
        }
        return true;
    }

    void update() {
        if (dirty.load(std::memory_order_acquire) && gate.try_lock()) {
            for (int i = 0; i < CFMaxInputs; ++i) {
                const auto &before = live.inputs[i];
                const auto &after = next.inputs[i];
                const bool reset = before.channels != after.channels || before.eq.owner != after.eq.owner;
                inputEQ[i].prepare(after.eq, reset);
                for (int c = 0; c < std::max(before.channels, after.channels); ++c)
                    inputChannelEQ[i][c].prepare(after.channelEQ[c], reset);
            }
            // The same render slot may now belong to an unrelated receiver.
            // Keep filter history for continuous edits and cue changes only.
            for (int i = 0; i < CFMaxOutputs; ++i) {
                const auto &before = live.outputs[i];
                const auto &after = next.outputs[i];
                const bool reset = before.id != after.id || before.center != after.center ||
                                   before.channels != after.channels || before.eq.owner != after.eq.owner;
                if (reset) outputMemory[i] = {};
                outputEQ[i].prepare(after.eq, reset);
                for (int j = 0; j < std::max(before.count, after.count); ++j)
                    sendEQ[i][j].prepare(after.sends[j].eq, reset);
                for (int c = 0; c < std::max(before.channels, after.channels); ++c) {
                    const auto &a = before.delays[c], &b = after.delays[c];
                    const bool disconnected = reset || a.owner != b.owner ||
                        (next.replacePorts && next.sinks[i] != sinks[i]) ||
                        (live.cue.destination == i) != (next.cue.destination == i);
                    if (disconnected || a.frames != b.frames) delays[i][c] = {};
                    speakerEQ[i][c].prepare(after.speakerEQ[c], disconnected);
                }
            }
            for (int i = 0; i < CFMaxPaths; ++i) {
                const auto &before = live.paths[i];
                const auto &after = next.paths[i];
                const bool reset = before.count != after.count || before.id != after.id ||
                    before.from != after.from || before.to != after.to || before.eq.owner != after.eq.owner ||
                    before.bass != after.bass || before.crossover.b0 != after.crossover.b0;
                if (reset) pathMemory[i] = {};
                pathEQ[i].prepare(after.eq, reset);
            }
            int kept = 0;
            for (int k = 0; k < arriving; ++k) {
                bool present = false;
                for (int i = 0; i < CFMaxPaths && !present; ++i) present = next.paths[i].id == arrivals[k].id;
                if (present) arrivals[kept++] = arrivals[k];
            }
            arriving = kept;
            uint64_t newest = arrived;
            for (int i = 0; i < CFMaxPaths; ++i) {
                const auto &p = next.paths[i];
                if (!p.id || p.serial <= arrived) continue;
                newest = std::max(newest, p.serial);
                int k = 0;
                while (k < arriving && arrivals[k].id != p.id) ++k;
                if (k == arriving) ++arriving;
                arrivals[k] = {p.id, std::max(0, p.hold), 0};
            }
            arrived = newest;
            if (next.replacePorts) {
                std::copy_n(next.sources, CFMaxInputs, sources);
                std::copy_n(next.sinks, CFMaxOutputs, sinks);
            }
            for (int i = 0; i < CFMaxOutputs; ++i)
                if (sinks[i]) cf_limit_output(sinks[i], next.outputs[i].limit || next.cue.destination == i);
            live = next;
            dirty.store(false, std::memory_order_release);
            gate.unlock();
        }
    }
    // Fold extras down at -6 dB, leaving a conventional pair untouched.
    void listen(const float *data, int channels, int frames, int left = 0, int right = 1) {
        if (channels < 1) return;
        for (int f = 0; f < frames; ++f, data += channels) {
            float l = 0, r = 0;
            if (channels == 1) l = r = data[0];
            else for (int c = 0; c < channels; ++c) {
                if (c == left) l += data[c];
                else if (c == right) r += data[c];
                else { l += data[c] * .5f; r += data[c] * .5f; }
            }
            headphones[f*2] = clip(l * live.cue.gain);
            headphones[f*2+1] = clip(r * live.cue.gain);
        }
    }
    void route(int index, int frames) {
        const auto &p = live.paths[index];
        const auto &dest = live.outputs[p.to];
        const bool sourceIsBus = p.from >= CFMaxInputs;
        const int bus = p.from - CFMaxInputs;
        const auto *in = sourceIsBus ? output[bus] : input[p.from];
        const int channels = sourceIsBus ? live.outputs[bus].channels : live.inputs[p.from].channels;
        auto &memory = pathMemory[index];
        if (memory.id != p.id || memory.cutoffKey != p.curve.a1) {
            memory = {};
            memory.id = p.id;
            memory.gain = p.gain;
            memory.cutoffKey = p.curve.a1;
        }
        const int size = frames * dest.channels;
        std::fill_n(path, size, 0.f);
        const float start = (p.gain == 0 ? 0 : memory.gain);
        const float delta = (p.gain - start) / frames;
        int arrival = 0;
        while (arrival < arriving && arrivals[arrival].id != p.id) ++arrival;
        for (int f = 0; f < frames; ++f) {
            float filtered[width];
            float gain = start + delta * (f + 1);
            if (arrival < arriving) {
                auto &a = arrivals[arrival];
                if (a.wait > 0) { --a.wait; gain = 0; }
                else if (a.fade < CFArrivalRamp) gain *= float(.5 - .5 * std::cos(M_PI * ++a.fade / CFArrivalRamp));
            }
            for (int c = 0; c < channels; ++c)
                filtered[c] = pathEQ[index].filter(memory.filters[c].pass(in[f * channels + c], p.curve), c, f) * gain;
            for (int j = 0; j < p.count; ++j) {
                const auto &a = p.map[j];
                if (valid(a.from, channels) && valid(a.to, dest.channels))
                    path[f * dest.channels + a.to] += filtered[a.from] * a.scale;
            }
            if (p.bass >= 0) {
                auto &sub = path[f * dest.channels + p.bass];
                sub = memory.bass.pass(sub, p.crossover);
            }
        }
        if (arrival < arriving && arrivals[arrival].wait == 0 && arrivals[arrival].fade >= CFArrivalRamp)
            arrivals[arrival] = arrivals[--arriving];
        pathEQ[index].advance(frames);
        memory.gain = p.gain;
        pathMeters[index].measure(path, dest.channels, frames);
        if (scope.at(1, index)) scope.block(path, dest.channels, frames);
        if (live.cue.stage == 1 && live.cue.target == index)
            listen(path, dest.channels, frames, dest.left, dest.right);
        for (int j = 0; j < size; ++j) output[p.to][j] += path[j];
    }
    void finish(int index, int frames) {
        auto &s = outputMemory[index];
        const auto &o = live.outputs[index];
        if (s.cutoffKey != o.guard.a1) { s.center = {}; s.cutoffKey = o.guard.a1; }
        for (int k = 0; k < o.count; ++k) {
            const auto &send = o.sends[k];
            if (s.sends[k].id != send.id || s.sends[k].key != send.curve.a1)
                s.sends[k] = {send.id, send.curve.a1, {}};
        }
        for (int f = 0; f < frames; ++f) {
            auto *data = output[index] + f * o.channels;
            float front = 0;
            if (o.left >= 0) { front += data[o.left]; data[o.left] *= o.dry; }
            if (o.right >= 0) { front += data[o.right]; data[o.right] *= o.dry; }
            if (o.center >= 0) {
                data[o.center] = (o.preserve ? data[o.center] : 0) + front * .5f * o.focus;
            } else if (o.channels == 2) {
                data[0] += front * .5f * o.focus;
                data[1] += front * .5f * o.focus;
            }
            if (o.count) {
                float original[width];
                std::copy_n(data, o.channels, original);
                for (int k = 0; k < o.count; ++k) {
                    const auto &send = o.sends[k];
                    float value = s.sends[k].filter.pass(original[send.from], send.curve);
                    value = sendEQ[index][k].filter(value, 0, f) * send.gain;
                    if (scope.at(3, index, k)) scope.sample(value);
                    data[send.to] += value;
                }
            }
            if (o.center >= 0) data[o.center] = s.center.pass(data[o.center], o.guard);
            for (int c = 0; c < o.channels; ++c) {
                const float mix = outputEQ[index].filter(data[c], c, f);
                const float x = speakerEQ[index][c].filter(mix, 0, f) * o.trim[c];
                data[c] = delays[index][c].process(o.delays[c], o.limit ? clip(x) : x);
                if (scope.at(4, index, c)) scope.sample(data[c]);
            }
        }
        if (scope.at(2, index)) scope.block(output[index], o.channels, frames);
        outputEQ[index].advance(frames);
        for (int i = 0; i < o.channels; ++i) speakerEQ[index][i].advance(frames);
        for (int i = 0; i < o.count; ++i) sendEQ[index][i].advance(frames);
        if (live.cue.stage == 2 && live.cue.target == index)
            listen(output[index], o.channels, frames, o.left, o.right);
    }
    void process(int frames) {
        scope.begin();
        std::fill_n(headphones, frames * 2, 0.f);
        for (int i = 0; i < CFMaxInputs; ++i) {
            const int n = live.inputs[i].channels;
            if (!n) continue;
            for (int c = 0; c < n; ++c) {
                auto &eq = inputChannelEQ[i][c];
                const bool capture = scope.at(5, i, c);
                if (!eq.active && !capture) continue;
                for (int f = 0; f < frames; ++f) {
                    auto &x = input[i][f * n + c];
                    x = eq.filter(x, 0, f);
                    if (capture) scope.sample(x);
                }
                eq.advance(frames);
            }
            if (inputEQ[i].active) {
                for (int f = 0; f < frames; ++f)
                    for (int c = 0; c < n; ++c) {
                        auto &x = input[i][f * n + c];
                        x = inputEQ[i].filter(x, c, f);
                    }
                inputEQ[i].advance(frames);
            }
            inputMeters[i].measure(input[i], n, frames);
            if (scope.at(0, i)) scope.block(input[i], n, frames);
            if (live.cue.stage == 0 && live.cue.target == i) listen(input[i], n, frames);
        }
        for (int i = 0; i < CFMaxOutputs; ++i) {
            const int n = live.outputs[i].channels;
            if (!n) continue;
            std::fill_n(output[i], frames * n, 0.f);
            for (int k = 0; k < CFMaxPaths; ++k)
                if (live.paths[k].count && live.paths[k].to == i) route(k, frames);
            finish(i, frames);
        }
        // The cue is the last operation, after every mix and every downstream
        // send. It can replace one physical sink, never an upstream bus.
        for (int i = 0; i < CFMaxOutputs; ++i) {
            const auto &o = live.outputs[i];
            if (!o.channels) continue;
            if (live.cue.destination == i) {
                std::fill_n(output[i], frames * o.channels, 0.f);
                for (int f = 0; f < frames; ++f) {
                    if (o.left >= 0) output[i][f * o.channels + o.left] = headphones[f * 2];
                    if (o.right >= 0) output[i][f * o.channels + o.right] = headphones[f * 2 + 1];
                }
            }
            outputMeters[i].measure(output[i], o.channels, frames);
        }
        scope.publish();
        blocks.fetch_add(1, std::memory_order_relaxed);
    }
    void render(int frames) {
        if (!ticks.ticks.empty()) {
            // A replay rig carries nothing but its ticks.
            ticks.play(frames, output, live.outputs, delays);
        } else if (probes.segments.empty()) {
            process(frames);
        } else {
            // This branch has no route from the microphone to a sink.
            for (int i = 0; i < CFMaxOutputs; ++i)
                std::fill_n(output[i], frames * live.outputs[i].channels, 0.f);
            probes.capture(frames, input[0], live.inputs[0].channels, output, live.outputs, delays, sources[0], sinks);
        }
    }

    void loop() {
        pthread_setname_np("CenterField audio graph");
        pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0);
        mach_timebase_info_data_t timebase{};
        mach_timebase_info(&timebase);
        const uint64_t period = uint64_t(1.e9 * block * timebase.denom / (CFSampleRate * double(timebase.numer)));
        // The mixer has a deadline just like the hardware callbacks. Request
        // a bounded budget for this thread only. If denied, retain the QoS
        // above. No HAL discovery, allocation or blocking lock runs here.
        const auto ticks = static_cast<uint32_t>(period);
        thread_time_constraint_policy_data_t policy{ticks, ticks / 6, ticks / 3, true};
        const auto status = thread_policy_set(pthread_mach_thread_np(pthread_self()), THREAD_TIME_CONSTRAINT_POLICY,
                                              reinterpret_cast<thread_policy_t>(&policy), THREAD_TIME_CONSTRAINT_POLICY_COUNT);
        realtime.store(status == KERN_SUCCESS);
        uint64_t tick = mach_absolute_time();
        while (running.load(std::memory_order_acquire)) {
            update();
            for (int i = 0; i < CFMaxInputs; ++i) {
                const auto &s = live.inputs[i];
                if (!s.channels) continue;
                if (sources[i]) cf_read_at(sources[i], input[i], block, tick);
                else if (s.toneHz > 0) {
                    for (int f = 0; f < block; ++f) {
                        std::fill_n(input[i] + f * s.channels, s.channels, float(std::sin(phases[i]) * s.amplitude));
                        phases[i] += 2 * M_PI * s.toneHz / CFSampleRate;
                        if (phases[i] >= 2 * M_PI) phases[i] -= 2 * M_PI;
                    }
                } else std::fill_n(input[i], s.channels * block, 0.f);
            }
            render(block);
            for (int i = 0; i < CFMaxOutputs; ++i)
                if (sinks[i]) cf_write_at(sinks[i], output[i], block, tick);
            tick += period;
            auto now = mach_absolute_time();
            if (now > tick + period) {
                late.fetch_add(1);
                // Catch up after a short scheduling delay. Re-anchor only when
                // the elapsed time exceeds a full ring's normal pre-roll.
                if (now > tick + period * 4) tick = now;
            }
            mach_wait_until(tick);
        }
    }
};

CFPlan *cf_plan() { return new CFPlan{}; }
void cf_plan_free(CFPlan *p) { delete p; }
void cf_input(CFPlan *p, int i, int n, float hz, float a) {
    if (valid(i, CFMaxInputs) && n > 0 && n <= width) p->inputs[i] = {n, hz, a};
}
void cf_output(CFPlan *p, int i, uint64_t id, int n, int l, int r, int c, float dry, float focus,
               float hz, bool preserve, bool limit) {
    if (!valid(i, CFMaxOutputs) || n < 1 || n > width) return;
    auto &o = p->outputs[i];
    o.id = id;
    o.channels = n;
    o.left = valid(l, n) ? l : -1; o.right = valid(r, n) ? r : -1; o.center = valid(c, n) ? c : -1;
    o.dry = dry; o.focus = focus; o.guard = Curve(hz); o.preserve = preserve; o.limit = limit;
    std::fill_n(o.trim, n, 1.f);
}
void cf_trim(CFPlan *p, int i, int ch, float gain) {
    if (valid(i, CFMaxOutputs) && valid(ch, width)) p->outputs[i].trim[ch] = gain;
}
void cf_send(CFPlan *p, int i, uint64_t id, int src, int dst, float gain, float cutoff) {
    if (!valid(i, CFMaxOutputs)) return;
    auto &o = p->outputs[i];
    if (valid(src, o.channels) && valid(dst, o.channels) && o.count < CFMaxSends)
        o.sends[o.count++] = {id, src, dst, gain, Curve(cutoff)};
}
void cf_path(CFPlan *p, int i, uint64_t id, int src, int dst, float gain, float cutoff) {
    if (valid(i, CFMaxPaths) && valid(dst, CFMaxOutputs) && valid(src, CFMaxInputs + dst))
        static_cast<Send &>(p->paths[i]) = {id, src, dst, gain, Curve(cutoff)};
}
void cf_map(CFPlan *p, int i, int src, int dst, float scale) {
    if (!valid(i, CFMaxPaths)) return;
    auto &path = p->paths[i];
    if (path.id && path.count < width * 2) path.map[path.count++] = {src, dst, scale};
}
void cf_arrival(CFPlan *p, int i, uint64_t serial, int hold) {
    if (!valid(i, CFMaxPaths) || !p->paths[i].id || hold < 0 || hold > CFDelayMax) return;
    p->paths[i].serial = serial;
    p->paths[i].hold = hold;
}
void cf_bass(CFPlan *p, int i, int channel, float hz) {
    if (!valid(i, CFMaxPaths) || !valid(p->paths[i].to, CFMaxOutputs) ||
        !valid(channel, p->outputs[p->paths[i].to].channels)) return;
    auto &path = p->paths[i];
    path.bass = channel;
    path.crossover = Curve(hz, true);
}
void cf_timing(CFPlan *p, int slot, int channel, uint64_t owner, int frames) {
    if (valid(slot, CFMaxOutputs) && valid(channel, width) && frames >= 0 && frames <= CFDelayMax)
        p->outputs[slot].delays[channel] = {owner, frames, nullptr};
}
void cf_equalizer(CFPlan *p, int stage, int slot, int channel, uint64_t owner, uint64_t revision,
                  float gain, const CFCoefficients *bands, int count) {
    if (count < 0 || count > CFEQBands || !std::isfinite(gain) || (!bands && count)) return;
    Equalizer *eq = nullptr;
    if (stage == 0 && valid(slot, CFMaxInputs)) eq = &p->inputs[slot].eq;
    if (stage == 5 && valid(slot, CFMaxInputs) && valid(channel, p->inputs[slot].channels))
        eq = &p->inputs[slot].channelEQ[channel];
    if (stage == 1 && valid(slot, CFMaxPaths)) eq = &p->paths[slot].eq;
    if (valid(slot, CFMaxOutputs)) {
        auto &o = p->outputs[slot];
        if (stage == 2) eq = &o.eq;
        if (stage == 3 && valid(channel, o.count)) eq = &o.sends[channel].eq;
        if (stage == 4 && valid(channel, o.channels)) eq = &o.speakerEQ[channel];
    }
    if (!eq) return;
    eq->owner = owner; eq->revision = revision; eq->preamp = gain; eq->count = count;
    if (count) std::copy_n(bands, count, eq->bands);
}
void cf_cue(CFPlan *p, int dest, int stage, int target, float gain) {
    p->cue = {dest, stage, target, gain};
}
CFStudio *cf_studio() { return new CFStudio{}; }
bool cf_probe_segment(CFStudio *s, int out, int channel, int mic, const float *data, int frames, int tail) {
    if (s->running.load() || !valid(out, CFMaxOutputs) || !valid(channel, s->live.outputs[out].channels) ||
        !valid(mic, s->live.inputs[0].channels) || !data || frames < 1 || frames > 2 * CFSampleRate ||
        tail < 1 || tail > 6 * CFSampleRate || s->probes.segments.size() >= CFMaxOutputs * 2) return false;
    return s->probes.append(out, channel, mic, data, frames, tail);
}
bool cf_tick(CFStudio *s, int out, int channel, int frame, const float *data, int frames) {
    // The plan last committed says which speakers exist, whether or not the clock has taken it up yet.
    if (!s || s->running.load() || !valid(out, CFMaxOutputs) || !valid(channel, s->next.outputs[out].channels) ||
        !data || frames < 1 || frames > CFSampleRate || frame < 0 || frame > 600 * CFSampleRate ||
        !s->probes.segments.empty() || s->ticks.ticks.size() >= CFMaxTicks) return false;
    return s->ticks.append(out, channel, frame, data, frames);
}
int cf_tick_position(CFStudio *s) { return s->ticks.position.load(std::memory_order_acquire); }
int cf_tick_length(CFStudio *s) { return s->ticks.length; }
int cf_probe_position(CFStudio *s) { return s->probes.position.load(std::memory_order_acquire); }
int cf_probe_length(CFStudio *s) { return s->probes.length; }
const float *cf_probe_result(CFStudio *s, int segment) {
    if (s->running.load() || !valid(segment, int(s->probes.segments.size())) ||
        cf_probe_position(s) < s->probes.length) return nullptr;
    return s->probes.segments[segment].recording.data();
}
const CFProbeHealth *cf_probe_health(CFStudio *s, bool input, int slot) {
    if (s->running.load() || !valid(slot, input ? 1 : CFMaxOutputs) ||
        cf_probe_position(s) < s->probes.length) return nullptr;
    const auto &health = input ? s->probes.microphone : s->probes.speakers[slot];
    return health ? &*health : nullptr;
}
void cf_free(CFStudio *s) { cf_halt(s); delete s; }
bool cf_commit(CFStudio *s, const CFPlan *p) {
    if (!s->reserve(*p)) return false;
    {
        std::lock_guard<std::mutex> lock(s->gate);
        s->next = *p;
        for (int i = 0; i < CFMaxOutputs; ++i)
            for (int c = 0; c < p->outputs[i].channels; ++c)
                s->next.outputs[i].delays[c].storage = s->delayStorage[i][c].get();
        s->dirty.store(true, std::memory_order_release);
    }
    if (!p->replacePorts) return true;
    if (!s->running.load()) s->update();
    // Only the control queue waits. The clock keeps processing the current
    // ports while HAL opens replacements, then swaps the entire graph before
    // reading the next block. Acknowledgement releases the old port owners.
    const auto until = std::chrono::steady_clock::now() + std::chrono::milliseconds(250);
    while (s->dirty.load(std::memory_order_acquire)) {
        if (std::chrono::steady_clock::now() >= until) {
            cf_halt(s);
            return false;
        }
        std::this_thread::sleep_for(std::chrono::microseconds(200));
    }
    return true;
}
void cf_run(CFStudio *s) {
    if (!s->running.exchange(true)) s->clock = std::thread(&CFStudio::loop, s);
}
void cf_halt(CFStudio *s) {
    if (s->running.exchange(false)) s->clock.join();
}
float *cf_in_buffer(CFStudio *s, int i) { return valid(i, CFMaxInputs) ? s->input[i] : nullptr; }
const float *cf_out_buffer(CFStudio *s, int i) { return valid(i, CFMaxOutputs) ? s->output[i] : nullptr; }
void cf_render(CFStudio *s, int frames) {
    if (frames <= 0 || frames > block) return;
    s->update(); s->render(frames);
}
float cf_level(CFStudio *s, int stage, int i, int channel) {
    const auto *m = stage == 0 && valid(i, CFMaxInputs) ? &s->inputMeters[i] :
                    stage == 1 && valid(i, CFMaxPaths) ? &s->pathMeters[i] :
                    stage == 2 && valid(i, CFMaxOutputs) ? &s->outputMeters[i] : nullptr;
    return m ? m->peak[valid(channel, width) ? channel : width].load(std::memory_order_relaxed) : 0;
}
uint64_t cf_blocks(CFStudio *s) { return s->blocks.load(); }
uint64_t cf_late(CFStudio *s) { return s->late.load(); }
bool cf_realtime(CFStudio *s) { return s->running.load() && s->realtime.load(); }
void cf_attach(CFPlan *p, bool input, int i, CFPort *port) {
    p->replacePorts = true;
    if (input && valid(i, CFMaxInputs)) p->sources[i] = port;
    if (!input && valid(i, CFMaxOutputs)) p->sinks[i] = port;
}

bool cf_spectrum(CFStudio *s, int stage, int slot, int channel, uint32_t owner, float *db, int n) {
    return s->scope.read(stage, slot, channel, owner, db, n);
}
