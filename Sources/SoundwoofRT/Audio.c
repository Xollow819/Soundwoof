#include "SoundwoofAudio.h"
#include <AudioToolbox/AudioToolbox.h>
#include <errno.h>
#include <math.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

enum {
    maxSources = 32,
    ringCapacity = 16384,
    ringMask = ringCapacity - 1,
    renderSlice = 128
};

typedef struct { float left, right; } Frame;

struct SWSource {
    AudioDeviceID device;
    AudioDeviceIOProcID callback;
    uint32_t targetBuffer;
    double ratio;
    _Atomic float gain;
    _Atomic uint64_t lastSignal;
    _Atomic uint64_t lastCallback;
    _Atomic uint64_t writeIndex;
    _Atomic uint64_t readIndex;
    // Owned by the output callback while attached.
    float smoothedGain;
    double phase;
    bool primed;
    Frame frames[ringCapacity];
};

struct SWOutput {
    AudioUnit unit;
    SWEffects *effects;
    _Atomic(struct SWSource *) sources[maxSources];
    _Atomic unsigned readers;
    _Atomic float master;
    _Atomic float peak;
    _Atomic uint64_t lastCallback;
    float smoothedMaster;
    float gainStep;
};

static uint64_t now(void) {
    return clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
}

static bool recent(uint64_t time) {
    return time != 0 && now() - time < 2000000000ULL;
}

static OSStatus capture(AudioDeviceID device, const AudioTimeStamp *time,
                        const AudioBufferList *input, const AudioTimeStamp *inputTime,
                        AudioBufferList *output, const AudioTimeStamp *outputTime, void *context) {
    SWSource *source = context;
    if (!input || input->mNumberBuffers == 0) return noErr;
    const AudioBuffer *first = &input->mBuffers[0];
    if (!first->mData || first->mNumberChannels == 0) return noErr;
    const float *left = first->mData;
    const float *right = left;
    uint32_t leftStride = first->mNumberChannels;
    uint32_t rightStride = leftStride;
    uint32_t count = first->mDataByteSize / (sizeof(float) * leftStride);
    if (leftStride >= 2) {
        right++;
    } else if (input->mNumberBuffers == 2 && input->mBuffers[1].mData &&
               input->mBuffers[1].mNumberChannels == 1) {
        const AudioBuffer *second = &input->mBuffers[1];
        right = second->mData;
        uint32_t rightCount = second->mDataByteSize / sizeof(float);
        if (rightCount < count) count = rightCount;
    }
    if (count == 0) return noErr;
    uint64_t timestamp = now();
    atomic_store_explicit(&source->lastCallback, timestamp, memory_order_relaxed);

    uint64_t write = atomic_load_explicit(&source->writeIndex, memory_order_relaxed);
    uint64_t read = atomic_load_explicit(&source->readIndex, memory_order_acquire);
    uint64_t available = ringCapacity - (write - read);
    bool signal = false;
    // Probe taps are detached, so inspect even if their ring is already full.
    for (uint32_t i = 0; i < count; i++) {
        if (i >= available && signal) break;
        float l = left[i * leftStride];
        float r = right[i * rightStride];
        if (!isfinite(l)) l = 0;
        if (!isfinite(r)) r = 0;
        signal |= fabsf(l) > 1e-6f || fabsf(r) > 1e-6f;
        if (i < available) source->frames[write++ & ringMask] = (Frame){l, r};
    }
    if (signal) atomic_store_explicit(&source->lastSignal, timestamp, memory_order_relaxed);
    atomic_store_explicit(&source->writeIndex, write, memory_order_release);
    return noErr;
}

SWSource *sw_source_create(AudioDeviceID aggregate, double inputRate, double outputRate, OSStatus *error) {
    SWSource *source = calloc(1, sizeof(*source));
    if (!source) {
        *error = ENOMEM;
        return NULL;
    }
    source->device = aggregate;
    source->ratio = inputRate / outputRate;
    source->targetBuffer = (uint32_t)fmin(inputRate * 0.014, ringCapacity / 8.0);
    atomic_init(&source->gain, 1.0f);
    atomic_init(&source->lastSignal, 0);
    atomic_init(&source->lastCallback, 0);
    atomic_init(&source->writeIndex, 0);
    atomic_init(&source->readIndex, 0);
    OSStatus status = AudioDeviceCreateIOProcID(aggregate, capture, source, &source->callback);
    if (status == noErr) status = AudioDeviceStart(aggregate, source->callback);
    if (status != noErr) {
        *error = status;
        sw_source_destroy(source);
        return NULL;
    }
    *error = noErr;
    return source;
}

