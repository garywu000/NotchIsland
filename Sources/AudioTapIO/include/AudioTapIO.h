#pragma once
#include <CoreAudio/CoreAudio.h>
#include <stdbool.h>
#include <stdint.h>
typedef struct AudioTapContext AudioTapContext;
typedef struct {
    uint32_t tap_stream_index, output_stream_index, tap_channels, output_channels;
    double sample_rate;
    bool tap_non_interleaved, output_non_interleaved;
} AudioTapFormatConfig;
AudioTapContext * _Nullable audio_tap_context_create(AudioTapFormatConfig config, float initial_gain, bool muted);
void audio_tap_context_destroy(AudioTapContext * _Nonnull ctx);
void audio_tap_context_set_gain(AudioTapContext * _Nonnull ctx, float gain);
void audio_tap_context_set_muted(AudioTapContext * _Nonnull ctx, bool muted);
void audio_tap_context_set_active(AudioTapContext * _Nonnull ctx, bool active);
uint64_t audio_tap_context_heartbeat(const AudioTapContext * _Nonnull ctx);
double audio_tap_context_rms(const AudioTapContext * _Nonnull ctx);
bool audio_tap_input_stream_enabled(uint32_t index, uint32_t stream_count);
OSStatus audio_tap_disable_hardware_inputs(AudioObjectID device, AudioDeviceIOProcID _Nonnull proc, uint32_t stream_count);
OSStatus audio_tap_create_io_proc(AudioObjectID device, AudioTapContext * _Nonnull ctx, AudioDeviceIOProcID _Nullable * _Nonnull proc);
OSStatus audio_tap_io_proc(AudioObjectID device, const AudioTimeStamp * _Nonnull now,
    const AudioBufferList * _Nullable input_data, const AudioTimeStamp * _Nonnull input_time,
    AudioBufferList * _Nullable output_data, const AudioTimeStamp * _Nonnull output_time,
    void * _Nullable client_data);

// Listen-only level meter for the live waveform: six bands from five one-pole filters per sample — no FFT,
// no allocation, no locks on the audio thread.
typedef struct AudioLevelContext AudioLevelContext;
AudioLevelContext * _Nullable audio_level_context_create(AudioTapFormatConfig config);
void audio_level_context_destroy(AudioLevelContext * _Nonnull ctx);
void audio_level_context_set_active(AudioLevelContext * _Nonnull ctx, bool active);
/// Latest per-band RMS (0…1-ish, linear) into `out[6]`; returns the buffer counter, which stops moving when audio stops.
uint64_t audio_level_context_read(const AudioLevelContext * _Nonnull ctx, float * _Nonnull out);
OSStatus audio_level_create_io_proc(AudioObjectID device, AudioLevelContext * _Nonnull ctx, AudioDeviceIOProcID _Nullable * _Nonnull proc);
/// Pure band split over interleaved stereo or mono float samples, for tests: updates `state[5]`, writes `rms[6]`.
void audio_level_analyze(const float * _Nonnull samples, uint32_t frames, uint32_t channels, double sample_rate,
                         float * _Nonnull state, float * _Nonnull rms);
