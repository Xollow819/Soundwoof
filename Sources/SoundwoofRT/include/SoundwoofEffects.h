#ifndef SOUNDWOOF_EFFECTS_H
#define SOUNDWOOF_EFFECTS_H

#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct SWEffects SWEffects;

#define SW_EQ_MAX_BANDS 31

typedef struct SWEffectConfig {
    float eq[SW_EQ_MAX_BANDS];
    float eqCenters[SW_EQ_MAX_BANDS];
    float bass, clarity, ambience, width, dynamics, leveling, balance, preamp;
    bool bypass;
} SWEffectConfig;

// Create and destroy off the render thread. Stop rendering before destroying.
SWEffects *sw_effects_create(double sampleRate);
void sw_effects_destroy(SWEffects *effects);

// Publish controls from one serialized producer. EQ and preamp are in dB,
// balance is in [-1, 1], and the other effect amounts are in [0, 1].
void sw_effects_set(SWEffects *effects, const SWEffectConfig *config);

// Process the final stereo mix in place on a single render thread.
// Bypassing the effects leaves the output limiter engaged.
void sw_effects_process(SWEffects *effects, float *left, float *right, uint32_t frames);

#ifdef __cplusplus
}
#endif

#endif
