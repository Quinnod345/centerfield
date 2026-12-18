#pragma once

#include <algorithm>
#include <cmath>
#include <cstring>
#include <vector>

// Windowed sinc at the requested fractional time. Coefficients are prepared
// on the control thread. Lookahead comes from the existing clock guard, so
// neither rate conversion nor a drift adjustment adds a channel-dependent delay.
class RateKernel {
    static constexpr int phases = 512;
    std::vector<float> bank;
    using Quad = float __attribute__((ext_vector_type(4)));

    static Quad load(const float *p) {
        Quad result;
        std::memcpy(&result, p, sizeof(result));
        return result;
    }

public:
    const int radius;
    const bool lowPass;

    explicit RateKernel(double ratio)
        : radius(ratio > 1.001 ? std::min(384, 4 * int(std::ceil(12 * ratio))) : 40),
          lowPass(ratio > 1.001) {
        const int taps = 2 * radius;
        const double cutoff = lowPass ? 0.97 / ratio : 1;
        bank.resize((phases + 1) * taps);
        for (int phase = 0; phase <= phases; ++phase) {
            auto *w = bank.data() + phase * taps;
            double sum = 0;
            for (int i = 0; i < taps; ++i) {
                const double x = i - (radius - 1) - double(phase)/phases;
                const double theta = M_PI * x / radius;
                const double window = 0.42 + 0.50 * std::cos(theta) + 0.08 * std::cos(2 * theta);
                const double sinc = x == 0 ? cutoff : std::sin(M_PI * x * cutoff) / (M_PI * x);
                w[i] = float(window * sinc);
                sum += w[i];
            }
            for (int i = 0; i < taps; ++i) w[i] = float(w[i] / sum);
        }
    }

    bool direct(double fraction) const { return !lowPass && fraction == 0; }

    // Both adjacent phases have unit DC gain. Accumulating around one
    // reference sample keeps constant signals exact even with float rounding.
    template<class Reader>
    void interpolate(uint64_t index, double fraction, uint64_t oldest, uint64_t mask,
                     int channels, float *out, Reader at) const {
        const auto *center = at(index);
        if (direct(fraction)) {
            std::memcpy(out, center, size_t(channels) * sizeof(float));
            return;
        }
        const int taps = 2 * radius;
        const double position = fraction * phases;
        const int phase = std::min(phases-1, int(position));
        const float amount = float(position - phase);
        const float *a = bank.data() + phase * taps, *b = a + taps;
        const uint64_t left = index + 1 - radius;
        const bool continuous = index + 1 >= oldest + radius && (left & mask) + taps <= mask + 1;
        if (continuous && channels == 1) {
            const float *s = at(left);
            Quad sum{};
            for (int k = 0; k < taps; k += 4) {
                const Quad x = load(a+k);
                sum += (load(s+k) - *center) * (x + (load(b+k)-x)*amount);
            }
            *out = *center + ((sum[0]+sum[1]) + (sum[2]+sum[3]));
            return;
        }

        std::fill_n(out, channels, 0.f);
        for (int k = 0; k < taps; ++k) {
            // At initial startup, extend the first sample backwards instead
            // of reading the producer's free space across a ring wrap.
            uint64_t j = index + 1 + k < oldest + radius ? oldest : left + k;
            const float *s = at(j);
            const float weight = a[k] + (b[k]-a[k])*amount;
            if (channels == 2) {
                out[0] += (s[0] - center[0]) * weight;
                out[1] += (s[1] - center[1]) * weight;
            } else {
                for (int c = 0; c < channels; ++c) out[c] += (s[c] - center[c]) * weight;
            }
        }
        for (int c = 0; c < channels; ++c) out[c] += center[c];
    }
};
