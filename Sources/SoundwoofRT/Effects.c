#include "SoundwoofEffects.h"

#include <math.h>
#include <stdatomic.h>
#include <stdlib.h>

enum { EQ_BANDS = SW_EQ_MAX_BANDS, FILTERS = EQ_BANDS + 2, UPDATE_READY = 4 };

typedef struct {
    double b0, b1, b2, a1, a2;
} Biquad;

typedef struct {
    double z1, z2;
} FilterState;

typedef struct {
    Biquad filter[FILTERS];
    uint64_t activeFilters;
    float width, ambience, dynamics, leveling, leftGain, rightGain, wet;
} EffectParameters;

struct SWEffects {
    double sampleRate;
    EffectParameters snapshots[3];
    _Atomic unsigned pendingIndex;
    unsigned readIndex, writeIndex;

    EffectParameters current, step;
    uint32_t rampFrames, remainingRampFrames;
    FilterState filterState[FILTERS][2];

    float *delayLeft, *delayRight;
    uint32_t delayLeftFrames, delayRightFrames, delayLeftIndex, delayRightIndex;
    float delayLeftMemory, delayRightMemory, delayDamping;

    float transientEnvelope, transientAttack, transientRelease;
    float meanSquare, levelAttack, levelRelease;
    float limiterGain, limiterRelease;
};

static const Biquad identity = { .b0 = 1 };
static const double pi = 3.14159265358979323846;

static float clamp(float value, float low, float high) {
    return fminf(high, fmaxf(low, value));
}

static float bounded(float value, float low, float high) {
    return isfinite(value) ? clamp(value, low, high) : 0;
}

static float coefficient(double seconds, double sampleRate) {
    return (float)-expm1(-1.0 / (seconds * sampleRate));
}

static Biquad normalized(double b0, double b1, double b2, double a0, double a1, double a2) {
    return (Biquad){ b0 / a0, b1 / a0, b2 / a0, a1 / a0, a2 / a0 };
}

static Biquad peakFilter(double rate, double frequency, double db) {
    if (db == 0 || !(frequency > 0 && frequency < 0.48 * rate)) {
        return identity;
    }

    const double omega = 2 * pi * frequency / rate;
    const double cosine = cos(omega);
    const double amplitude = pow(10, db / 40);
    const double alpha = sin(omega) / (2 * 1.4);
    return normalized(1 + alpha * amplitude, -2 * cosine, 1 - alpha * amplitude,
                      1 + alpha / amplitude, -2 * cosine, 1 - alpha / amplitude);
}

static Biquad shelfFilter(double rate, double frequency, double db, bool high) {
    if (db == 0 || frequency >= 0.48 * rate) {
        return identity;
    }

    const double omega = 2 * pi * frequency / rate;
    const double cosine = cos(omega);
    const double amplitude = pow(10, db / 40);
    const double sum = amplitude + 1;
    const double difference = amplitude - 1;
    const double slope = sqrt(2 * amplitude) * sin(omega);

    if (high) {
        return normalized(amplitude * (sum + difference * cosine + slope),
                          -2 * amplitude * (difference + sum * cosine),
                          amplitude * (sum + difference * cosine - slope),
                          sum - difference * cosine + slope, 2 * (difference - sum * cosine),
                          sum - difference * cosine - slope);
    }

    return normalized(amplitude * (sum - difference * cosine + slope),
                      2 * amplitude * (difference - sum * cosine),
                      amplitude * (sum - difference * cosine - slope),
                      sum + difference * cosine + slope, -2 * (difference + sum * cosine),
                      sum + difference * cosine - slope);
}

