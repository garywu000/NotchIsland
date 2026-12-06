#include "AudioTapIO.h"
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>
#include <stddef.h>

struct AudioTapContext {
    AudioTapFormatConfig config;
    _Atomic float gain;
    _Atomic bool muted, active;
    _Atomic uint64_t heartbeat;
    _Atomic double rms;
    float current, target, step;
    uint32_t remaining, ramp_frames;
};
static float clamp(float value) { return isnan(value) ? 1 : fminf(1, fmaxf(0, value)); }
AudioTapContext *audio_tap_context_create(AudioTapFormatConfig config, float gain, bool muted) {
    if (!config.tap_channels || !isfinite(config.sample_rate) || config.sample_rate < 1 || config.sample_rate > 1000000) return NULL;
    AudioTapContext *ctx = calloc(1, sizeof(*ctx));
    if (!ctx) return NULL;
    ctx->config = config;
    atomic_init(&ctx->gain, clamp(gain));
    atomic_init(&ctx->muted, muted);
    atomic_init(&ctx->active, true);
    atomic_init(&ctx->heartbeat, 0);
    atomic_init(&ctx->rms, 0);
    ctx->current = ctx->target = muted ? 0 : clamp(gain);
    ctx->ramp_frames = (uint32_t)fmax(1, config.sample_rate * .008);
    return ctx;
}
void audio_tap_context_destroy(AudioTapContext *ctx) { free(ctx); }
void audio_tap_context_set_gain(AudioTapContext *ctx, float gain) { atomic_store(&ctx->gain, clamp(gain)); }
void audio_tap_context_set_muted(AudioTapContext *ctx, bool muted) { atomic_store(&ctx->muted, muted); }
void audio_tap_context_set_active(AudioTapContext *ctx, bool active) { atomic_store(&ctx->active, active); }
uint64_t audio_tap_context_heartbeat(const AudioTapContext *ctx) { return atomic_load(&ctx->heartbeat); }
double audio_tap_context_rms(const AudioTapContext *ctx) { return atomic_load(&ctx->rms); }

// Keep the SDK callback registration in C so Swift can test nullable buffers.
OSStatus audio_tap_create_io_proc(AudioObjectID device, AudioTapContext *ctx, AudioDeviceIOProcID *proc) {
    return AudioDeviceCreateIOProcID(device, audio_tap_io_proc, ctx, proc);
}

bool audio_tap_input_stream_enabled(uint32_t index, uint32_t stream_count) {
    return stream_count > 0 && index == stream_count - 1;
}
OSStatus audio_tap_disable_hardware_inputs(AudioObjectID device, AudioDeviceIOProcID proc, uint32_t stream_count) {
    if (stream_count <= 1) return noErr;
    size_t size = offsetof(AudioHardwareIOProcStreamUsage, mStreamIsOn) + stream_count * sizeof(UInt32);
    AudioHardwareIOProcStreamUsage *usage = calloc(1, size);
    if (!usage) return kAudioHardwareUnspecifiedError;
    usage->mIOProc = (void *)proc;
    usage->mNumberStreams = stream_count;
    for (uint32_t index = 0; index < stream_count; ++index)
        usage->mStreamIsOn[index] = audio_tap_input_stream_enabled(index, stream_count);
    AudioObjectPropertyAddress address = { kAudioDevicePropertyIOProcStreamUsage, kAudioDevicePropertyScopeInput, kAudioObjectPropertyElementMain };
    OSStatus status = AudioObjectSetPropertyData(device, &address, 0, NULL, (UInt32)size, usage);
    free(usage);
    return status;
}

