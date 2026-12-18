// Use the production mixer and output resamplers, without opening hardware.
// A 7.1.4 receiver and a stereo wireless output share film, music and game
// tracks. Each path, send and speaker has a separate eight-band EQ.
#include "../Sources/CenterFieldDSP/Port.cpp"
#include <chrono>
#include <cstdio>
#include <memory>
#include <thread>

using Stopwatch = std::chrono::steady_clock;
constexpr int frames = CFBlock;
constexpr double budget = 1000. * CFBlock / CFSampleRate;
constexpr int runs = 3000;
constexpr int warmup = 512;
constexpr int inputs[] = {12, 2, 2};
constexpr int outputs[] = {12, 2};
constexpr double rates[] = {48000., 44100.};
using Timer = std::vector<double>;

static bool report(const char *name, Timer &samples) {
    std::sort(samples.begin(), samples.end());
    const double median = samples[runs/2], p99 = samples[99*runs/100];
    const auto misses = samples.end() - std::upper_bound(samples.begin(), samples.end(), budget);
    std::printf("%s %d blocks · median %.4f ms · p99 %.4f ms · maximum %.4f ms · %td above %.4f ms\n",
                name, runs, median, p99, samples.back(), misses, budget);
    return p99 < budget && median <= budget * .5;
}

// Exercise the actual audio thread, with an independent consumer for each
// device. Keep the advertised timeline fixed even if the test runner wakes
// late. This models a driver with its own stable sample clock.
static int paced(CFStudio *mix, CFPort *left, CFPort *right) {
    CFPort *outputsByRate[] = {left, right};
    double peaks[2]{};
    bool valid[] = {true, true};
    cf_run(mix);
    auto consume = [&](int i) {
        auto port = outputsByRate[i];
        auto &clock = port->clock;
        const auto deadline = Stopwatch::now() + std::chrono::seconds(3);
        double epoch;
        while (!(epoch = clock.origin.load(std::memory_order_acquire))) {
            if (Stopwatch::now() > deadline) { valid[i] = false; return; }
            std::this_thread::sleep_for(std::chrono::milliseconds(1));
        }
        float packet[frames * 12]{};
        const double step = CFSampleRate / rates[i];
        for (int64_t sample = 0; sample * step < runs * frames; sample += frames) {
            const auto position = sample * step + .43;
            const auto due = uint64_t((epoch + position + clock.guard) / clock.framesPerTick);
            mach_wait_until(due);
            if (readTimeline(port, packet, frames, position, 1.) != frames) valid[i] = false;
            for (int c = 0; c < frames * outputs[i]; ++c) {
                if (!std::isfinite(packet[c])) valid[i] = false;
                peaks[i] = std::max(peaks[i], double(std::abs(packet[c])));
            }
        }
    };
    std::thread receiver(consume, 0), wireless(consume, 1);
    receiver.join();
    wireless.join();
    const bool realtime = cf_realtime(mix);
    cf_halt(mix);
    const auto late = cf_late(mix);
    const auto empty = cf_underruns(left) + cf_underruns(right);
    const auto full = cf_overruns(left) + cf_overruns(right);
    std::printf("Paced · %llu blocks · real-time=%d late=%llu underruns=%llu overruns=%llu · peaks %.4f %.4f\n",
                cf_blocks(mix), realtime, late, empty, full, peaks[0], peaks[1]);
    return cf_blocks(mix) >= runs && late <= 3 && !empty && !full && valid[0] && valid[1] &&
           peaks[0] >= .001 && peaks[1] >= .001 && peaks[0] < .2 && peaks[1] < .2 ? 0 : 9;
}