static EffectParameters makeParameters(double rate, const SWEffectConfig *config) {
    EffectParameters parameters = {0};
    for (unsigned i = 0; i < EQ_BANDS; ++i) {
        parameters.filter[i] = peakFilter(rate, config->eqCenters[i], bounded(config->eq[i], -20, 20));
    }
    parameters.filter[EQ_BANDS] = shelfFilter(rate, 100, 9 * bounded(config->bass, 0, 1), false);
    parameters.filter[EQ_BANDS + 1] = shelfFilter(rate, 3100, 4.5 * bounded(config->clarity, 0, 1), true);
    for (unsigned i = 0; i < FILTERS; ++i) {
        const Biquad filter = parameters.filter[i];
        if (filter.b0 != 1 || filter.b1 != 0 || filter.b2 != 0 || filter.a1 != 0 || filter.a2 != 0) {
            parameters.activeFilters |= UINT64_C(1) << i;
        }
    }

    const float balance = bounded(config->balance, -1, 1);
    const float gain = powf(10, bounded(config->preamp, -12, 6) / 20);
    parameters.leftGain = gain * (1 - fmaxf(0, balance));
    parameters.rightGain = gain * (1 + fminf(0, balance));
    parameters.width = 0.7f * bounded(config->width, 0, 1);
    parameters.ambience = 0.22f * bounded(config->ambience, 0, 1);
    parameters.dynamics = bounded(config->dynamics, 0, 1);
    parameters.leveling = bounded(config->leveling, 0, 1);
    parameters.wet = config->bypass ? 0 : 1;
    return parameters;
}

SWEffects *sw_effects_create(double sampleRate) {
    if (!isfinite(sampleRate) || sampleRate < 8000 || sampleRate > 768000) {
        return NULL;
    }

    SWEffects *effects = calloc(1, sizeof(*effects));
    if (effects == NULL) {
        return NULL;
    }

    effects->sampleRate = sampleRate;
    effects->delayLeftFrames = (uint32_t)round(sampleRate * 0.023);
    effects->delayRightFrames = (uint32_t)round(sampleRate * 0.031);
    effects->delayLeft = calloc(effects->delayLeftFrames, sizeof(*effects->delayLeft));
    effects->delayRight = calloc(effects->delayRightFrames, sizeof(*effects->delayRight));
    if (effects->delayLeft == NULL || effects->delayRight == NULL) {
        sw_effects_destroy(effects);
        return NULL;
    }

    effects->current = makeParameters(sampleRate, &(SWEffectConfig){0});
    effects->snapshots[0] = effects->current;
    effects->readIndex = 0;
    effects->writeIndex = 2;
    atomic_init(&effects->pendingIndex, 1);

    effects->rampFrames = (uint32_t)round(sampleRate * 0.012);
    effects->delayDamping = (float)-expm1(-2 * pi * 3500 / sampleRate);
    effects->transientAttack = coefficient(0.005, sampleRate);
    effects->transientRelease = coefficient(0.085, sampleRate);
    effects->levelAttack = coefficient(0.22, sampleRate);
    effects->levelRelease = coefficient(0.8, sampleRate);
    effects->limiterRelease = coefficient(0.07, sampleRate);
    effects->limiterGain = 1;

    return effects;
}

void sw_effects_destroy(SWEffects *effects) {
    if (effects != NULL) {
        free(effects->delayLeft);
        free(effects->delayRight);
        free(effects);
    }
}

void sw_effects_set(SWEffects *effects, const SWEffectConfig *config) {
    if (effects == NULL || config == NULL) {
        return;
    }

    // The writer owns the back slot. The reader owns the front slot.
    // Only the middle slot is exchanged, so neither sees a partial update.
    effects->snapshots[effects->writeIndex] = makeParameters(effects->sampleRate, config);
    const unsigned previous = atomic_exchange_explicit(&effects->pendingIndex,
                                                        effects->writeIndex | UPDATE_READY,
                                                        memory_order_acq_rel);
    effects->writeIndex = previous & ~UPDATE_READY;
}

static Biquad filterStep(Biquad from, Biquad to, double inverseFrames) {
    return (Biquad){ (to.b0 - from.b0) * inverseFrames, (to.b1 - from.b1) * inverseFrames,
                     (to.b2 - from.b2) * inverseFrames, (to.a1 - from.a1) * inverseFrames,
                     (to.a2 - from.a2) * inverseFrames };
}

