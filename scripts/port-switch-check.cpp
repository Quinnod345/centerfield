// Exercise ownership transfer and the end of a measurement using the running
// mixer. Run under AddressSanitizer and ThreadSanitizer separately.
#include "CenterFieldDSP.h"
#include <algorithm>
#include <cassert>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <thread>

static void checkProbeHandoff() {
    CFStudio *studio = cf_studio();
    CFPlan *plan = cf_plan();
    CFPort *mic = cf_port(1, 48000, 48000, -1, true);
    CFPort *sink = cf_port(1, 48000, 48000, -1, true);
    CFPort *stalled = cf_port(1, 48000, 48000, -1, true);
    assert(mic && sink && stalled);
    cf_input(plan, 0, 1, 0, 0);
    cf_attach(plan, true, 0, mic);
    for (int i = 0; i < 2; ++i) {
        cf_output(plan, i, i + 1, 1, -1, -1, -1, 1, 0, 0, true, true);
        cf_attach(plan, false, i, i == 0 ? sink : stalled);
    }
    assert(cf_commit(studio, plan));
    float packet[CFBlock]{.01f};
    assert(cf_probe_segment(studio, 0, 0, 0, packet, CFBlock, 1));
    cf_run(studio);
    // Service just one speaker. The other one must fill before capture ends.
    const auto until = std::chrono::steady_clock::now() + std::chrono::seconds(5);
    while (cf_probe_position(studio) < cf_probe_length(studio)) {
        assert(std::chrono::steady_clock::now() < until);
        cf_read(sink, packet, CFBlock, false);
        std::this_thread::sleep_for(std::chrono::milliseconds(1));
    }
    assert(!cf_probe_health(studio, false, 0));
    cf_halt(studio);
    // Simulate a slow microphone shutdown. The captured counters must
    // remain immutable even when the live port overflows.
    for (int i = 0; i < 128; ++i) cf_write(mic, packet, CFBlock);
    assert(cf_overruns(mic));
    const auto input = cf_probe_health(studio, true, 0);
    const auto first = cf_probe_health(studio, false, 0);
    const auto second = cf_probe_health(studio, false, 1);
    assert(input && first && second);
    assert(!input->overruns && !first->overruns && second->overruns);
    std::printf("Probe handoff: clean speaker, stalled speaker and delayed microphone close verified\n");
    cf_free(studio);
    for (auto port : {mic, sink, stalled}) cf_port_free(port);
    cf_plan_free(plan);
}

int main() {
    CFStudio *studio = cf_studio();
    CFPlan *plan = cf_plan();
    cf_input(plan, 0, 2, 750, 0.02f);
    cf_output(plan, 0, 1, 2, 0, 1, -1, 1, 0, 0, true, true);
    cf_path(plan, 0, 101, 0, 0, 1, 0);
    cf_map(plan, 0, 0, 0, 1);
    cf_map(plan, 0, 1, 1, 1);
    CFPort *old = nullptr;
    int retired = 0;
    for (int i = 0; i <= 512; ++i) {
        CFPort *current = cf_port(2, 48000, 48000, -1, true);
        assert(current);
        cf_attach(plan, false, 0, current);
        if (!cf_commit(studio, plan)) return 2;
        if (i == 0) {
            cf_run(studio);
            const auto until = std::chrono::steady_clock::now() + std::chrono::seconds(1);
            while (cf_blocks(studio) < 2) {
                if (std::chrono::steady_clock::now() > until) return 3;
                std::this_thread::sleep_for(std::chrono::milliseconds(1));
            }
        }
        if (old) {
            float packet[2 * CFBlock]{};
            const auto read = cf_read(old, packet, CFBlock, false);
            assert(read == CFBlock);
            float peak = 0;
            for (float sample : packet) {
                assert(std::isfinite(sample));
                peak = std::max(peak, std::abs(sample));
            }
            assert(peak > .019f && !cf_overruns(old));
            cf_port_free(old);
            ++retired;
        }
        old = current;
    }
    std::printf("Port swaps=%d blocks=%llu real-time=%d late=%llu\n", retired, cf_blocks(studio),
                cf_realtime(studio), cf_late(studio));
    cf_free(studio);
    cf_port_free(old);
    cf_plan_free(plan);
    checkProbeHandoff();
    return retired != 512;
}
