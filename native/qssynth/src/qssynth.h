/*
 * qssynth — the live synth engine of QsoundsXpro's Keys. A plain C interface for dart:ffi.
 *
 * Written for QsoundsXpro (no third-party synth code). Each instance is one polyphonic synth:
 * two oscillators (sine, triangle, saw, pulse, wavetable, FM) with unison, sub and noise, a
 * filter per note, two envelopes, two LFOs, an 8-slot modulation matrix, glide, mono/legato,
 * MPE, microtuning, and a delay and reverb. All instances mix to one sound card stream
 * (miniaudio), or render offline (qs_synth_render) for tests.
 *
 * Instance ids are > 0; 0 means failure (see qs_synth_error).
 */
#pragma once

#ifdef _WIN32
#define QS_API __declspec(dllexport)
#else
#define QS_API __attribute__((visibility("default")))
#endif

#ifdef __cplusplus
extern "C" {
#endif

/* Parameter ids (qs_synth_param). Mirrored in lib/audio/keys/live_synth.dart. */
enum {
	QS_VOLUME = 0,      /* 0..1.5 */
	QS_POLY = 1,        /* voices 1..32 */
	QS_MONO = 2,        /* 0 poly, 1 mono (legato: a new note while one is held glides, no retrigger) */
	QS_GLIDE = 3,       /* seconds 0..2 */
	QS_BEND_RANGE = 4,  /* semitones for the pitch wheel (not MPE) */
	QS_MPE = 5,         /* 0/1: each note on its own channel, bend/pressure/slide per note */
	QS_MPE_RANGE = 6,   /* semitones of per-note bend, usually 48 */

	/* oscillator i (0, 1) at QS_OSC + i * QS_OSC_STRIDE + field */
	QS_OSC = 10,
	QS_OSC_STRIDE = 10,
	QS_OSC_ON = 0, QS_OSC_WAVE = 1, QS_OSC_OCT = 2, QS_OSC_SEMI = 3, QS_OSC_FINE = 4,
	QS_OSC_LEVEL = 5, QS_OSC_SHAPE = 6, QS_OSC_RATIO = 7, QS_OSC_UNISON = 8, QS_OSC_SPREAD = 9,

	QS_SUB = 30, QS_NOISE = 31,

	QS_FILTER_ON = 40, QS_FILTER_TYPE = 41 /* 0 LP12, 1 LP24, 2 HP12, 3 BP, 4 notch */,
	QS_CUTOFF = 42 /* Hz at middle C */, QS_RESONANCE = 43 /* 0..1 */, QS_KEYTRACK = 44 /* 0..1 */,
	QS_FILTER_ENV = 45 /* octaves the mod envelope moves the cutoff, -6..6 */, QS_DRIVE = 46 /* 0..1 */,

	QS_AMP_A = 50, QS_AMP_D = 51, QS_AMP_S = 52, QS_AMP_R = 53,
	QS_MOD_A = 54, QS_MOD_D = 55, QS_MOD_S = 56, QS_MOD_R = 57,

	/* LFO i (0, 1) at QS_LFO + i * 4 + field: shape 0 sine 1 triangle 2 saw 3 square 4 random,
	   rate Hz, retrigger 0/1 (per note, from the start) */
	QS_LFO = 60, QS_LFO_SHAPE = 0, QS_LFO_RATE = 1, QS_LFO_RETRIG = 2,

	QS_DELAY_TIME = 70, QS_DELAY_FEEDBACK = 71, QS_DELAY_MIX = 72,
	QS_REVERB_SIZE = 73, QS_REVERB_DAMP = 74, QS_REVERB_MIX = 75,

	/* The drawn envelope (qs_synth_mseg): its length in seconds (0.02..30) and whether it loops
	   (0 plays once and holds its last point, 1 loops from start to end while the note sounds). */
	QS_MSEG_LENGTH = 76, QS_MSEG_LOOP = 77,

	QS_PARAM_COUNT = 80
};

/* Modulation sources and destinations (qs_synth_mod). */
enum {
	QS_SRC_NONE = 0, QS_SRC_LFO1, QS_SRC_LFO2, QS_SRC_MODENV, QS_SRC_VELOCITY, QS_SRC_KEY,
	QS_SRC_MODWHEEL, QS_SRC_PRESSURE, QS_SRC_SLIDE, QS_SRC_RANDOM, QS_SRC_MSEG, QS_SRC_COUNT
};
enum {
	QS_DST_NONE = 0, QS_DST_PITCH /* ±24 semitones at amount 1 */, QS_DST_OSC1_PITCH, QS_DST_OSC2_PITCH,
	QS_DST_OSC1_SHAPE, QS_DST_OSC2_SHAPE, QS_DST_OSC1_LEVEL, QS_DST_OSC2_LEVEL,
	QS_DST_CUTOFF /* ±5 octaves */, QS_DST_RESONANCE, QS_DST_AMP, QS_DST_PAN,
	QS_DST_LFO1_RATE, QS_DST_LFO2_RATE, QS_DST_NOISE, QS_DST_COUNT
};
#define QS_MOD_SLOTS 8

/* Opens the sound card. Returns 1 on success. */
QS_API int qs_synth_start(double sample_rate, int block_size);
QS_API void qs_synth_stop(void);

/* A new synth instance at [sample_rate] (the sound card's, or any for offline rendering). */
QS_API int qs_synth_create(double sample_rate);
QS_API void qs_synth_destroy(int instance);

QS_API void qs_synth_param(int instance, int id, float value);
QS_API void qs_synth_mod(int instance, int slot, int source, int destination, float amount);

/* The drawn envelope (multi-segment, a mod source): [count] points (2..QS_MSEG_POINTS) as x, y
   pairs; x is the time (0..1 of QS_MSEG_LENGTH, rising), y the value (-1..1). Straight lines join them. */
#define QS_MSEG_POINTS 32
QS_API void qs_synth_mseg(int instance, const float* xy, int count);

/* 128 frequencies (Hz), one per MIDI note; null for equal temperament at A4 = 440 Hz. */
QS_API void qs_synth_tuning(int instance, const float* hz);

/* Raw MIDI: note on/off, controllers (1 mod wheel, 64 sustain, 74 slide, 120/123 all off),
   pitch bend, channel pressure, polyphonic pressure. The channel matters with MPE. */
QS_API void qs_synth_midi(int instance, int status, int data1, int data2);
QS_API void qs_synth_all_notes_off(int instance);

/* Renders [frames] stereo frames (interleaved) of an instance that is not on the sound card.
   For tests and previews. */
QS_API void qs_synth_render(int instance, float* out, int frames);

/* Notes sounding now. */
QS_API int qs_synth_voices(int instance);

QS_API const char* qs_synth_error(void);

/* Decoding for stem separation (src/qsdecode.cpp): a file as interleaved stereo float at
 * sampleRate; frames in *framesOut. Free with qs_decode_free. Null on failure (qs_decode_error). */
QS_API float* qs_decode_file(const char* pathUtf8, int sampleRate, unsigned long long* framesOut);
QS_API void qs_decode_free(float* samples);
QS_API const char* qs_decode_error(void);

#ifdef __cplusplus
}
#endif