static void readParameters(SWEffects *effects) {
    const unsigned pending = atomic_load_explicit(&effects->pendingIndex, memory_order_acquire);
    if ((pending & UPDATE_READY) == 0) {
        return;
    }

    const unsigned previous = atomic_exchange_explicit(&effects->pendingIndex, effects->readIndex,
                                                        memory_order_acq_rel);
    effects->readIndex = previous & ~UPDATE_READY;

    const EffectParameters *target = &effects->snapshots[effects->readIndex];
    EffectParameters *current = &effects->current;
    const double inverseFrames = 1.0 / effects->rampFrames;
    EffectParameters *step = &effects->step;
    for (unsigned i = 0; i < FILTERS; ++i) {
        step->filter[i] = filterStep(current->filter[i], target->filter[i], inverseFrames);
    }
    step->width = (target->width - current->width) * inverseFrames;
    step->ambience = (target->ambience - current->ambience) * inverseFrames;
    step->dynamics = (target->dynamics - current->dynamics) * inverseFrames;
    step->leveling = (target->leveling - current->leveling) * inverseFrames;
    step->leftGain = (target->leftGain - current->leftGain) * inverseFrames;
    step->rightGain = (target->rightGain - current->rightGain) * inverseFrames;
    step->wet = (target->wet - current->wet) * inverseFrames;
    current->activeFilters |= target->activeFilters;
    effects->remainingRampFrames = effects->rampFrames;
}

static void advanceParameters(SWEffects *effects) {
    if (effects->remainingRampFrames == 0) {
        return;
    }

    if (--effects->remainingRampFrames == 0) {
        const EffectParameters *target = &effects->snapshots[effects->readIndex];
        const uint64_t disabledFilters = effects->current.activeFilters & ~target->activeFilters;
        for (unsigned i = 0; i < FILTERS; ++i) {
            if (disabledFilters & (UINT64_C(1) << i)) {
                effects->filterState[i][0] = (FilterState){0};
                effects->filterState[i][1] = (FilterState){0};
            }
        }
        effects->current = *target;
        return;
    }

    EffectParameters *current = &effects->current;
    const EffectParameters *step = &effects->step;
    // Stable real biquadratic denominators form a convex region. Interpolating
    // coefficients within it also smooths changes to active filters.
    for (unsigned i = 0; i < FILTERS; ++i) {
        Biquad *filter = &current->filter[i];
        const Biquad delta = step->filter[i];
        filter->b0 += delta.b0;
        filter->b1 += delta.b1;
        filter->b2 += delta.b2;
        filter->a1 += delta.a1;
        filter->a2 += delta.a2;
    }
    current->width += step->width;
    current->ambience += step->ambience;
    current->dynamics += step->dynamics;
    current->leveling += step->leveling;
    current->leftGain += step->leftGain;
    current->rightGain += step->rightGain;
    current->wet += step->wet;
}

static double filterSample(Biquad filter, FilterState *state, double input) {
    const double output = filter.b0 * input + state->z1;
    state->z1 = filter.b1 * input - filter.a1 * output + state->z2;
    state->z2 = filter.b2 * input - filter.a2 * output;
    return output;
}

static void ambience(SWEffects *effects, float *left, float *right) {
    const uint32_t li = effects->delayLeftIndex;
    const uint32_t ri = effects->delayRightIndex;
    const float delayedLeft = effects->delayLeft[li];
    const float delayedRight = effects->delayRight[ri];
    effects->delayLeftMemory += effects->delayDamping * (delayedLeft - effects->delayLeftMemory);
    effects->delayRightMemory += effects->delayDamping * (delayedRight - effects->delayRightMemory);

    // Short stereo reflections with damped crossfeed keep spoken audio direct.
    effects->delayLeft[li] = *left + 0.28f * effects->delayRightMemory;
    effects->delayRight[ri] = *right + 0.28f * effects->delayLeftMemory;
    effects->delayLeftIndex = li + 1 == effects->delayLeftFrames ? 0 : li + 1;
    effects->delayRightIndex = ri + 1 == effects->delayRightFrames ? 0 : ri + 1;
    *left += effects->current.ambience * effects->delayRightMemory;
    *right += effects->current.ambience * effects->delayLeftMemory;
}

