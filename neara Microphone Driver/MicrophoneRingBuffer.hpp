//
//  MicrophoneRingBuffer.hpp
//  neara Microphone Driver
//
//  Created by Helloyunho on 12/8/26.
//

#pragma once

#include <algorithm>
#include <atomic>
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <vector>

namespace neara {

/// Lock-free single-producer single-consumer ring of mono Float32 samples.
///
/// The producer is the device's output I/O thread, which receives the decoded
/// iPad microphone audio played by the neara Mac app; the consumer is the
/// input I/O thread that feeds recording applications. Both are real-time
/// threads, so neither side may block, allocate or take a lock.
///
/// The ring also owns the latency policy. The iPad and the Mac run on
/// different clocks, so the fill level drifts; `Read` keeps it near
/// `targetFrames` by skipping ahead when too much audio piled up (including
/// audio that accumulated while no application was recording).
class MicrophoneRingBuffer {
public:
    static constexpr size_t kCapacityFrames = 1 << 15;  // ~680 ms at 48 kHz
    static constexpr size_t kTargetFrames = 48 * 30;    // 30 ms
    static constexpr size_t kMaximumFrames = 48 * 80;   // 80 ms

    MicrophoneRingBuffer() : samples_(kCapacityFrames, 0.0f) {}

    /// Producer side. Drops the newest audio when full instead of blocking.
    void Write(const float* source, size_t frameCount) {
        const uint64_t write = write_.load(std::memory_order_relaxed);
        const uint64_t read = read_.load(std::memory_order_acquire);

        const size_t free = kCapacityFrames - static_cast<size_t>(write - read);
        const size_t count = std::min(frameCount, free);

        for (size_t i = 0; i < count; i++) {
            samples_[(write + i) & (kCapacityFrames - 1)] = source[i];
        }

        write_.store(write + count, std::memory_order_release);
    }

    /// Consumer side. Fills `frameCount` frames, with silence while the
    /// buffer is refilling after an underrun or before the iPad has started.
    void Read(float* destination, size_t frameCount) {
        const uint64_t write = write_.load(std::memory_order_acquire);
        uint64_t read = read_.load(std::memory_order_relaxed);

        size_t available = static_cast<size_t>(write - read);

        if (available > kMaximumFrames) {
            read = write - kTargetFrames;
            available = kTargetFrames;
        }

        if (!primed_) {
            // Wait for a little audio so the first callbacks don't underrun again.
            if (available < kTargetFrames / 2) {
                std::memset(destination, 0, frameCount * sizeof(float));
                read_.store(read, std::memory_order_release);
                return;
            }

            primed_ = true;
        }

        if (available < frameCount) {
            std::memset(destination, 0, frameCount * sizeof(float));
            primed_ = false;
            read_.store(read, std::memory_order_release);
            return;
        }

        for (size_t i = 0; i < frameCount; i++) {
            destination[i] = samples_[(read + i) & (kCapacityFrames - 1)];
        }

        read_.store(read + frameCount, std::memory_order_release);
    }

private:
    std::vector<float> samples_;
    std::atomic<uint64_t> write_{0};
    std::atomic<uint64_t> read_{0};
    bool primed_ = false;  // consumer thread only
};

}  // namespace neara
