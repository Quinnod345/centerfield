// Model a mixer writing 256-frame blocks and independent output callbacks.
// Embed the mixer sample index in a quiet ramp, then measure its phase against
// the actual simulated hardware clock, even when no underrun is reported.
#include "../Sources/CenterFieldDSP/Port.cpp"
#include <cstdio>
#include <cstdlib>
#include <random>

constexpr double rate = CFSampleRate;
constexpr int guardFrames = 3072;
constexpr double amplitude = 0.00001;

int main(int argc, char **argv) {
    const bool legacy = argc > 1 && !std::strcmp(argv[1], "--fifo");
    const bool receiver = argc > 1 && !std::strcmp(argv[1], "--receiver-clock");
    if (argc > 2 || (argc == 2 && !legacy && !receiver)) return 2;
    constexpr double duration = 360;
    int cases = 0, failures = 0;
    double worstDrift = 0, maxOffset = 0, worstJitter = 0;
    for (double deviceRate : {44100., 48000., 96000.}) {
        for (int period : {128, 512, 1024, 2048}) {
            for (int ppm : {-300, 0, 300}) {
                auto *port = cf_port(1, rate, deviceRate, -1, true);
                if (!port) return 2;
                const double lead = (period + 37) * rate / deviceRate;
                if (!legacy && !cf_room_clock(port, guardFrames, lead)) return 3;
                port->deviceOutput = true;
                const double step = rate / deviceRate / (1. + ppm * 1e-6);
                const double phase = std::fmod(137.23 + cases * 27.1, period * step);
                const double epoch = 1.e9 + 77.35;
                auto timeAt = [=](double frame) {
                    return legacy ? 0ULL : uint64_t(std::round((epoch + frame) / port->clock.framesPerTick));
                };
                std::minstd_rand random(1709 + cases);
                float data[CFBlock], packet[2048];
                int64_t written = 0;
                int read = 0, clocks = 0;
                double initial = 0, drift = 0, offset = 0, prior = 0, jitter = 0;
                bool playing = false;
                for (int64_t block = 0;; ++block) {
                    const double tick = phase + block * period * step;
                    if (tick >= rate * duration) break;
                    // Changing wake-up jitter, independent of the audio timestamp.
                    const double wake = tick + (int(random() % 81) - 40);
                    while (written <= wake) {
                        for (int i = 0; i < CFBlock; ++i) data[i] = float(((written + i) % CFSampleRate) * amplitude);
                        if (cf_write_at(port, data, CFBlock, timeAt(written)) != CFBlock) break;
                        written += CFBlock;
                    }
                    int n;
                    if (!legacy) {
                        const double scalar = cases % 2 ? step / (rate/deviceRate) : 1.;
                        AudioTimeStamp signal{};
                        signal.mFlags = kAudioTimeStampHostTimeValid;
                        signal.mHostTime = timeAt(tick + lead);
                        if (receiver) {
                            // Some wireless devices put the transport delay in
                            // the stamp. Vary that lead between receivers and
                            // occasionally lose the stamp or see a bad one.
                            const double transport = (1.6 + 0.03 * (cases % 21)) * rate;
                            signal.mHostTime = timeAt(tick + lead + transport);
                            if (block && block % 257 == 0) signal.mFlags = 0;
                            if (block && block % 617 == 0) signal.mHostTime += timeAt(rate * 0.25) - timeAt(0);
                        }
                        auto &clock = port->clock;
                        const auto origin = clock.origin.load(std::memory_order_acquire);
                        n = !origin ? 0 : readTimeline(port, packet, period, clock.target(&signal, timeAt(wake), origin), scalar);
                    } else
                    n = cf_read(port, packet, period, true);
                    if (!n) continue;
                    playing = true;
                    if (tick <= rate || n < period) continue;
                    ++clocks;
                    // Ignore the ramp wrap. An index embedded in a single Float32
                    // has <0.004 samples of rounding error over each second.
                    const double position = packet[0] / amplitude;
                    // Fractional interpolation *across* the discontinuity may
                    // yield any value. Reject that sample by its slope too.
                    if (position < 96 || position > rate - 96 || std::abs((packet[1]-packet[0])/amplitude-step) > 0.02) continue;
                    const auto error = std::remainder((tick - guardFrames) - position, rate);
                    if (!read) prior = initial = error;
                    drift = std::max(drift, std::abs(error - initial));
                    offset = std::max(offset, std::abs(error));
                    jitter = std::max(jitter, std::abs(error - prior));
                    prior = error;
                    ++read;
                }
                const bool pass = playing && read > 0 && read > 0.95 * clocks && drift <= 48 &&
                    (legacy || offset <= 48) && !cf_underruns(port) && !cf_overruns(port);
                if (!pass) {
                    ++failures;
                    std::printf("FAIL %.0f Hz %4d frames %+4d ppm drift %.3f ms, underruns %llu, overruns %llu\n",
                                deviceRate, period, ppm, drift / 48., cf_underruns(port), cf_overruns(port));
                }
                worstDrift = std::max(drift, worstDrift);
                maxOffset = std::max(offset, maxOffset);
                worstJitter = std::max(jitter, worstJitter);
                ++cases;
                cf_port_free(port);
            }
        }
    }
    std::printf("%s · 6 min × %d outputs · %d failures · worst drift %.5f ms, error %.5f ms, step %.5f ms\n",
                legacy ? "FIFO" : receiver ? "Receiver stamps" : "Timeline",
                cases, failures, worstDrift/48, maxOffset/48, worstJitter/48);
    return failures ? 1 : 0;
}