static float dynamicGain(SWEffects *effects, float peak) {
    const float rate = peak > effects->transientEnvelope ? effects->transientAttack : effects->transientRelease;
    effects->transientEnvelope += rate * (peak - effects->transientEnvelope);

    // A mild compressor with makeup gain raises quiet passages while
    // progressively reducing louder peaks above -12 dBFS.
    const float envelope = effects->transientEnvelope;
    const float compression = 1 - 0.62f * (1 - 0.25f / fmaxf(0.25f, envelope));
    return 1 + effects->current.dynamics * (compression * 1.45f - 1);
}

static float levelingGain(SWEffects *effects, float left, float right) {
    const float power = 0.5f * (left * left + right * right);
    const float rate = power > effects->meanSquare ? effects->levelAttack : effects->levelRelease;
    effects->meanSquare += rate * (power - effects->meanSquare);

    // Use a wide range around -16 dBFS and bound the correction to keep
    // silence and background noise from being boosted.
    const float rms = sqrtf(fmaxf(0, effects->meanSquare));
    const float correction = clamp(0.16f / fmaxf(rms, 0.01f), 0.65f, 1.4f);
    const float gate = clamp((rms - 0.012f) / 0.03f, 0, 1);
    return 1 + effects->current.leveling * gate * (correction - 1);
}

void sw_effects_process(SWEffects *effects, float *left, float *right, uint32_t frames) {
    if (effects == NULL || left == NULL || right == NULL || frames == 0) {
        return;
    }

    readParameters(effects);
    const EffectParameters *parameters = &effects->current;
    const float ceiling = 0.98f;
    for (uint32_t frame = 0; frame < frames; ++frame) {
        advanceParameters(effects);
        const float dryLeft = bounded(left[frame], -32, 32);
        const float dryRight = bounded(right[frame], -32, 32);
        double filteredLeft = dryLeft;
        double filteredRight = dryRight;
        for (uint64_t active = parameters->activeFilters; active != 0; active &= active - 1) {
            const unsigned i = (unsigned)__builtin_ctzll(active);
            const Biquad filter = parameters->filter[i];
            FilterState *state = effects->filterState[i];
            filteredLeft = filterSample(filter, &state[0], filteredLeft);
            filteredRight = filterSample(filter, &state[1], filteredRight);
        }

        float l = (float)filteredLeft;
        float r = (float)filteredRight;
        const float difference = 0.5f * (l - r) * parameters->width;
        l += difference;
        r -= difference;
        ambience(effects, &l, &r);

        const float boost = dynamicGain(effects, fmaxf(fabsf(l), fabsf(r)));
        const float level = levelingGain(effects, l, r);
        l = dryLeft + parameters->wet * (l * boost * level * parameters->leftGain - dryLeft);
        r = dryRight + parameters->wet * (r * boost * level * parameters->rightGain - dryRight);

        // Apply the same gain to both channels. Reduce immediately on a peak
        // and recover gradually so the limiter preserves stereo balance.
        const float peak = fmaxf(fabsf(l), fabsf(r));
        const float gainLimit = ceiling / fmaxf(ceiling, peak);
        effects->limiterGain += effects->limiterRelease * (1 - effects->limiterGain);
        effects->limiterGain = fminf(effects->limiterGain, gainLimit);
        left[frame] = clamp(l * effects->limiterGain, -ceiling, ceiling);
        right[frame] = clamp(r * effects->limiterGain, -ceiling, ceiling);
    }

    // Discard subnormal filter tails once per block to keep silence cheap.
    for (unsigned i = 0; i < FILTERS; ++i) {
        for (unsigned channel = 0; channel < 2; ++channel) {
            FilterState *state = &effects->filterState[i][channel];
            if (fabs(state->z1) < 1e-20) {
                state->z1 = 0;
            }
            if (fabs(state->z2) < 1e-20) {
                state->z2 = 0;
            }
        }
    }
}
