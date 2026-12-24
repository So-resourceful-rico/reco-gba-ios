#ifndef VBAM_IOS_BRIDGE_H
#define VBAM_IOS_BRIDGE_H

#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// GBA button bits, matching VBA-M's joypad masks.
enum {
    VBAM_KEY_A      = 1u << 0,
    VBAM_KEY_B      = 1u << 1,
    VBAM_KEY_SELECT = 1u << 2,
    VBAM_KEY_START  = 1u << 3,
    VBAM_KEY_RIGHT  = 1u << 4,
    VBAM_KEY_LEFT   = 1u << 5,
    VBAM_KEY_UP     = 1u << 6,
    VBAM_KEY_DOWN   = 1u << 7,
    VBAM_KEY_R      = 1u << 8,
    VBAM_KEY_L      = 1u << 9,
};

// Loads ROM bytes. `name` is used only to detect GBA vs GB by extension.
// Returns true on success.
bool vbam_load_rom(const uint8_t* data, int size, const char* name);

// Emulates until one video frame is complete. Call from a dedicated thread.
// Returns false when no ROM is loaded or emulation has been shut down.
bool vbam_run_frame(void);

// Press/release a button. Safe to call from the UI thread.
void vbam_set_key(uint32_t mask, bool pressed);

// Framebuffer. GBA is 240x160 visible pixels in a 241-pixel stride.
// In non-libretro 32-bit builds row y starts at (y + 1) * stride.
const uint8_t* vbam_framebuffer(void);
int vbam_frame_width(void);
int vbam_frame_height(void);
int vbam_frame_stride(void);

// Save/load using paths inside the app's sandbox.
bool vbam_save_state(const char* path);
bool vbam_load_state(const char* path);
bool vbam_save_battery(const char* path);
bool vbam_load_battery(const char* path);

// In-game save (flash / EEPROM / SRAM) persistence. Set the .sav path before
// loading a ROM; the bridge restores it on load and writes it back shortly
// after the game saves, so progress survives the app being killed.
void vbam_set_battery_path(const char* path);
bool vbam_battery_save(void);
bool vbam_battery_loaded(void);
int vbam_battery_write_count(void);

// Signals the emulation thread to stop without freeing core state.
void vbam_request_stop(void);

// Emulator-level controls. Pause freezes the emulated CPU, so the game's own
// clock and play time stop as well. Mute only silences the output; playback
// keeps draining so pacing and latency stay untouched.
void vbam_set_paused(bool paused);
bool vbam_is_paused(void);
void vbam_set_muted(bool muted);
bool vbam_is_muted(void);
// Playback rate multiplier: 1.0 = real time. Values other than 1.0 pace by the
// wall clock and silence the speaker, since the PCM cannot be fed to the
// hardware faster than real time.
void vbam_set_speed(float speed);
float vbam_get_speed(void);

// Audio diagnostics: true when the RemoteIO driver (not the silent fallback)
// is driving playback. Counters are cumulative stereo frames. `peak` is what
// actually reached the hardware (zero while muted); vbam_audio_gen_peak() is
// what the core produced, so a silent game and a muted pipeline look different.
bool vbam_audio_active(void);
void vbam_audio_stats(int64_t* written_frames, int64_t* played_frames, int* peak);
int vbam_audio_gen_peak(void);
// AudioUnit render callbacks that ran dry and had to output silence. Should
// stay at zero; a rising count means audible crackling.
int vbam_audio_underruns(void);
// Number of frames that exceeded the safety wait. Should stay at zero; a
// nonzero value means pacing stalled (screen lock, audio interruption).
int vbam_frame_timeouts(void);

// Frees core state. Call after the emulation thread has exited.
void vbam_shutdown(void);

#ifdef __cplusplus
}
#endif

#endif  // VBAM_IOS_BRIDGE_H
