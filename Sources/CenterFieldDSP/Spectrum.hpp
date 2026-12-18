#pragma once
#include "CenterFieldDSP.h"
#include <Accelerate/Accelerate.h>
#include <algorithm>
#include <atomic>
#include <cmath>

// The mixer owns the circular history. A single control-queue reader consumes
// at most one published snapshot per meter tick, doing the FFT off the clock.
struct Spectrum {
    static constexpr int count = 4096;
    static constexpr int mask = count - 1;
    std::atomic<uint64_t> requested{0};
    std::atomic<bool> ready{false};
    uint64_t target = 0, snapshot = 0;
    int cursor = 0, fill = 0;
    float history[count]{}, samples[count]{};
    float window[count]{}, zero[count]{}, real[count]{}, imag[count]{};
    vDSP_DFT_Setup fft = nullptr;
    ~Spectrum() { if (fft) vDSP_DFT_DestroySetup(fft); }

    void begin() {
        const auto key = requested.load(std::memory_order_acquire);
        if (target != key) { target = key; fill = cursor = 0; }
    }
    bool at(int stage, int slot, int channel = 0) const {
        return uint32_t(target) == (uint32_t(stage + 1) << 16 | uint32_t(slot) << 8 | uint32_t(channel));
    }
    void sample(float x) {
        history[cursor] = x;
        cursor = (cursor + 1) & mask;
        fill = std::min(count, fill + 1);
    }
    void block(const float *data, int n, int frames) {
        // Read a single channel throughout each block to avoid cancellation
        // between an out-of-phase pair. A speaker tap uses its exact index.
        int channel = 0;
        float high = 0;
        for (int i = 0; i < frames * n; ++i) {
            if (std::abs(data[i]) > high) { high = std::abs(data[i]); channel = i % n; }
        }
        for (int f = 0; f < frames; ++f) sample(data[f*n + channel]);
    }
    void publish() {
        if (!target || fill < count || ready.load(std::memory_order_acquire)) return;
        std::copy_n(history + cursor, count - cursor, samples);
        std::copy_n(history, cursor, samples + count - cursor);
        snapshot = target;
        ready.store(true, std::memory_order_release);
    }
    bool read(int stage, int slot, int channel, uint32_t owner, float *db, int n) {
        const uint64_t key = stage < 0 ? 0 : (uint64_t(owner) << 32) | (uint32_t(stage + 1) << 16) |
                                                    (uint32_t(slot) << 8) | uint32_t(channel);
        requested.store(key, std::memory_order_release);
        if (!ready.load(std::memory_order_acquire)) return false;
        const bool valid = key && snapshot == key && db && n >= 2 && n <= 512;
        if (valid) {
            if (!fft) {
                fft = vDSP_DFT_zop_CreateSetup(nullptr, count, vDSP_DFT_FORWARD);
                vDSP_hann_window(window, count, vDSP_HANN_DENORM);
            }
            vDSP_vmul(samples, 1, window, 1, samples, 1, count);
        }
        if (valid && fft) vDSP_DFT_Execute(fft, samples, zero, real, imag);
        ready.store(false, std::memory_order_release);
        if (!valid || !fft) return false;
        for (int i = 0; i < n; ++i) {
            const float center = 20.f * std::pow(1000.f, float(i)/(n-1)) * count / CFSampleRate;
            const float halfBin = std::pow(1000.f, .5f/(n-1));
            const int start = std::max(1, int(std::round(center/halfBin)));
            const int end = std::min(count/2, int(std::round(center*halfBin)));
            float peak = 0.f;
            for (int k = start; k <= end; ++k) peak = std::max(peak, real[k]*real[k] + imag[k]*imag[k]);
            db[i] = 10.f * std::log10(std::max(1e-12f, peak * (16.f / (count*count))));
        }
        return true;
    }
};
