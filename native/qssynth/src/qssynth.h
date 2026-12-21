/*
 * qssynth — the live synth engine of QsoundsXpro's Keys. A plain C interface for dart:ffi.
 *
 * Written for QsoundsXpro (no third-party synth code). Each instance is one polyphonic synth:
 * three oscillators (sine, triangle, saw, pulse, wavetable, FM, sync saw, S&H noise, alias, string) with
 * unison, FM between them, hard sync and ring modulation, sub and noise; two filters per note
 * (serial, parallel or one per side) with a waveshaper; two envelopes, six LFOs, a 16-slot
 * modulation matrix, glide, mono/legato, MPE, microtuning, and a delay and reverb. All instances mix to one sound card stream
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

	/* oscillator i (0, 1) at QS_OSC + i * QS_OSC_STRIDE + field; oscillator 3 at QS_OSC3 + field.
	   Waves: 0 sine, 1 triangle, 2 saw, 3 pulse, 4 wavetable, 5 FM, 6 sync saw (shape: the synced
	   pitch, 1..8x), 7 S&H noise (shape: smoothness), 8 alias (shape: fewer steps), 9 plucked
	   string (shape: how long and bright it rings; unison 2 or more plays two strings). */
	QS_OSC = 10,
	QS_OSC_STRIDE = 10,
	QS_OSC_ON = 0, QS_OSC_WAVE = 1, QS_OSC_OCT = 2, QS_OSC_SEMI = 3, QS_OSC_FINE = 4,
	QS_OSC_LEVEL = 5, QS_OSC_SHAPE = 6, QS_OSC_RATIO = 7, QS_OSC_UNISON = 8, QS_OSC_SPREAD = 9,

	QS_SUB = 30, QS_NOISE = 31,

	/* Filter types (both filters): 0 LP12, 1 LP24, 2 HP12, 3 BP, 4 notch, 5 ladder LP24,
	   6 HP24, 7 comb +, 8 comb -, 9 vowel (the cutoff moves through a e i o u). */
	QS_FILTER_ON = 40, QS_FILTER_TYPE = 41,
	QS_CUTOFF = 42 /* Hz at middle C */, QS_RESONANCE = 43 /* 0..1 */, QS_KEYTRACK = 44 /* 0..1 */,
	QS_FILTER_ENV = 45 /* octaves the mod envelope moves the cutoff, -6..6 */, QS_DRIVE = 46 /* 0..1 */,

	QS_AMP_A = 50, QS_AMP_D = 51, QS_AMP_S = 52, QS_AMP_R = 53,
	QS_MOD_A = 54, QS_MOD_D = 55, QS_MOD_S = 56, QS_MOD_R = 57,

	/* LFO i (0, 1) at QS_LFO + i * 4 + field, LFO 3..6 at QS_LFO3 + (i - 2) * 4 + field:
	   shape 0 sine 1 triangle 2 saw 3 square 4 random 5 step sequencer (qs_synth_lfo_steps),
	   rate Hz, retrigger 0/1 (per note, from the start), sync (0 free at the rate; otherwise one
	   cycle every [sync] beats at QS_TEMPO, e.g. 0.25 = a sixteenth note, 4 = a bar of 4/4). */
	QS_LFO = 60, QS_LFO_SHAPE = 0, QS_LFO_RATE = 1, QS_LFO_RETRIG = 2, QS_LFO_SYNC = 3,

	QS_DELAY_TIME = 70, QS_DELAY_FEEDBACK = 71, QS_DELAY_MIX = 72,
	QS_REVERB_SIZE = 73, QS_REVERB_DAMP = 74, QS_REVERB_MIX = 75,

	/* The drawn envelope (qs_synth_mseg): its length in seconds (0.02..30) and whether it loops
	   (0 plays once and holds its last point, 1 loops from start to end while the note sounds). */
	QS_MSEG_LENGTH = 76, QS_MSEG_LOOP = 77,

	QS_OSC3 = 80, /* + the oscillator fields above */

	/* Between the oscillators: ring modulation levels (osc 1 x osc 2, osc 2 x osc 3, 0..1), hard
	   sync of osc 2 and osc 3 to osc 1 (0/1), FM routing (0 off, 1 osc 2 > osc 1, 2 osc 3 > osc 2 >
	   osc 1, 3 osc 2 + osc 3 > osc 1) and its depth (0..1). A modulator sounds at its own level;
	   turn that to 0 to hear only the carrier. */
	QS_RING12 = 90, QS_RING23 = 91, QS_SYNC2 = 92, QS_SYNC3 = 93, QS_FM_ROUTE = 94, QS_FM_DEPTH = 95,

	/* Filter 2 (same types as filter 1), how the two are joined (0 serial: F1 > shaper > F2,
	   1 parallel: F1 + F2 > shaper, 2 stereo: F1 left, F2 right > shaper), and the waveshaper
	   (0 off, 1 soft, 2 hard clip, 3 asymmetric, 4 sine fold, 5 digital) with its drive (0..1). */
	QS_F2_ON = 100, QS_F2_TYPE = 101, QS_F2_CUTOFF = 102, QS_F2_RESONANCE = 103, QS_F2_KEYTRACK = 104,
	QS_F2_ENV = 105, QS_FILTER_ROUTE = 106, QS_SHAPER_TYPE = 107, QS_SHAPER_DRIVE = 108,

	QS_LFO3 = 110, /* LFO 3..6: 110..125 */
	QS_TEMPO = 126, /* beats per minute, for synced LFOs */

	/* 8 macros (0..1): knobs the player turns, or a keyboard's controllers (MIDI learn in the
	   app), that work as modulation sources. */
	QS_MACRO = 130,

	/* Per LFO (0..5): seconds after the note starts before the LFO sets in, and how long it then
	   takes to fade in (both 0..10, 0 = at once). For each note, also when the LFO is shared. */
	QS_LFO_DELAY = 140, QS_LFO_FADE = 146,

	/* The effects rack: QS_FX_SLOTS slots, each at QS_FX + slot * QS_FX_STRIDE + field, before the
	   delay and reverb. Type: 0 off, 1 phaser, 2 flanger, 3 chorus, 4 rotary speaker,
	   5 distortion, 6 EQ, 7 frequency shifter, 8 ring modulator, 9 tape, 10 resonator, 11 spring
	   reverb, 12 combulator, 13 bit crusher, 14 limiter. Mix 0..1 and four knobs A..D, all 0..1:
	     phaser      A rate, B depth, C feedback, D stages (4, 8 or 12)
	     flanger     A rate, B depth, C feedback (0.5 = none, below: negative), D delay
	     chorus      A rate, B depth, C width, D delay
	     rotary      A speed (slow 0 .. fast 1, it speeds up and slows down like a real one),
	                 B drive, C horn/drum balance, D width
	     distortion  A drive, B tone, C type (soft, hard, fold), D output
	     EQ          A low shelf, B mid, D high shelf (0.5 = flat, ±12 dB), C mid frequency
	     freq shift  A shift (0.5 = none, ±1 kHz), B feedback, C stereo (right side shifted the
	                 other way)
	     ring mod    A frequency (20 Hz .. 5 kHz), B shape (sine .. square), C stereo
	     tape        A drive, B wow and flutter, C tone, D hiss
	     resonator   A pitch (55 Hz .. 1.76 kHz), B resonance, C spread of its three notes
	                 (0 = one note, 0.5 = fifth and octave)
	     spring      A decay, B tone, C chirp, D spring length
	     combulator  A pitch (55 Hz .. 1.76 kHz), B feedback, C spread (0.5 = a fifth and an
	                 octave up), D tone
	     crusher     A fewer bits (16 .. 2), B lower sample rate (down to 500 Hz), C tone, D output
	     limiter     A drive (0 .. +24 dB into a -1 dB ceiling), B release, C width (0 mono,
	                 0.5 as it was, 1 twice as wide), D output (0.5 = unchanged) */
	QS_FX = 160, QS_FX_STRIDE = 8,
	QS_FX_TYPE = 0, QS_FX_MIX = 1, QS_FX_A = 2, QS_FX_B = 3, QS_FX_C = 4, QS_FX_D = 5,

	QS_PARAM_COUNT = 200
};

