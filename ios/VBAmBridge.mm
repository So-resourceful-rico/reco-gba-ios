#import "VBAmBridge.h"

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cmath>
#include <cstdarg>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

#include <AudioToolbox/AudioToolbox.h>
#include <TargetConditionals.h>
#include <dispatch/dispatch.h>
#import <AVFoundation/AVFoundation.h>
#import <Foundation/Foundation.h>

#include "core/base/file_util.h"
#include "core/base/message.h"
#include "core/base/null_sound_driver.h"
#include "core/base/sizes.h"
#include "core/base/sound_driver.h"
#include "core/base/system.h"
#include "core/gb/gb.h"
#include "core/gb/gbGlobals.h"
#include "core/gb/gbSound.h"
#include "core/gba/gba.h"
#include "core/gba/gbaEeprom.h"
#include "core/gba/gbaFlash.h"
#include "core/gba/gbaGlobals.h"
#include "core/gba/gbaSound.h"

// ---------------------------------------------------------------------------
// Globals the core expects its host to provide
// ---------------------------------------------------------------------------

struct CoreOptions coreOptions;
int emulating = 0;

uint8_t systemColorMap8[0x10000];
uint16_t systemColorMap16[0x10000];
uint32_t systemColorMap32[0x10000];
uint16_t systemGbPalette[24];
int systemRedShift = 3;
int systemGreenShift = 11;
int systemBlueShift = 19;
int systemColorDepth = 32;
int systemVerbose = 0;
int systemFrameSkip = 0;
int systemSaveUpdateCounter = 0;
int systemSpeed = 0;
void (*dbgOutput)(const char*, uint32_t) = nullptr;
void (*dbgSignal)(int, int) = nullptr;

namespace {

std::atomic<uint32_t> g_keys{0};
std::atomic<bool> g_running{false};
std::atomic<bool> g_shutdown{false};
std::atomic<bool> g_frame_done{false};
// Counts frames where the core did not signal completion quickly enough.
// A stalled frame must never terminate the emulation session: screen lock can
// interrupt RemoteIO for seconds, and the old timeout used to kill the loop.
std::atomic<int> g_frame_timeouts{0};
// Host-side pause: the emulated CPU simply stops, so the game's own in-game
// clock / play time freezes too (unlike just hiding the picture).
std::atomic<bool> g_paused{false};
std::atomic<bool> g_muted{false};
// 100 = real time. Other rates resample the PCM to the hardware rate before
// feeding the ring, so music is preserved at any speed without pitch shift.
std::atomic<int> g_throttle_percent{100};
// emuReadState/emuWriteState rebuild the entire core (registers, RAM, APU,
// DMA) in place, while emuMain runs on the emulation thread. They must never
// overlap: a load racing a frame used to have its state immediately
// overwritten (loads that silently did nothing) and left the APU's PCM/DMA
// state inconsistent (persistent harsh noise). Recursive so a save triggered
// from inside a frame cannot self-deadlock.
std::recursive_mutex g_core_mutex;
EmulatedSystem* g_core = nullptr;
// Battery (.sav) target for the loaded ROM; empty when nothing is loaded.
std::string g_battery_path;
bool g_battery_loaded = false;
int g_battery_writes = 0;
int g_width = 240;
int g_height = 160;
int g_stride = 241;

constexpr long kSampleRate = 44100;

// ---------------------------------------------------------------------------
// Minimal lock-free SPSC ring buffer for PCM samples
// ---------------------------------------------------------------------------

class PCMRing {
public:
    explicit PCMRing(size_t capacity) : buffer_(capacity), mask_(capacity - 1) {}

    size_t write(const int16_t* samples, size_t count) {
        const size_t w = write_pos_.load(std::memory_order_relaxed);
        const size_t r = read_pos_.load(std::memory_order_acquire);
        const size_t used = w - r;
        const size_t free_space = buffer_.size() - used;
        const size_t n = count < free_space ? count : free_space;
        for (size_t i = 0; i < n; ++i)
            buffer_[(w + i) & mask_] = samples[i];
        write_pos_.store(w + n, std::memory_order_release);
        return n;
    }

