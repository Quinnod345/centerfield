// Compile as a standalone test. Use the same private capture port and clock
// correction as the HAL driver, without opening devices or waiting in real time.
#include "../Sources/CenterFieldDSP/Port.cpp"
#include <cstdio>

int main() {
    constexpr int ticks = 6 * 60 * CFSampleRate / CFBlock;
    float packet[2048], output[CFBlock];
    std::fill_n(packet, 2048, 0.25f);
    int total = 0, failures = 0;
    for (int size : {128, 256, 512, 1024, 2048}) {
        for (int ppm : {-250, 0, 250}) {
            for (int phase = 0; phase < size; phase += 128) {
                auto *port = cf_port(1, CFSampleRate, CFSampleRate, -1, true);
                if (!port) return 2;
                port->deviceInput = true;
                int64_t position = 1000000LL * phase;
                bool playing = false, good = true;
                for (int i = 0; i < ticks; ++i) {
                    position += CFBlock * (1000000LL + ppm);
                    while (position >= size * 1000000LL) {
                        if (cf_write(port, packet, size) != size) good = false;
                        position -= size * 1000000LL;
                    }
                    const int n = cf_read(port, output, CFBlock, true);
                    if (n != 0) playing = true;
                    if (playing && (n != CFBlock || output[0] != 0.25f || output[CFBlock - 1] != 0.25f))
                        good = false;
                }
                if (!good || !playing || cf_underruns(port) || cf_overruns(port)) {
                    ++failures;
                    std::printf("FAIL %d frames %+d ppm phase %d\n", size, ppm, phase);
                }
                cf_port_free(port);
                ++total;
            }
        }
    }
    std::printf("Six simulated minutes per stream, %d streams, %d failures\n", total, failures);
    return failures == 0 ? 0 : 1;
}
