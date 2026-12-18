#pragma once

#include "CenterFieldDSP.h"
#include <algorithm>
#include <atomic>
#include <optional>
#include <vector>

namespace {
struct ProbeSegment {
    int start, end, output, channel, mic;
    std::vector<float> signal, recording;
};

struct ProbeRoll {
    // Prime all clocks with silence before comparing their arrivals.
    int length = CFProbeLead, cursor = 0;
    std::atomic<int> position{0};
    std::vector<ProbeSegment> segments;
    std::optional<CFProbeHealth> microphone, speakers[CFMaxOutputs];

    bool append(int output, int channel, int mic, const float *data, int frames, int tail) {
        try {
            segments.push_back({length, length + frames + tail, output, channel, mic,
                                std::vector<float>(data, data + frames), std::vector<float>(frames + tail)});
            length += frames + tail;
            return true;
        } catch (...) { return false; }
    }

    template<class Output>
    void capture(int frames, const float *input, int channels, float (*outputs)[CFBlock * CFMaxChannels], const Output *spec,
                 DelayLine (*delays)[CFMaxChannels], CFPort *source, CFPort *const *sinks) {
        const int initial = position.load(std::memory_order_relaxed);
        if (initial >= length) return;
        for (int frame = 0; frame < frames; ++frame) {
            const int now = initial + frame;
            if (cursor >= int(segments.size())) break;
            auto &segment = segments[cursor];
            if (now < segment.start) continue;
            const auto offset = now - segment.start;
            segment.recording[offset] = input[frame * channels + segment.mic];
            // A check pass uses the actual program delay line, including the
            // silent tail after each stimulus. Dry measurement sets it to zero.
            const auto &bus = spec[segment.output];
            const int c = segment.channel;
            const float raw = offset < int(segment.signal.size()) ? segment.signal[offset] : 0;
            outputs[segment.output][frame * bus.channels + c] = delays[segment.output][c].process(bus.delays[c], raw * bus.trim[c]);
            if (now + 1 == segment.end) ++cursor;
        }
        // HAL may keep asking for silence after the last microphone sample,
        // especially when several devices close in sequence. Publish the
        // counters with that sample, before the control thread can stop us.
        if (initial + frames >= length) {
            if (source) microphone = CFProbeHealth{cf_underruns(source), cf_overruns(source)};
            for (int i = 0; i < CFMaxOutputs; ++i) {
                if (sinks[i]) speakers[i] = CFProbeHealth{cf_underruns(sinks[i]), cf_overruns(sinks[i])};
            }
        }
        position.store(std::min(length, initial + frames), std::memory_order_release);
    }
};

struct Tick {
    int start, output, channel;
    std::vector<float> signal;
};

struct TickRoll {
    // Frames up to the end of the last tick, before any delay line.
    int length = 0;
    std::atomic<int> position{0};
    std::vector<Tick> ticks;

    bool append(int output, int channel, int start, const float *data, int frames) {
        try {
            ticks.push_back({start, output, channel, std::vector<float>(data, data + frames)});
            length = std::max(length, start + frames);
            return true;
        } catch (...) { return false; }
    }

    // Every speaker channel runs through its delay line on every frame,
    // ticking or not, so a delayed tick still comes out after the roll ends.
    template<class Output>
    void play(int frames, float (*outputs)[CFBlock * CFMaxChannels], const Output *spec, DelayLine (*delays)[CFMaxChannels]) {
        const int initial = position.load(std::memory_order_relaxed);
        for (int i = 0; i < CFMaxOutputs; ++i) {
            const auto &bus = spec[i];
            for (int c = 0; c < bus.channels; ++c) {
                for (int frame = 0; frame < frames; ++frame) {
                    const int now = initial + frame;
                    float raw = 0;
                    for (const auto &tick : ticks) {
                        const int offset = now - tick.start;
                        if (tick.output == i && tick.channel == c && offset >= 0 && offset < int(tick.signal.size()))
                            raw += tick.signal[offset];
                    }
                    outputs[i][frame * bus.channels + c] = delays[i][c].process(bus.delays[c], raw * bus.trim[c]);
                }
            }
        }
        // Stop counting well before the position could wrap.
        if (initial < length + 20 * CFSampleRate) position.store(initial + frames, std::memory_order_release);
    }
};
}