    size_t read(int16_t* samples, size_t count) {
        // Speed changes make whatever is buffered stale: the consumer is the
        // only writer of read_pos_, so it can safely drop the backlog.
        if (reset_requested_.exchange(false, std::memory_order_acq_rel))
            read_pos_.store(write_pos_.load(std::memory_order_acquire),
                            std::memory_order_release);

        const size_t r = read_pos_.load(std::memory_order_relaxed);
        const size_t w = write_pos_.load(std::memory_order_acquire);
        const size_t available = w - r;
        const size_t n = count < available ? count : available;
        for (size_t i = 0; i < n; ++i)
            samples[i] = buffer_[(r + i) & mask_];
        read_pos_.store(r + n, std::memory_order_release);
        return n;
    }

    size_t available() const {
        return write_pos_.load(std::memory_order_acquire) -
               read_pos_.load(std::memory_order_acquire);
    }

    /// Asks the consumer to throw away everything buffered (e.g. after a
    /// playback rate change).
    void request_reset() { reset_requested_.store(true, std::memory_order_release); }

private:
    std::vector<int16_t> buffer_;
    size_t mask_;
    std::atomic<size_t> read_pos_{0};
    std::atomic<size_t> write_pos_{0};
    std::atomic<bool> reset_requested_{false};
};

// ---------------------------------------------------------------------------
// RemoteIO-backed SoundDriver
// ---------------------------------------------------------------------------

// AVAudioSession has to be live before RemoteIO will emit anything. Use the
// Ambient category so the hardware silent switch (ringer switch) mutes the app,
// which is what the user expects. Ambient also mixes with other apps' audio.
static bool configure_audio_session() {
    static dispatch_once_t once;
    static bool ok = false;
    dispatch_once(&once, ^{
        AVAudioSession* session = [AVAudioSession sharedInstance];
        NSError* error = nil;
        // Ambient: the ringer/silent switch silences this app. Playback was
        // deliberately immune to it, which is the opposite of the desired
        // behaviour now that the user wants the silent switch to work.
        if (![session setCategory:AVAudioSessionCategoryAmbient
                      withOptions:AVAudioSessionCategoryOptionMixWithOthers
                            error:&error]) {
            fprintf(stderr, "[vbam] audio session category failed: %s\n",
                    error.localizedDescription.UTF8String);
            return;
        }
        // 44100 matches the core's output rate, the system still resamples to
        // whatever the hardware runs at.
        [session setPreferredSampleRate:44100 error:nil];
        if (![session setActive:YES error:&error]) {
            fprintf(stderr, "[vbam] audio session activate failed: %s\n",
                    error.localizedDescription.UTF8String);
            return;
        }
        ok = true;
    });
    return ok;
}

class IOSAudioDriver final : public SoundDriver {
public:
    IOSAudioDriver() : ring_(1 << 16) {}
    ~IOSAudioDriver() override { shutdown(); }

    // Deliberately does not touch CoreAudio: the core calls this from the main
    // thread during ROM load, and AudioUnitInitialize()/setActive: can block for
    // seconds (or forever, in a Simulator with a stuck audio daemon). The
    // AudioUnit is brought up on the emulation thread at the first PCM frame.
    bool init(long sampleRate) override {
        sample_rate_ = sampleRate > 0 ? sampleRate : kSampleRate;
        return true;
    }

    void shutdown() {
        if (observer_) {
            [[NSNotificationCenter defaultCenter] removeObserver:observer_];
            observer_ = nil;
        }
        if (unit_) {
            AudioOutputUnitStop(unit_);
            AudioUnitUninitialize(unit_);
            AudioComponentInstanceDispose(unit_);
            unit_ = nullptr;
        }
    }

    void pause() override {
        if (unit_) AudioOutputUnitStop(unit_);
    }
    void resume() override {
        if (!unit_) return;  // first write() will bring it up
        [[AVAudioSession sharedInstance] setActive:YES error:nil];
        AudioOutputUnitStart(unit_);
    }
    void reset() override { deadline_valid_ = false; }
    void setThrottle(unsigned short) override {}

    // Interpolates `src` (stereo int16 frames) down to `dst_frames` with
    // linear interpolation. At non-1x speeds the core produces more audio per
    // wall-clock second than the hardware can drain; resampling to the
    // wall-clock length keeps the music flowing instead of dropping it. As
    // with a tape fast-forward the pitch rises with speed (true time-stretching
    // is out of scope here) — audible music is the goal.
    static void resample_stereo(const int16_t* src, size_t src_frames,
                                int16_t* dst, size_t dst_frames) {
        const double step = src_frames > 1
            ? static_cast<double>(src_frames - 1) / static_cast<double>(dst_frames)
            : 0.0;
        for (size_t i = 0; i < dst_frames; ++i) {
            const double pos = step * static_cast<double>(i);
            const size_t i0 = static_cast<size_t>(pos);
            const size_t i1 = std::min(i0 + 1, src_frames - 1);
            const double frac = pos - static_cast<double>(i0);
            for (int ch = 0; ch < 2; ++ch) {
                const double a = static_cast<double>(src[i0 * 2 + ch]);
                const double b = static_cast<double>(src[i1 * 2 + ch]);
                double v = a + (b - a) * frac;
                v = std::max(-32768.0, std::min(32767.0, v));
                dst[i * 2 + ch] = static_cast<int16_t>(v);
            }
        }
    }