void sw_source_destroy(SWSource *source) {
    if (!source) return;
    if (source->callback) {
        AudioDeviceStop(source->device, source->callback);
        AudioDeviceDestroyIOProcID(source->device, source->callback);
    }
    free(source);
}

void sw_source_set_gain(SWSource *source, float gain) {
    atomic_store_explicit(&source->gain, gain, memory_order_relaxed);
}

bool sw_source_has_signal(SWSource *source) {
    return atomic_load_explicit(&source->lastSignal, memory_order_relaxed) != 0;
}

bool sw_source_has_recent_signal(SWSource *source) {
    uint64_t last = atomic_load_explicit(&source->lastSignal, memory_order_relaxed);
    return last != 0 && now() - last < 15000000000ULL;
}

bool sw_source_is_running(SWSource *source) {
    return recent(atomic_load_explicit(&source->lastCallback, memory_order_relaxed));
}

static void mixSource(SWSource *source, uint32_t count, float *left, float *right, float gainStep) {
    uint64_t read = atomic_load_explicit(&source->readIndex, memory_order_relaxed);
    uint64_t write = atomic_load_explicit(&source->writeIndex, memory_order_acquire);
    uint64_t buffered = write - read;
    uint64_t needed = (uint64_t)ceil(count * source->ratio) + 2;
    uint64_t target = source->targetBuffer > needed * 2 ? source->targetBuffer : needed * 2;
    if (!source->primed && buffered < target) return;
    source->primed = true;

    if (buffered > target * 4) {
        read = write - target;
        buffered = target;
        source->phase = 0;
        source->smoothedGain = 0;
    }
    // Input and output clocks may drift independently over a long session.
    double correction = ((double)buffered / target - 1.0) * 0.001;
    double step = source->ratio * (1.0 + fmax(-0.003, fmin(0.003, correction)));
    float gain = atomic_load_explicit(&source->gain, memory_order_relaxed);
    for (uint32_t i = 0; i < count; i++) {
        if (write - read < (uint64_t)ceil(step) + 1) {
            source->primed = false;
            source->smoothedGain = 0;
            break;
        }
        Frame a = source->frames[read & ringMask];
        Frame b = source->frames[(read + 1) & ringMask];
        float fraction = (float)source->phase;
        source->smoothedGain += (gain - source->smoothedGain) * gainStep;
        left[i] += (a.left + (b.left - a.left) * fraction) * source->smoothedGain;
        right[i] += (a.right + (b.right - a.right) * fraction) * source->smoothedGain;
        source->phase += step;
        uint64_t advance = (uint64_t)source->phase;
        source->phase -= advance;
        read += advance;
    }
    atomic_store_explicit(&source->readIndex, read, memory_order_release);
}

static OSStatus render(void *context, AudioUnitRenderActionFlags *flags, const AudioTimeStamp *time,
                       UInt32 bus, UInt32 count, AudioBufferList *data) {
    SWOutput *output = context;
    if (!data || data->mNumberBuffers != 2 || !data->mBuffers[0].mData || !data->mBuffers[1].mData) {
        return kAudio_ParamError;
    }
    atomic_store_explicit(&output->lastCallback, now(), memory_order_relaxed);
    atomic_fetch_add(&output->readers, 1);
    SWSource *sources[maxSources];
    unsigned sourceCount = 0;
    for (unsigned i = 0; i < maxSources; i++) {
        SWSource *source = atomic_load(&output->sources[i]);
        if (source) sources[sourceCount++] = source;
    }

    float peak = 0;
    for (UInt32 offset = 0; offset < count;) {
        UInt32 frames = count - offset;
        if (frames > renderSlice) frames = renderSlice;
        float *left = (float *)data->mBuffers[0].mData + offset;
        float *right = (float *)data->mBuffers[1].mData + offset;
        memset(left, 0, frames * sizeof(float));
        memset(right, 0, frames * sizeof(float));
        for (unsigned i = 0; i < sourceCount; i++) {
            mixSource(sources[i], frames, left, right, output->gainStep);
        }
        sw_effects_process(output->effects, left, right, frames);
        float master = atomic_load_explicit(&output->master, memory_order_relaxed);
        for (UInt32 i = 0; i < frames; i++) {
            output->smoothedMaster += (master - output->smoothedMaster) * output->gainStep;
            peak = fmaxf(peak, fmaxf(fabsf(left[i]), fabsf(right[i])));
            left[i] *= output->smoothedMaster;
            right[i] *= output->smoothedMaster;
        }
        offset += frames;
    }
    float previous = atomic_load_explicit(&output->peak, memory_order_relaxed);
    while (peak > previous && !atomic_compare_exchange_strong_explicit(
               &output->peak, &previous, peak, memory_order_relaxed, memory_order_relaxed)) {}
    atomic_fetch_sub(&output->readers, 1);
    return noErr;
}