int main(int argc, char **argv) {
    const bool timed = argc == 2 && !std::strcmp(argv[1], "--paced");
    if (argc != 1 && !timed) return 2;
    std::unique_ptr<CFStudio, decltype(&cf_free)> studio(cf_studio(), cf_free);
    std::unique_ptr<CFPlan, decltype(&cf_plan_free)> plan(cf_plan(), cf_plan_free);
    using Port = std::unique_ptr<CFPort, decltype(&cf_port_free)>;
    Port ports[] = {Port(cf_port(12, 48000, rates[0], -1, true), cf_port_free),
                    Port(cf_port(2, 48000, rates[1], -1, true), cf_port_free)};
    auto *mix = studio.get();
    auto *p = plan.get();
    if (!p || !mix) return 2;
    uint64_t id = 1;
    CFCoefficients bands[CFEQBands];
    for (int i = 0; i < CFEQBands; ++i) {
        const double f = 2 * M_PI * (100 << i) / CFSampleRate;
        const double alpha = std::sin(f) * .5, a = (i % 2) ? 1.07 : .93;
        const double d = 1 + alpha/a;
        bands[i] = {(1+alpha*a)/d, -2*std::cos(f)/d, (1-alpha*a)/d, -2*std::cos(f)/d, (1-alpha/a)/d};
    }
    int curves = 0;
    auto eq = [&](int stage, int slot, int c = 0) {
        cf_equalizer(p, stage, slot, c, id++, 1, .94f, bands, CFEQBands);
        ++curves;
    };
    float program[3][frames*12]{};
    for (int i = 0; i < 3; ++i) {
        cf_input(p, i, inputs[i], timed ? 220 + i * 137 : 0, timed ? .03f : 0);
        eq(0, i);
        for (int c = 0; c < inputs[i]; ++c) eq(5, i, c);
        auto *buffer = program[i];
        for (int k = 0; k < frames*inputs[i]; ++k)
            buffer[k] = float(.03 * std::sin(2 * M_PI * ((k + 11*i)%frames) * 17 / frames));
    }
    for (int i = 0; i < 2; ++i) {
        const int n = outputs[i];
        if (!cf_room_clock(ports[i].get(), 2048, 0)) return 3;
        if (timed) cf_attach(p, false, i, ports[i].get());
        cf_output(p, i, id++, n, 0, 1, i ? -1 : 2, 1, .1, 75, true, true);
        eq(2, i);
        for (int c = 0; c < n; ++c) {
            eq(4, i, c);
            cf_timing(p, i, c, id++, i ? c * 118 : 2*CFSampleRate - c*219);
            cf_trim(p, i, c, .75f);
        }
        for (int j = 0; j < (i ? 2 : 6); ++j) {
            cf_send(p, i, id++, j, (j + 1) % n, .125f, 100);
            eq(3, i, j);
        }
        for (int j = 0; j < 3; ++j) {
            const int path = i*3+j;
            cf_path(p, path, id++, j, i, .65f, 55);
            for (int c = 0; c < std::max(n, inputs[j]); ++c)
                cf_map(p, path, c % inputs[j], c % n, .32f);
            if (!i && j) cf_bass(p, path, 3, 80);
            eq(1, path);
        }
    }
    if (!cf_commit(mix, p)) return 4;
    if (timed) return paced(mix, ports[0].get(), ports[1].get());
    Timer dsp, all;
    dsp.reserve(runs);
    all.reserve(runs);
    float packet[frames * 12]{};
    int64_t read[2]{};
    double peaks[2]{};
    for (int k = 0; k < warmup+runs; ++k) {
        auto start = Stopwatch::now();
        // The source EQ runs in place. A fresh input packet is required
        // each block, just as in the hardware callback.
        for (int i = 0; i < 3; ++i)
            std::copy_n(program[i], frames * inputs[i], cf_in_buffer(mix, i));
        cf_render(mix, frames);
        auto end = Stopwatch::now();
        for (int i = 0; i < 2; ++i) {
            auto *port = ports[i].get();
            if (cf_write(port, cf_out_buffer(mix, i), frames) != frames) return 5;
            const double ratio = CFSampleRate / rates[i];
            while (read[i]*ratio+frames*ratio+1024 < (k+1)*frames) {
                if (readTimeline(port, packet, frames, read[i]*ratio+.43, 1.) != frames) return 6;
                read[i] += frames;
                for (int c = 0; c < frames*outputs[i]; ++c) {
                    if (!std::isfinite(packet[c])) return 7;
                    peaks[i] = std::max(peaks[i], double(std::abs(packet[c])));
                }
            }
        }
        if (k >= warmup) {
            dsp.push_back(std::chrono::duration<double,std::milli>(end-start).count());
            all.push_back(std::chrono::duration<double,std::milli>(Stopwatch::now()-start).count());
        }
    }
    std::printf("3 sources, 6 paths, 8 sends, 14 channels, %d EQs × 8 bands · peaks %.4f %.4f\n", curves, peaks[0], peaks[1]);
    if (peaks[0] < .001 || peaks[1] < .001 || peaks[0] >= .2 || peaks[1] >= .2) return 8;
    const bool mixOK = report("Mixer", dsp);
    const bool totalOK = report("Mixer + output callbacks (serial)", all);
    return mixOK && totalOK ? 0 : 1;
}