    void write(uint16_t* finalWave, int length) override {
        if (length <= 0)
            return;

        start_audio_unit();

        // Non-libretro builds hand us a byte count; stereo frames are 4 bytes.
        const int16_t* pcm = reinterpret_cast<const int16_t*>(finalWave);
        const size_t in_frames = static_cast<size_t>(length) / 4;
        const size_t in_samples = in_frames * 2;
        const int pct = g_throttle_percent.load(std::memory_order_relaxed);
        const bool interrupted = interrupted_.load(std::memory_order_acquire);

        written_frames_.fetch_add(static_cast<int64_t>(in_frames),
                                  std::memory_order_relaxed);

        // Peak of what the core produced, independent of the AudioUnit, so a
        // silent game and a broken output path can be told apart.
        {
            int16_t loudest = 0;
            for (size_t i = 0; i < in_samples; ++i) {
                int16_t v = pcm[i];
                if (v < 0) v = static_cast<int16_t>(-v);
                if (v > loudest) loudest = v;
            }
            if (loudest > gen_peak_.load(std::memory_order_relaxed))
                gen_peak_.store(loudest, std::memory_order_relaxed);
        }

        // Screen lock / call / Siri stops the hardware draining the ring. Do
        // not feed it (it would overflow and stall every write); the audio
        // clock is unavailable in that state, so wall-clock pacing takes over.
        // coreOptions.speedup is VBA's own turbo key, kept silent by design.
        const bool feed_ring = unit_ && !interrupted && !coreOptions.speedup && pct > 0;
        if (feed_ring && in_frames > 0) {
            if (pct == 100) {
                ring_.write(pcm, in_samples);
            } else {
                // Compress/expand to wall-clock length so the ring drains at
                // the hardware rate and the audio pacing clock stays valid.
                // At 2x the core hands us twice the frames per second, so we
                // resample to half: the music stays audible (pitched up).
                const double ratio = static_cast<double>(pct) / 100.0;
                const size_t out_frames = std::max<size_t>(
                    1, static_cast<size_t>(std::llround(
                           static_cast<double>(in_frames) / ratio)));
                if (resample_.size() < out_frames * 2)
                    resample_.resize(out_frames * 2);
                resample_stereo(pcm, in_frames, resample_.data(), out_frames);
                ring_.write(resample_.data(), out_frames * 2);
            }
        }

        // Pace the emulation to the audio clock: block until the ring has
        // drained to roughly two frames of audio. This tracks the hardware
        // clock directly, so a mismatch with our monotonic clock cannot build
        // up into drift, dropouts or a slowly growing latency.
        bool audio_pacing_failed = false;
        if (feed_ring) {
            // Keep ~100 ms of audio queued. One frame (16 ms) was not enough
            // on the phone: the hardware sometimes drained the ring between
            // two emulation frames, so the render callback had to output
            // silence — heard as crackling / "broken" music. A deeper buffer
            // absorbs that jitter without a noticeable delay.
            const size_t target = static_cast<size_t>(sample_rate_ / 5);
            const auto start = Clock::now();
            while (ring_.available() > target) {
                // A stopped unit (route change, device switch) must not freeze
                // the game: give up after 100 ms and fall back to the clock.
                if (Clock::now() - start > std::chrono::milliseconds(100)) {
                    audio_pacing_failed = true;
                    break;
                }
                std::this_thread::sleep_for(std::chrono::microseconds(500));
            }
            if (!audio_pacing_failed) {
                deadline_valid_ = false;  // clock is not driving right now
                return;
            }
        }

        // No output unit, an interrupted session, or fast-forward: fall back
        // to wall-clock pacing, the same strategy NullSoundDriver uses.
        const double frames = static_cast<double>(in_frames);
        const double rate = static_cast<double>(sample_rate_) * (pct / 100.0);
        if (rate <= 0.0)
            return;
        const auto play_time = std::chrono::duration_cast<Clock::duration>(
            std::chrono::duration<double>(frames / rate));
        const auto now = Clock::now();
        if (!deadline_valid_) {
            deadline_ = now;
            deadline_valid_ = true;
        }
        deadline_ += play_time;
        if (deadline_ > now)
            std::this_thread::sleep_until(deadline_);
        else if (now - deadline_ > std::chrono::milliseconds(250))
            deadline_ = now;
    }

