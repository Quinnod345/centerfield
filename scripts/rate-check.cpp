// Exercise the production timeline with independent clocks, including fractional
// start positions and ring wraps. Check the audible band and out-of-band aliases.
#include "../Sources/CenterFieldDSP/Port.cpp"
#include <cstdio>
#include <memory>

struct Metrics {
    int cases = 0, failed = 0;
    double worstGain = 0, worstAlias = -300, worstImage = -300, peakSpill = 0;
};

static bool exercise(Metrics &m, double from, double to, double frequency, int count, bool stop) {
    constexpr int frames = 256, rounds = 118;
    const double ratio = from / to, w = 2 * M_PI * frequency / from;
    std::unique_ptr<CFPort, decltype(&cf_port_free)> port(cf_port(count, from, to, -1, true), cf_port_free);
    if (!port || !cf_room_clock(port.get(), 2048, 0)) return false;
    const double start = 557.5;
    std::vector<float> data(frames * count, 0.f), output(data);
    int64_t written = 0;
    double inEnergy = 0, outEnergy = 0, error = 0, spill = 0;
    for (int i = 0; i < rounds; ++i) {
        double position = start + frames*i*ratio;
        while (written < position + frames * ratio + 1024) {
            for (int frame = 0; frame < frames; ++frame)
                data[(frame+1)*count - 1] = float(0.25 * std::sin((written + frame) * w));
            if (cf_write(port.get(), data.data(), frames) != frames) return false;
            written += frames;
        }
        if (readTimeline(port.get(), output.data(), frames, position, 1) != frames) return false;
        for (int frame = 0; frame < frames; ++frame) {
            const double ideal = 0.25 * std::sin((position + frame*ratio) * w);
            const double sample = output[(frame + 1)*count - 1];
            if (!std::isfinite(sample)) return false;
            inEnergy += ideal * ideal;
            outEnergy += sample * sample;
            error += (sample - ideal)*(sample - ideal);
            for (int c = 0; c < count-1; ++c) {
                double x = output[frame*count + c];
                if (!std::isfinite(x)) return false;
                spill = std::max(spill, std::abs(x));
            }
        }
    }
    const double gain = 10*std::log10(std::max(outEnergy, 1e-30) / inEnergy);
    const double difference = 10*std::log10(std::max(error, 1e-30) / inEnergy);
    const bool good = !spill && (stop ? gain <= -70 : std::abs(gain) <= 0.15 && difference <= -38);
    if (stop) m.worstAlias = std::max(m.worstAlias, gain);
    else {
        m.worstGain = std::max(m.worstGain, std::abs(gain));
        m.worstImage = std::max(m.worstImage, difference);
    }
    m.peakSpill = std::max(m.peakSpill, spill);
    ++m.cases;
    if (!good) {
        ++m.failed;
        std::printf("FAIL %.0f→%.0f · %2d ch · %.0f Hz · %s %.4f dB, error %.2f dB\n",
                    from, to, count, frequency, stop ? "alias" : "gain", gain, difference);
    }
    return !cf_underruns(port.get()) && !cf_overruns(port.get());
}

static bool reconstructedPeaks() {
    // A band-limited interpolator can reconstruct a peak between two already
    // clipped samples. Respect the per-output limiter at this final boundary.
    for (bool limit : {false, true}) {
        std::unique_ptr<CFPort, decltype(&cf_port_free)> port(cf_port(1, 48000, 48000, -1, true), cf_port_free);
        if (!port || !cf_room_clock(port.get(), 2048, 0)) return false;
        cf_limit_output(port.get(), limit);
        float step[1024]{}, result[256]{};
        std::fill_n(step + 512, 512, 1.f);
        if (cf_write(port.get(), step, 1024) != 1024 ||
            readTimeline(port.get(), result, 256, 400.5, 1) != 256) return false;
        const auto peak = *std::max_element(result, result+256);
        if (limit ? peak != 1 : peak < 1.08f) return false;
    }
    return true;
}

int main() {
    if (!reconstructedPeaks()) return 4;
    Metrics m;
    using Rates = std::pair<double,double>;
    for (Rates rates : {Rates{48000,44100}, {48000,48000}, {48000,96000}, {44100,48000},
                        {96000,48000}, {192000,48000}, {47988,48000}, {48012,48000}}) {
        int index = 0;
        for (double hz : {20., 50., 1000., 4000., 8000., 16000., 18000., 19000., 20000.}) {
            const int channels[] = {1,2,6,12,32};
            if (!exercise(m, rates.first, rates.second, hz, channels[index++ % 5], false)) return 2;
        }
    }
    for (double from : {96000.,192000.})
        for (double hz : {26500., 30000., 35400., 39890., 45220.})
            if (!exercise(m, from, 48000., hz, 2, true)) return 3;
    std::printf("Conversion %d cases · %d failures · audible gain error %.5f dB · signal error %.2f dB · alias %.2f dB · spill %.9f\n",
                m.cases, m.failed, m.worstGain, m.worstImage, m.worstAlias, m.peakSpill);
    return m.failed ? 1 : 0;
}
