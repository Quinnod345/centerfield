#pragma once

#include "CenterFieldDSP.h"
#include <algorithm>
#include <cmath>

namespace {
struct Equalizer {
    uint64_t owner = 0, revision = 0;
    float preamp = 1;
    int count = 0;
    CFCoefficients bands[CFEQBands]{};
    bool active() const { return count || preamp != 1; }
};

// Double precision matters for narrow peaks and shelves at 20 Hz. Keep
// denormal filter tails and non-finite values out of the next block.
struct EQHistory {
    struct Pair { double a, b; } state[CFEQBands]{};
    float process(const Equalizer &eq, float x) {
        double signal = double(x) * eq.preamp;
        for (int i = 0; i < eq.count; ++i) {
            auto &s = state[i];
            const auto &c = eq.bands[i];
            double y = c.b0 * signal + s.a;
            s.a = c.b1 * signal - c.a1 * y + s.b;
            s.b = c.b2 * signal - c.a2 * y;
            if (std::abs(s.a) < 1e-24 && std::abs(s.b) < 1e-24) s = {};
            signal = y;
        }
        if (!std::isfinite(signal) || std::abs(signal) > 1e30) { *this = {}; return 0; }
        return float(signal);
    }
};

// A live drag blends two stable filters. Interpolating unrelated IIR
// coefficients can briefly produce an unstable filter.
template<int N> struct EQProcessor {
    static constexpr int ramp = 192;
    Equalizer current{}, previous{};
    EQHistory live[N]{}, old[N]{};
    int fade = 0;
    bool active = false;

    void prepare(const Equalizer &next, bool reset = false) {
        if (!reset && next.owner == current.owner && next.revision == current.revision) return;
        const bool transition = !reset && current.owner && current.owner == next.owner &&
                                (next.active() || current.active());
        if (transition) {
            previous = current;
            std::copy_n(live, N, old);
        }
        if (current.active() || next.active()) std::fill_n(live, N, EQHistory{});
        current = next;
        fade = transition ? ramp : 0;
        active = fade || current.active();
    }
    float filter(float x, int channel, int frame) {
        if (!active) return x;
        const float y = live[channel].process(current, x);
        if (frame >= fade) return y;
        const float before = old[channel].process(previous, x);
        return y + (before - y) * float(fade - frame - 1) / ramp;
    }
    void advance(int frames) {
        fade = std::max(0, fade - frames);
        active = fade || current.active();
    }
};

struct Delay {
    uint64_t owner = 0;
    int frames = 0;
    float *storage = nullptr;
};

// The control queue reserves the storage only for delayed channels. A stream
// change invalidates the history instantly without clearing seconds of RAM.
struct DelayLine {
    int cursor = 0, available = 0;
    float process(const Delay &d, float input) {
        if (!d.frames || !d.storage) return input;
        const float sample = available >= d.frames ? d.storage[cursor] : 0;
        d.storage[cursor] = input;
        cursor = cursor + 1 == d.frames ? 0 : cursor + 1;
        if (available < d.frames) ++available;
        return sample;
    }
};
}