    int64_t written_frames() const { return written_frames_.load(); }
    int64_t played_frames() const { return played_frames_.load(); }
    int peak() const { return peak_.load(); }
    int gen_peak() const { return gen_peak_.load(); }
    int underruns() const { return underruns_.load(); }
    bool has_unit() const { return unit_ != nullptr; }

    /// Drops anything already buffered in the ring. Called when the playback
    /// rate changes so the next start does not replay stale audio.
    void flush() { ring_.request_reset(); }

private:
    using Clock = std::chrono::steady_clock;

    // Called from the emulation thread only.
    void start_audio_unit() {
        if (attempted_)
            return;
        attempted_ = true;

        if (!configure_audio_session())
            return;

        AudioComponentDescription desc{};
        desc.componentType = kAudioUnitType_Output;
        desc.componentSubType = kAudioUnitSubType_RemoteIO;
        desc.componentManufacturer = kAudioUnitManufacturer_Apple;
        AudioComponent component = AudioComponentFindNext(nullptr, &desc);
        if (!component || AudioComponentInstanceNew(component, &unit_) != noErr) {
            fprintf(stderr, "[vbam] RemoteIO instance failed\n");
            unit_ = nullptr;
            return;
        }

        AudioStreamBasicDescription format{};
        format.mSampleRate = static_cast<Float64>(sample_rate_);
        format.mFormatID = kAudioFormatLinearPCM;
        format.mFormatFlags = kLinearPCMFormatFlagIsSignedInteger |
                              kLinearPCMFormatFlagIsPacked;
        format.mBytesPerPacket = 4;
        format.mFramesPerPacket = 1;
        format.mBytesPerFrame = 4;
        format.mChannelsPerFrame = 2;
        format.mBitsPerChannel = 16;

        // The render callback and the client format both belong to the INPUT
        // scope of element 0: "what the app feeds the output unit". Setting
        // them on the output scope accepts the format but never calls back,
        // which is how this ended up completely mute.
        OSStatus status = AudioUnitSetProperty(
            unit_, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0,
            &format, sizeof(format));
        if (status != noErr) {
            fprintf(stderr, "[vbam] StreamFormat failed: %d\n", (int)status);
            teardown();
            return;
        }

        AURenderCallbackStruct callback{};
        callback.inputProc = render_callback;
        callback.inputProcRefCon = this;
        status = AudioUnitSetProperty(unit_, kAudioUnitProperty_SetRenderCallback,
                                      kAudioUnitScope_Input, 0, &callback,
                                      sizeof(callback));
        if (status != noErr) {
            fprintf(stderr, "[vbam] SetRenderCallback failed: %d\n", (int)status);
            teardown();
            return;
        }

        status = AudioUnitInitialize(unit_);
        if (status != noErr) {
            fprintf(stderr, "[vbam] AudioUnitInitialize failed: %d\n", (int)status);
            teardown();
            return;
        }

        // Start the unit regardless of the core's paused flag: the ring buffer
        // is empty right now, silence is the correct output until frames land.
        status = AudioOutputUnitStart(unit_);
        if (status != noErr) {
            fprintf(stderr, "[vbam] AudioOutputUnitStart failed: %d\n", (int)status);
            teardown();
            return;
        }

        // A phone call / Siri / screen lock stops the unit and deactivates the
        // session, so re-arm both when the interruption ends.
        observer_ = [[NSNotificationCenter defaultCenter]
            addObserverForName:AVAudioSessionInterruptionNotification
                        object:nil
                         queue:[NSOperationQueue mainQueue]
                    usingBlock:^(NSNotification* note) {
            // Safe: the observer is removed in shutdown(), which always runs
            // before this object's storage disappears.
            IOSAudioDriver* self = this;
            NSUInteger type = [note.userInfo[AVAudioSessionInterruptionTypeKey]
                                  unsignedIntegerValue];
            if (type == AVAudioSessionInterruptionTypeBegan) {
                // Screen lock / phone call: the hardware stops draining the
                // ring. Mark it so write() paces by the clock instead of
                // blocking on a buffer nobody consumes.
                self->interrupted_.store(true, std::memory_order_release);
                self->flush();
                return;
            }
            self->interrupted_.store(false, std::memory_order_release);
            if (!self->unit_) return;
            self->flush();  // discard audio produced while interrupted
            [[AVAudioSession sharedInstance] setActive:YES error:nil];
            AudioOutputUnitStart(self->unit_);
        }];

        fprintf(stderr, "[vbam] RemoteIO started at %ld Hz\n", sample_rate_);
    }

