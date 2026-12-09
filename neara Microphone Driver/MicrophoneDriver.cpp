//
//  MicrophoneDriver.cpp
//  neara Microphone Driver
//
//  Created by Helloyunho on 12/8/26.
//

// An Audio Server plug-in that publishes the virtual microphone "neara Microphone".
//
// It behaves as a loopback made of two devices that share one ring buffer:
// a hidden output-only "feed" device that the neara Mac app plays the decoded
// iPad microphone into, and the visible input-only microphone that every other
// application records from. Splitting them keeps a pointless "neara Microphone"
// speaker out of the output device lists. This needs no IPC, which matters
// because the plug-in runs in a sandboxed helper that cannot host services
// other processes can reach.

#include <aspl/Driver.hpp>

#include <CoreAudio/AudioServerPlugIn.h>
#include <CoreFoundation/CoreFoundation.h>

#include <array>
#include <cstring>
#include <memory>

#include "MicrophoneRingBuffer.hpp"

namespace {

constexpr UInt32 kSampleRate = 48000;
constexpr UInt32 kChannelCount = 1;

neara::MicrophoneRingBuffer gRing;

/// Feed device: whatever the Mac app plays lands in the ring.
class FeedIOHandler : public aspl::IORequestHandler {
public:
    void OnWriteMixedOutput(const std::shared_ptr<aspl::Stream>& stream,
        Float64 zeroTimestamp,
        Float64 timestamp,
        const void* bytes,
        UInt32 bytesCount) override
    {
        gRing.Write(static_cast<const float*>(bytes), bytesCount / sizeof(float));
    }
};

/// Microphone device: recording applications drain the ring. The HAL may ask
/// once per recording client for the same cycle, so the first read of a cycle
/// is cached; consuming the ring twice would make the audio skip.
class MicrophoneIOHandler : public aspl::IORequestHandler {
public:
    void OnReadClientInput(const std::shared_ptr<aspl::Client>& client,
        const std::shared_ptr<aspl::Stream>& stream,
        Float64 zeroTimestamp,
        Float64 timestamp,
        void* bytes,
        UInt32 bytesCount) override
    {
        const size_t frameCount = bytesCount / sizeof(float);

        if (frameCount > cycle_.size()) {
            std::memset(bytes, 0, bytesCount);
            return;
        }

        if (!hasCycle_ || timestamp != cycleTimestamp_ || frameCount != cycleFrames_) {
            gRing.Read(cycle_.data(), frameCount);

            hasCycle_ = true;
            cycleTimestamp_ = timestamp;
            cycleFrames_ = frameCount;
        }

        std::memcpy(bytes, cycle_.data(), frameCount * sizeof(float));
    }

private:
    std::array<float, 16384> cycle_{};
    bool hasCycle_ = false;
    Float64 cycleTimestamp_ = 0;
    size_t cycleFrames_ = 0;
};

aspl::StreamParameters MakeStreamParameters(aspl::Direction direction)
{
    aspl::StreamParameters parameters;
    parameters.Direction = direction;

    AudioStreamBasicDescription format{};
    format.mSampleRate = kSampleRate;
    format.mFormatID = kAudioFormatLinearPCM;
    format.mFormatFlags = kAudioFormatFlagIsFloat | kAudioFormatFlagsNativeEndian | kAudioFormatFlagIsPacked;
    format.mBytesPerPacket = sizeof(float) * kChannelCount;
    format.mFramesPerPacket = 1;
    format.mBytesPerFrame = sizeof(float) * kChannelCount;
    format.mChannelsPerFrame = kChannelCount;
    format.mBitsPerChannel = 32;
    parameters.Format = format;

    return parameters;
}

std::shared_ptr<aspl::Device> CreateDevice(const std::shared_ptr<aspl::Context>& context,
    const char* name,
    const char* uid,
    aspl::Direction direction,
    bool canBeDefault,
    const std::shared_ptr<aspl::IORequestHandler>& handler)
{
    aspl::DeviceParameters parameters;
    parameters.Name = name;
    parameters.Manufacturer = "neara";
    parameters.DeviceUID = uid;
    parameters.ModelUID = "neara-microphone";
    parameters.SampleRate = kSampleRate;
    parameters.ChannelCount = kChannelCount;
    parameters.CanBeDefault = canBeDefault;
    parameters.CanBeDefaultForSystemSounds = false;

    auto device = std::make_shared<aspl::Device>(context, parameters);

    device->AddStreamAsync(MakeStreamParameters(direction));
    device->SetIOHandler(handler);

    return device;
}

std::shared_ptr<aspl::Driver> CreateDriver()
{
    auto context = std::make_shared<aspl::Context>();

    auto microphone = CreateDevice(context, "neara Microphone", "neara-microphone",
        aspl::Direction::Input, true, std::make_shared<MicrophoneIOHandler>());

    auto feed = CreateDevice(context, "neara Microphone Feed", "neara-microphone-feed",
        aspl::Direction::Output, false, std::make_shared<FeedIOHandler>());
    feed->SetIsHidden(true);

    auto plugin = std::make_shared<aspl::Plugin>(context);
    plugin->AddDevice(microphone);
    plugin->AddDevice(feed);

    return std::make_shared<aspl::Driver>(context, plugin);
}

}  // namespace

extern "C" void* NearaMicrophoneEntryPoint(CFAllocatorRef allocator, CFUUIDRef typeUUID)
{
    if (!CFEqual(typeUUID, kAudioServerPlugInTypeUUID)) return nullptr;

    // Kept alive for the lifetime of the audio server.
    static std::shared_ptr<aspl::Driver> driver = CreateDriver();

    return driver->GetReference();
}