static const AudioBuffer *channel_buffer(const AudioBufferList *list, uint32_t index, bool planar, uint32_t channel) {
    if (!list) return NULL;
    uint32_t n = index + (planar ? channel : 0);
    return n < list->mNumberBuffers ? &list->mBuffers[n] : NULL;
}
static uint32_t frames(const AudioBuffer *buffer) {
    return buffer && buffer->mData && buffer->mNumberChannels ? buffer->mDataByteSize / sizeof(float) / buffer->mNumberChannels : 0;
}
static float read_sample(const AudioBufferList *list, AudioTapFormatConfig c, uint32_t frame, uint32_t channel) {
    const AudioBuffer *b = channel_buffer(list, c.tap_stream_index, c.tap_non_interleaved, channel);
    uint32_t offset = c.tap_non_interleaved ? 0 : channel;
    return frame < frames(b) && offset < b->mNumberChannels ? ((const float *)b->mData)[frame * b->mNumberChannels + offset] : 0;
}
OSStatus audio_tap_io_proc(AudioObjectID device, const AudioTimeStamp *now, const AudioBufferList *input,
    const AudioTimeStamp *input_time, AudioBufferList *output, const AudioTimeStamp *output_time, void *data) {
    for (uint32_t i = 0; output && i < output->mNumberBuffers; ++i) {
        AudioBuffer *b = &output->mBuffers[i];
        if (b->mData) memset(b->mData, 0, b->mDataByteSize);
    }
    AudioTapContext *ctx = data;
    if (!input || !ctx || !atomic_load(&ctx->active)) return noErr;
    AudioTapFormatConfig c = ctx->config;
    uint32_t count = frames(channel_buffer(input, c.tap_stream_index, c.tap_non_interleaved, 0));
    if (c.output_channels) {
        uint32_t out = frames(channel_buffer(output, c.output_stream_index, c.output_non_interleaved, 0));
        if (out < count) count = out;
    }
    bool muted = atomic_load(&ctx->muted);
    float target = muted ? 0 : atomic_load(&ctx->gain);
    if (target != ctx->target) {
        ctx->target = target;
        ctx->remaining = ctx->ramp_frames;
        ctx->step = (target - ctx->current) / ctx->remaining;
    }
    double energy = 0;
    for (uint32_t f = 0; f < count; ++f) {
        float left = read_sample(input, c, f, 0);
        float right = c.tap_channels > 1 ? read_sample(input, c, f, 1) : left;
        energy += ((double)left * left + (double)right * right) / 2;
        if (ctx->remaining && !--ctx->remaining) ctx->current = ctx->target;
        else if (ctx->remaining) ctx->current += ctx->step;
        for (uint32_t ch = 0; ch < c.output_channels && ch < 2; ++ch) {
            AudioBuffer *b = (AudioBuffer *)channel_buffer(output, c.output_stream_index, c.output_non_interleaved, ch);
            uint32_t offset = c.output_non_interleaved ? 0 : ch;
            if (f < frames(b) && offset < b->mNumberChannels)
                ((float *)b->mData)[f * b->mNumberChannels + offset] = ctx->current * (c.output_channels == 1 ? (left + right) / 2 : ch ? right : left);
        }
    }
    atomic_store(&ctx->rms, count ? sqrt(energy / count) : 0);
    atomic_fetch_add(&ctx->heartbeat, 1);
    return noErr;
}

// MARK: Level meter (live waveform)

// Six bands from five one-pole low-passes (~90 Hz, 250 Hz, 700 Hz, 1.8 kHz, 4.5 kHz): bass, low-mid, mid,
// upper-mid, presence, air. Per sample that's five multiply-adds and six squares — far cheaper than an FFT, and
// the coefficients are computed once per tap, not per buffer.
#define LEVEL_BANDS 6
#define LEVEL_POLES 5

struct AudioLevelContext {
    AudioTapFormatConfig config;
    _Atomic bool active;
    _Atomic uint64_t counter;
    _Atomic float level[LEVEL_BANDS];
    float coef[LEVEL_POLES];
    float state[LEVEL_POLES];
};

static void coefficients(double rate, float *a) {
    static const double cut[LEVEL_POLES] = { 90, 250, 700, 1800, 4500 };
    for (int i = 0; i < LEVEL_POLES; ++i) a[i] = (float)(1 - exp(-2 * M_PI * cut[i] / rate));
}

static inline void split(float x, const float *a, float *state, double *energy) {
    float prev = 0;
    for (int i = 0; i < LEVEL_POLES; ++i) {
        state[i] += a[i] * (x - state[i]);
        float band = state[i] - prev;
        energy[i] += (double)band * band;
        prev = state[i];
    }
    float top = x - prev;
    energy[LEVEL_POLES] += (double)top * top;
}