    void teardown() {
        if (unit_) {
            AudioOutputUnitStop(unit_);
            AudioUnitUninitialize(unit_);
            AudioComponentInstanceDispose(unit_);
            unit_ = nullptr;
        }
    }

    static OSStatus render_callback(void* ref, AudioUnitRenderActionFlags*,
                                    const AudioTimeStamp*, UInt32, UInt32 frame_count,
                                    AudioBufferList* io_data) {
        auto* self = static_cast<IOSAudioDriver*>(ref);
        if (!io_data || io_data->mNumberBuffers == 0)
            return noErr;
        AudioBuffer& buffer = io_data->mBuffers[0];
        auto* output = static_cast<int16_t*>(buffer.mData);
        const size_t wanted = static_cast<size_t>(frame_count) * 2;
        const size_t capacity = buffer.mDataByteSize / sizeof(int16_t);
        const size_t n = self->ring_.read(output, wanted < capacity ? wanted : capacity);
        if (n < wanted) {
            // A gap here is audible as a click. Counted so we can tell whether
            // a pacing change actually removed the underruns.
            self->underruns_.fetch_add(1, std::memory_order_relaxed);
            memset(output + n, 0, (wanted - n) * sizeof(int16_t));
        }

        self->played_frames_.fetch_add(frame_count, std::memory_order_relaxed);

        // Muting happens on the way out to the hardware, so the ring keeps
        // draining at the hardware rate: pacing stays correct and unmuting is
        // instant instead of replaying a backlog. Peak is measured after this
        // so it reports what actually reached the speaker.
        if (g_muted.load(std::memory_order_relaxed))
            memset(output, 0, n * sizeof(int16_t));

        int16_t loudest = 0;
        for (size_t i = 0; i < n; ++i) {
            int16_t v = output[i];
            if (v < 0) v = static_cast<int16_t>(-v);
            if (v > loudest) loudest = v;
        }
        if (loudest > self->peak_.load(std::memory_order_relaxed))
            self->peak_.store(loudest, std::memory_order_relaxed);
        return noErr;
    }

    PCMRing ring_;
    // Reused scratch buffer for non-1x playback resampling; avoids a heap
    // allocation on every audio frame while fast-forwarding.
    std::vector<int16_t> resample_;
    AudioUnit unit_ = nullptr;
    id observer_ = nil;
    std::atomic<bool> interrupted_{false};
    bool attempted_ = false;
    long sample_rate_ = kSampleRate;
    bool deadline_valid_ = false;
    Clock::time_point deadline_{};
    std::atomic<int64_t> written_frames_{0};
    std::atomic<int64_t> played_frames_{0};
    std::atomic<int> peak_{0};
    std::atomic<int> gen_peak_{0};
    std::atomic<int> underruns_{0};
};

// Non-owning: the core owns the driver instance and destroys it through
// soundShutdown(). This pointer only exists so the Swift side can read audio
// diagnostics, and is cleared as soon as the driver goes away.
std::atomic<IOSAudioDriver*> g_audio_driver{nullptr};

/// Throws away buffered PCM after a playback rate change.
void flush_audio_buffer() {
    IOSAudioDriver* driver = g_audio_driver.load(std::memory_order_acquire);
    if (driver)
        driver->flush();
}

void init_color_map() {
    for (int i = 0; i < 0x10000; ++i) {
        const uint32_t r5 = static_cast<uint32_t>(i & 0x1f);
        const uint32_t g5 = static_cast<uint32_t>((i >> 5) & 0x1f);
        const uint32_t b5 = static_cast<uint32_t>((i >> 10) & 0x1f);
        systemColorMap32[i] = 0xFF000000u | (r5 << systemRedShift) |
                              (g5 << systemGreenShift) | (b5 << systemBlueShift);
    }
}

}  // namespace

// ---------------------------------------------------------------------------
// Host callbacks required by vbam-core
// ---------------------------------------------------------------------------

