#pragma once

#include <mach/mach_time.h>

// A different HAL callback can consume every speaker. The mixer stamps a
// common sample origin on each physical output. The callback asks for the
// frames due at its hardware time, independent of wakeup order or FIFO depth.
// The transport's own delay stays separate, so acoustic measurement and the
// actual program use exactly the same presentation policy.
struct RoomClock {
    std::atomic<double> origin{0};
    double framesPerTick = 0, guard = 0, lead = 0;
    double position = 0, lastStamp = 0;
    bool started = false, tracking = false;
    static_assert(std::atomic<double>::is_always_lock_free);

    void configure(double guardFrames, double driverLead) {
        mach_timebase_info_data_t base{};
        mach_timebase_info(&base);
        framesPerTick = (CFSampleRate / 1e9) * double(base.numer) / double(base.denom);
        guard = guardFrames;
        lead = driverLead;
    }

    void stamp(uint64_t tick, uint64_t written) {
        const double first = double(tick) * framesPerTick - double(written);
        origin.store(first, std::memory_order_release);
    }

    // Return a frame index on the local port. Some network drivers put the
    // network delay into mHostTime. Normalize an outlying *constant* lead once.
    // Never poll HAL properties or follow the callback's instantaneous jitter.
    double target(const AudioTimeStamp *time, uint64_t now, double epoch) {
        const double wall = now * framesPerTick;
        const bool hasStamp = time && time->mFlags & kAudioTimeStampHostTimeValid && time->mHostTime;
        const double stamp = hasStamp ? time->mHostTime * framesPerTick : wall + lead;
        if (!tracking && hasStamp) {
            const double reported = stamp - wall;
            if (std::abs(reported - lead) > CFBlock * 1.5) lead = reported;
            tracking = true;
        }
        const bool plausible = hasStamp && stamp > lastStamp && std::abs((stamp - wall) - lead) < guard * 0.8;
        if (hasStamp) lastStamp = stamp;
        return (plausible ? stamp - lead : wall) - epoch - guard;
    }
};