SWOutput *sw_output_create(AudioDeviceID device, double rate, OSStatus *error) {
    SWOutput *output = calloc(1, sizeof(*output));
    if (!output) {
        *error = ENOMEM;
        return NULL;
    }
    output->effects = sw_effects_create(rate);
    if (!output->effects) {
        *error = ENOMEM;
        free(output);
        return NULL;
    }
    output->gainStep = (float)(1.0 - exp(-1.0 / (rate * 0.005)));
    output->smoothedMaster = 1.0f;
    atomic_init(&output->master, 1.0f);
    atomic_init(&output->peak, 0);
    atomic_init(&output->readers, 0);
    atomic_init(&output->lastCallback, 0);
    for (unsigned i = 0; i < maxSources; i++) atomic_init(&output->sources[i], NULL);

    AudioComponentDescription description = {
        .componentType = kAudioUnitType_Output,
        .componentSubType = kAudioUnitSubType_HALOutput,
        .componentManufacturer = kAudioUnitManufacturer_Apple
    };
    AudioComponent component = AudioComponentFindNext(NULL, &description);
    OSStatus status = component ? AudioComponentInstanceNew(component, &output->unit) : kAudio_ParamError;
    const UInt32 off = 0;
    const AudioStreamBasicDescription format = {
        .mSampleRate = rate,
        .mFormatID = kAudioFormatLinearPCM,
        .mFormatFlags = kAudioFormatFlagsNativeFloatPacked | kAudioFormatFlagIsNonInterleaved,
        .mBytesPerPacket = sizeof(float),
        .mFramesPerPacket = 1,
        .mBytesPerFrame = sizeof(float),
        .mChannelsPerFrame = 2,
        .mBitsPerChannel = 32
    };
    const AURenderCallbackStruct callback = {render, output};
    if (status == noErr) status = AudioUnitSetProperty(output->unit, kAudioOutputUnitProperty_EnableIO,
                                                      kAudioUnitScope_Input, 1, &off, sizeof(off));
    if (status == noErr) status = AudioUnitSetProperty(output->unit, kAudioOutputUnitProperty_CurrentDevice,
                                                      kAudioUnitScope_Global, 0, &device, sizeof(device));
    if (status == noErr) status = AudioUnitSetProperty(output->unit, kAudioUnitProperty_StreamFormat,
                                                      kAudioUnitScope_Input, 0, &format, sizeof(format));
    if (status == noErr) status = AudioUnitSetProperty(output->unit, kAudioUnitProperty_SetRenderCallback,
                                                      kAudioUnitScope_Input, 0, &callback, sizeof(callback));
    if (status == noErr) status = AudioUnitInitialize(output->unit);
    if (status == noErr) status = AudioOutputUnitStart(output->unit);
    *error = status;
    if (status == noErr) return output;
    sw_output_destroy(output);
    return NULL;
}

void sw_output_destroy(SWOutput *output) {
    if (!output) return;
    if (output->unit) {
        AudioOutputUnitStop(output->unit);
        AudioUnitUninitialize(output->unit);
        AudioComponentInstanceDispose(output->unit);
    }
    sw_effects_destroy(output->effects);
    free(output);
}

bool sw_output_is_running(SWOutput *output) {
    return recent(atomic_load_explicit(&output->lastCallback, memory_order_relaxed));
}

float sw_output_take_peak(SWOutput *output) {
    return atomic_exchange_explicit(&output->peak, 0, memory_order_relaxed);
}

void sw_output_set_master(SWOutput *output, float gain) {
    atomic_store_explicit(&output->master, gain, memory_order_relaxed);
}

void sw_output_set_effects(SWOutput *output, const SWEffectConfig *config) {
    sw_effects_set(output->effects, config);
}

bool sw_output_attach(SWOutput *output, SWSource *source) {
    for (unsigned i = 0; i < maxSources; i++) {
        if (!atomic_load(&output->sources[i])) {
            atomic_store(&output->sources[i], source);
            return true;
        }
    }
    return false;
}

void sw_output_detach(SWOutput *output, SWSource *source) {
    for (unsigned i = 0; i < maxSources; i++) {
        if (atomic_load(&output->sources[i]) == source) {
            atomic_store(&output->sources[i], NULL);
            // Wait on the control queue for any callback that took the old pointer.
            const struct timespec delay = {.tv_nsec = 100000};
            while (atomic_load(&output->readers)) nanosleep(&delay, NULL);
            return;
        }
    }
}