void log(const char* fmt, ...) {
    char buffer[2048];
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(buffer, sizeof(buffer), fmt, ap);
    va_end(ap);
    fprintf(stderr, "[vbam] %s", buffer);
}

void systemMessage(const char* fmt, ...) {
    char buffer[1024];
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(buffer, sizeof(buffer), fmt, ap);
    va_end(ap);
    fprintf(stderr, "[vbam] %s\n", buffer);
}

void systemMessage(int, const char* fmt, ...) {
    char buffer[1024];
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(buffer, sizeof(buffer), fmt, ap);
    va_end(ap);
    fprintf(stderr, "[vbam] %s\n", buffer);
}

void systemScreenMessage(const char* msg) { fprintf(stderr, "[vbam] %s\n", msg); }
void systemSetTitle(const char*) {}
void systemShowSpeed(int) {}
void systemScreenCapture(int) {}
void system10Frames() {}
void systemGbPrint(uint8_t*, int, int, int, int, int) {}
bool systemPauseOnFrame() { return false; }
bool systemCanChangeSoundQuality() { return true; }

void systemDrawScreen() { g_frame_done.store(true, std::memory_order_release); }
void systemFrame() { g_frame_done.store(true, std::memory_order_release); }
void systemSendScreen() {}

bool systemReadJoypads() { return true; }
uint32_t systemReadJoypad(int which) {
    return which == 0 || which == -1 ? g_keys.load(std::memory_order_relaxed) : 0;
}

uint32_t systemGetClock() {
    using namespace std::chrono;
    return static_cast<uint32_t>(duration_cast<milliseconds>(
        steady_clock::now().time_since_epoch()).count());
}

void systemOnWriteDataToSoundBuffer(const uint16_t*, int) {}
void systemOnSoundShutdown() {
    // The core has already destroyed the driver by the time it calls this.
    g_audio_driver.store(nullptr);
}

std::unique_ptr<SoundDriver> systemSoundInit() {
    // Escape hatch for environments with a wedged audio daemon (some Simulator
    // installs): VBAM_NO_AUDIO=1 keeps emulation running silently.
    if (getenv("VBAM_NO_AUDIO")) {
        fprintf(stderr, "[vbam] audio disabled by VBAM_NO_AUDIO\n");
        return std::make_unique<NullSoundDriver>();
    }

    auto driver = std::make_unique<IOSAudioDriver>();
    if (!driver->init(soundGetSampleRate())) {
        fprintf(stderr, "[vbam] audio unavailable, using null driver\n");
        g_audio_driver.store(nullptr);
        return std::make_unique<NullSoundDriver>();
    }
    g_audio_driver.store(driver.get());
    return std::unique_ptr<SoundDriver>(driver.release());
}

void systemUpdateMotionSensor() {}
int systemGetSensorX() { return 2047; }
int systemGetSensorY() { return 2047; }
int systemGetSensorZ() { return 0; }
uint8_t systemGetSensorDarkness() { return 0; }
void systemCartridgeRumble(bool) {}
void systemPossibleCartridgeRumble(bool) {}
void updateRumbleFrame() {}
void systemGbBorderOn() {}

// ---------------------------------------------------------------------------
// Swift-facing C API
// ---------------------------------------------------------------------------