void audio_level_analyze(const float *samples, uint32_t frames, uint32_t channels, double rate, float *state, float *rms) {
    float a[LEVEL_POLES]; coefficients(rate > 0 ? rate : 48000, a);
    double energy[LEVEL_BANDS] = { 0 };
    for (uint32_t f = 0; f < frames; ++f) {
        float x = samples[f * channels];
        if (channels > 1) x = (x + samples[f * channels + 1]) / 2;
        split(x, a, state, energy);
    }
    for (int b = 0; b < LEVEL_BANDS; ++b) rms[b] = frames ? (float)sqrt(energy[b] / frames) : 0;
}

AudioLevelContext *audio_level_context_create(AudioTapFormatConfig config) {
    if (!config.tap_channels || !isfinite(config.sample_rate) || config.sample_rate < 1 || config.sample_rate > 1000000) return NULL;
    AudioLevelContext *ctx = calloc(1, sizeof(*ctx));
    if (!ctx) return NULL;
    ctx->config = config;
    coefficients(config.sample_rate, ctx->coef);
    atomic_init(&ctx->active, true);
    atomic_init(&ctx->counter, 0);
    for (int b = 0; b < LEVEL_BANDS; ++b) atomic_init(&ctx->level[b], 0);
    return ctx;
}
void audio_level_context_destroy(AudioLevelContext *ctx) { free(ctx); }
void audio_level_context_set_active(AudioLevelContext *ctx, bool active) { atomic_store(&ctx->active, active); }
uint64_t audio_level_context_read(const AudioLevelContext *ctx, float *out) {
    for (int b = 0; b < LEVEL_BANDS; ++b) out[b] = atomic_load(&((AudioLevelContext *)ctx)->level[b]);
    return atomic_load(&ctx->counter);
}

static OSStatus audio_level_io_proc(AudioObjectID device, const AudioTimeStamp *now, const AudioBufferList *input,
    const AudioTimeStamp *input_time, AudioBufferList *output, const AudioTimeStamp *output_time, void *data) {
    for (uint32_t i = 0; output && i < output->mNumberBuffers; ++i) {
        AudioBuffer *b = &output->mBuffers[i];
        if (b->mData) memset(b->mData, 0, b->mDataByteSize);
    }
    AudioLevelContext *ctx = data;
    if (!input || !ctx || !atomic_load(&ctx->active)) return noErr;
    AudioTapFormatConfig c = ctx->config;
    const AudioBuffer *left = channel_buffer(input, c.tap_stream_index, c.tap_non_interleaved, 0);
    uint32_t count = frames(left);
    if (!count) return noErr;
    double energy[LEVEL_BANDS] = { 0 };
    // Direct pointer walks instead of a per-sample lookup: interleaved (L R L R…) or planar (L… then R…).
    const float *l = left->mData;
    uint32_t stride = c.tap_non_interleaved ? 1 : left->mNumberChannels;
    const float *r = NULL;
    if (c.tap_channels > 1) {
        if (!c.tap_non_interleaved && left->mNumberChannels > 1) r = l + 1;
        else if (c.tap_non_interleaved) {
            const AudioBuffer *rb = channel_buffer(input, c.tap_stream_index, true, 1);
            if (frames(rb) >= count) r = rb->mData;
        }
    }
    for (uint32_t f = 0; f < count; ++f) {
        float x = r ? (l[f * stride] + r[f * stride]) * 0.5f : l[f * stride];
        split(x, ctx->coef, ctx->state, energy);
    }
    for (int b = 0; b < LEVEL_BANDS; ++b) atomic_store(&ctx->level[b], (float)sqrt(energy[b] / count));
    atomic_fetch_add(&ctx->counter, 1);
    return noErr;
}

OSStatus audio_level_create_io_proc(AudioObjectID device, AudioLevelContext *ctx, AudioDeviceIOProcID *proc) {
    return AudioDeviceCreateIOProcID(device, audio_level_io_proc, ctx, proc);
}
