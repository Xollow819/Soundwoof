#ifndef SOUNDWOOF_AUDIO_H
#define SOUNDWOOF_AUDIO_H

#include <CoreAudio/CoreAudio.h>
#include "SoundwoofEffects.h"

typedef struct SWOutput SWOutput;
typedef struct SWSource SWSource;

SWOutput *sw_output_create(AudioDeviceID device, double rate, OSStatus *error);
void sw_output_destroy(SWOutput *output);
bool sw_output_is_running(SWOutput *output);
float sw_output_take_peak(SWOutput *output);
void sw_output_set_master(SWOutput *output, float gain);
void sw_output_set_effects(SWOutput *output, const SWEffectConfig *config);

SWSource *sw_source_create(AudioDeviceID aggregate, double inputRate, double outputRate, OSStatus *error);
void sw_source_destroy(SWSource *source);
void sw_source_set_gain(SWSource *source, float gain);
bool sw_source_has_signal(SWSource *source);
bool sw_source_has_recent_signal(SWSource *source);
bool sw_source_is_running(SWSource *source);
bool sw_output_attach(SWOutput *output, SWSource *source);
void sw_output_detach(SWOutput *output, SWSource *source);

#endif