bool vbam_load_rom(const uint8_t* data, int size, const char* name) {
    if (!data || size <= 0 || !name)
        return false;

    vbam_shutdown();
    g_shutdown.store(false);
    g_paused.store(false);
    g_frame_done.store(false);
    g_throttle_percent.store(100);
    init_color_map();
    coreOptions.skipBios = true;
    coreOptions.useBios = 0;
    coreOptions.throttle = 100;
    coreOptions.speedup = false;
    coreOptions.cheatsEnabled = 1;
    // Re-detect the mapper for every load; a stale type from a previous game
    // would otherwise skip detection entirely.
    coreOptions.saveType = GBA_SAVE_AUTO;

    IMAGE_TYPE type = utilFindType(name);
    if (type == IMAGE_UNKNOWN)
        return false;

    if (type == IMAGE_GBA) {
        if (!CPULoadRomData(reinterpret_cast<const char*>(data), size))
            return false;
        g_core = &GBASystem;
        g_width = gbaWidth;
        g_height = gbaHeight;
        g_stride = 241;

        // CPULoadRomData() leaves the save mapper unresolved; a game whose
        // mapper is unmapped never gets past its first white frame. Mirror what
        // the desktop frontends do right after loading: detect the save type
        // from the image, then size EEPROM/FLASH accordingly.
        if (coreOptions.saveType == GBA_SAVE_AUTO)
            flashDetectSaveType(size);
        if (coreOptions.saveType == GBA_SAVE_EEPROM)
            eepromSetSize(SIZE_EEPROM_512);

        CPUInit("", false);
        // CPUReset() writes NR52 through BIOS_RegisterRamReset(), which
        // requires gb_apu to exist. soundSetSampleRate() is a no-op when the
        // requested rate matches the default, so initialize explicitly.
        if (!soundInit())
            return false;
        CPUReset();
    } else {
        gbBorderOn = false;
        systemGbPalette[0] = 0x7FFF;
        systemGbPalette[1] = 0x56B5;
        systemGbPalette[2] = 0x294A;
        systemGbPalette[3] = 0x0000;
        for (int i = 4; i < 24; ++i)
            systemGbPalette[i] = systemGbPalette[i & 3];

        if (!gbLoadRomData(reinterpret_cast<const char*>(data),
                           static_cast<size_t>(size)))
            return false;
        g_core = &GBSystem;
        g_width = kGBWidth;
        g_height = kGBHeight;
        g_stride = g_width;
        gbGetHardwareType();
        gbCPUInit("", false);
        if (!soundInit())
            return false;
        gbSoundSetSampleRate(kSampleRate);
        gbSoundSetDeclicking(true);
        gbReset();
    }

    // Restore the in-game save (flash / EEPROM / SRAM) before the game can
    // read it. A missing .sav is normal on a first run.
    if (!g_battery_path.empty()) {
        g_battery_loaded = g_core->emuReadBattery(g_battery_path.c_str());
        if (g_battery_loaded)
            fprintf(stderr, "[vbam] battery loaded: %s\n", g_battery_path.c_str());
    }

    emulating = 1;
    g_frame_done.store(false);
    g_running.store(true);
    return true;
}

bool vbam_run_frame() {
    if (!g_core || !g_running.load() || g_shutdown.load())
        return false;

    // Paused: return success without touching the emulated clock, so the game
    // itself is frozen (its own timers stop) rather than merely hidden.
    if (g_paused.load(std::memory_order_acquire))
        return true;

    // Hold the core lock while the CPU runs. A savestate load rebuilds the
    // same globals in place and must not overlap a frame.
    std::lock_guard<std::recursive_mutex> lock(g_core_mutex);

    g_frame_done.store(false, std::memory_order_release);
    // A slow frame is not a fatal error. Screen lock / audio interruptions can
    // stall pacing for many seconds; returning false here used to make the
    // Swift loop exit and drop the ROM, which looked like a random reload.
    // Keep the session alive and let the next call try again.
    const auto deadline = std::chrono::steady_clock::now() + std::chrono::seconds(12);
    while (!g_frame_done.load(std::memory_order_acquire) && !g_shutdown.load()) {
        g_core->emuMain(g_core->emuCount);
        if (std::chrono::steady_clock::now() > deadline) {
            g_frame_timeouts.fetch_add(1, std::memory_order_relaxed);
            g_frame_done.store(true, std::memory_order_release);
            break;
        }
    }
    if (g_shutdown.load())
        return false;

    // The game raised SYSTEM_SAVE_UPDATED when it touched flash/EEPROM. Wait a
    // few frames for the write burst to settle, then commit the .sav so an
    // in-game save survives the app being killed.
    if (systemSaveUpdateCounter > SYSTEM_SAVE_NOT_UPDATED &&
        --systemSaveUpdateCounter == SYSTEM_SAVE_NOT_UPDATED &&
        g_core && !g_battery_path.empty()) {
        if (g_core->emuWriteBattery(g_battery_path.c_str()))
            ++g_battery_writes;
    }

    return g_running.load();
}

void vbam_set_key(uint32_t mask, bool pressed) {
    if (pressed)
        g_keys.fetch_or(mask, std::memory_order_relaxed);
    else
        g_keys.fetch_and(~mask, std::memory_order_relaxed);
}

const uint8_t* vbam_framebuffer() { return g_pix; }
int vbam_frame_width() { return g_width; }
int vbam_frame_height() { return g_height; }
int vbam_frame_stride() { return g_stride; }