/* Modulation sources and destinations (qs_synth_mod). */
enum {
	QS_SRC_NONE = 0, QS_SRC_LFO1, QS_SRC_LFO2, QS_SRC_MODENV, QS_SRC_VELOCITY, QS_SRC_KEY,
	QS_SRC_MODWHEEL, QS_SRC_PRESSURE, QS_SRC_SLIDE, QS_SRC_RANDOM, QS_SRC_MSEG,
	QS_SRC_LFO3, QS_SRC_LFO4, QS_SRC_LFO5, QS_SRC_LFO6,
	QS_SRC_MACRO1, QS_SRC_MACRO2, QS_SRC_MACRO3, QS_SRC_MACRO4, QS_SRC_MACRO5, QS_SRC_MACRO6, QS_SRC_MACRO7, QS_SRC_MACRO8,
	QS_SRC_COUNT
};
enum {
	QS_DST_NONE = 0, QS_DST_PITCH /* ±24 semitones at amount 1 */, QS_DST_OSC1_PITCH, QS_DST_OSC2_PITCH,
	QS_DST_OSC1_SHAPE, QS_DST_OSC2_SHAPE, QS_DST_OSC1_LEVEL, QS_DST_OSC2_LEVEL,
	QS_DST_CUTOFF /* ±5 octaves */, QS_DST_RESONANCE, QS_DST_AMP, QS_DST_PAN,
	QS_DST_LFO1_RATE, QS_DST_LFO2_RATE, QS_DST_NOISE,
	QS_DST_OSC3_PITCH, QS_DST_OSC3_SHAPE, QS_DST_OSC3_LEVEL, QS_DST_CUTOFF2 /* ±5 octaves */, QS_DST_RESONANCE2,
	QS_DST_SHAPER_DRIVE, QS_DST_FM_DEPTH, QS_DST_RING,
	QS_DST_LFO3_RATE, QS_DST_LFO4_RATE, QS_DST_LFO5_RATE, QS_DST_LFO6_RATE, QS_DST_DELAY_MIX, QS_DST_REVERB_MIX, QS_DST_COUNT
};
#define QS_MOD_SLOTS 16
#define QS_FX_SLOTS 4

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

/* LFO [lfo] (0..5)'s step sequencer: [count] steps (1..QS_LFO_STEPS), each -1..1. */
#define QS_LFO_STEPS 16
#define QS_LFOS 6
QS_API void qs_synth_lfo_steps(int instance, int lfo, const float* steps, int count);

/* The wavetable oscillator [osc] (0..2) plays instead of the built-in one: [count] frames
   (1..QS_WT_FRAMES) of QS_WT_SIZE samples each, one after the other; the shape moves through them.
   Any offset is removed and the loudest frame made full level. Null for the built-in table. */
#define QS_WT_SIZE 2048
#define QS_WT_FRAMES 64
QS_API void qs_synth_wavetable(int instance, int osc, const float* frames, int count);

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