bool vbam_save_state(const char* path) {
    if (!g_core)
        return false;
    // Snapshot the whole core (incl. APU) while no emuMain frame is running.
    std::lock_guard<std::recursive_mutex> lock(g_core_mutex);
    return g_core->emuWriteState(path);
}

bool vbam_load_state(const char* path) {
    if (!g_core)
        return false;
    std::lock_guard<std::recursive_mutex> lock(g_core_mutex);
    bool ok = g_core->emuReadState(path);
    if (ok) {
        // emuReadState -> soundReadGame() resets the APU and restores its
        // DMA/FIFO state. PCM buffered before the load belongs to the old
        // state; replaying it against the freshly restored APU produces the
        // harsh, persistent noise reported after repeated loads. Drop it so
        // audio restarts cleanly from the new state.
        flush_audio_buffer();
    }
    return ok;
}

bool vbam_save_battery(const char* path) {
    if (!g_core || !path)
        return false;
    // Export / background flush runs on the main thread. Without the core
    // lock it can race emuMain's flash/EEPROM writes and corrupt the core.
    std::lock_guard<std::recursive_mutex> lock(g_core_mutex);
    return g_core->emuWriteBattery(path);
}

bool vbam_load_battery(const char* path) {
    if (!g_core || !path)
        return false;
    std::lock_guard<std::recursive_mutex> lock(g_core_mutex);
    return g_core->emuReadBattery(path);
}

void vbam_request_stop() {
    g_shutdown.store(true);
    g_running.store(false);
}

void vbam_set_paused(bool paused) {
    g_paused.store(paused, std::memory_order_release);
}

bool vbam_is_paused(void) { return g_paused.load(std::memory_order_acquire); }

void vbam_set_muted(bool muted) {
    g_muted.store(muted, std::memory_order_release);
}

bool vbam_is_muted(void) { return g_muted.load(std::memory_order_acquire); }

void vbam_set_speed(float speed) {
    long pct = lroundf(speed * 100.0f);
    if (pct < 25) pct = 25;
    if (pct > 800) pct = 800;
    if (pct == g_throttle_percent.load(std::memory_order_relaxed))
        return;
    g_throttle_percent.store(static_cast<int>(pct), std::memory_order_release);
    // Other core paths still consult the option, so keep it in sync.
    coreOptions.throttle = static_cast<uint32_t>(pct);
    flush_audio_buffer();
}

float vbam_get_speed(void) {
    return g_throttle_percent.load(std::memory_order_acquire) / 100.0f;
}

void vbam_set_battery_path(const char* path) {
    g_battery_path = path ? path : "";
    g_battery_loaded = false;
    g_battery_writes = 0;
}

bool vbam_battery_save() {
    if (!g_core || g_battery_path.empty())
        return false;
    std::lock_guard<std::recursive_mutex> lock(g_core_mutex);
    if (!g_core->emuWriteBattery(g_battery_path.c_str()))
        return false;
    ++g_battery_writes;
    return true;
}

bool vbam_battery_loaded() { return g_battery_loaded; }
int vbam_battery_write_count() { return g_battery_writes; }

bool vbam_audio_active() {
    IOSAudioDriver* driver = g_audio_driver.load();
    return driver && driver->has_unit();
}

void vbam_audio_stats(int64_t* written_frames, int64_t* played_frames, int* peak) {
    IOSAudioDriver* driver = g_audio_driver.load();
    if (written_frames)
        *written_frames = driver ? driver->written_frames() : 0;
    if (played_frames)
        *played_frames = driver ? driver->played_frames() : 0;
    if (peak) {
        // What actually reached the hardware: zero while muted, even though the
        // core is still producing PCM.
        *peak = driver ? driver->peak() : 0;
    }
}

int vbam_audio_gen_peak(void) {
    IOSAudioDriver* driver = g_audio_driver.load();
    return driver ? driver->gen_peak() : 0;
}

int vbam_audio_underruns(void) {
    IOSAudioDriver* driver = g_audio_driver.load();
    return driver ? driver->underruns() : 0;
}

int vbam_frame_timeouts(void) {
    return g_frame_timeouts.load(std::memory_order_relaxed);
}

void vbam_shutdown() {
    vbam_request_stop();
    if (g_core) {
        if (!g_battery_path.empty())
            g_core->emuWriteBattery(g_battery_path.c_str());
        g_core->emuCleanUp();
        g_core = nullptr;
    }
    emulating = 0;
    // emuCleanUp() already ran soundShutdown(); just drop the alias.
    g_audio_driver.store(nullptr);
    g_keys.store(0);
}
