/*
 * qsvst3 — the VST3 host of QsoundsXpro. A plain C interface for dart:ffi.
 *
 * Strings returned are owned by the library and stay valid until the next call of the same
 * function. Instance ids are > 0; 0 means failure (see qs_vst3_error).
 */
#pragma once

#include <stdint.h>

#ifdef _WIN32
#define QS_API __declspec(dllexport)
#else
#define QS_API __attribute__((visibility("default")))
#endif

#ifdef __cplusplus
extern "C" {
#endif

/* JSON array of the VST3 classes found in the system folders:
   [{"path":"…","id":"…","name":"…","vendor":"…","kind":"instrument"|"effect","sub":"Instrument|Piano"}] */
QS_API const char* qs_vst3_scan(void);

/* Opens the sound card. Returns 1 on success. */
QS_API int qs_vst3_start(double sample_rate, int block_size);
QS_API void qs_vst3_stop(void);

/* Loads class [id] of the plug-in bundle at [path]; returns an instance id or 0. */
QS_API int qs_vst3_load(const char* path, const char* id);
QS_API void qs_vst3_unload(int instance);

/* A raw MIDI message: note on/off, controller (incl. sustain 64), pitch bend, channel pressure. */
QS_API void qs_vst3_midi(int instance, int status, int data1, int data2);
QS_API void qs_vst3_all_notes_off(int instance);

QS_API void qs_vst3_volume(int instance, float volume);
QS_API void qs_vst3_master(float volume);

/* Peak output level since the last call (0–1). */
QS_API float qs_vst3_level(void);

/* The plug-in's own editor in a window of its own. Returns 1 if it has one. */
QS_API int qs_vst3_open_editor(int instance, const char* title);
QS_API void qs_vst3_close_editor(int instance);

/* Effects for the Record Studio's tracks. They are not played by the sound card: a whole track is
   put through at once. Load, begin, state and the editor belong to the app's UI thread; process may
   run on any. An effect's editor opens and closes with the two functions above, and it unloads with
   qs_vst3_unload. */
QS_API int qs_vst3_fx_load(const char* path, const char* id, double sample_rate, int block_size);

/* Before each render: silences what still rings. Returns the samples the effect rings on after its
   input (INT64_MAX: for ever), or -1 when it failed. */
QS_API int64_t qs_vst3_fx_begin(int instance, double tempo, int beats_per_bar);

/* [frames] of stereo through the effect, in place, with its delay taken out. Returns 1 if it worked. */
QS_API int qs_vst3_fx_process(int instance, float* left, float* right, int64_t frames);

/* Grows each time something is changed in the effect's window. */
QS_API int qs_vst3_fx_changes(int instance);

/* The effect's settings, to keep with the song; the size, or -1 when they can't be read now. The
   bytes stay valid until the next call for the same instance. */
QS_API int64_t qs_vst3_fx_state(int instance, const uint8_t** bytes);
QS_API int qs_vst3_fx_set_state(int instance, const uint8_t* bytes, int64_t size);

QS_API const char* qs_vst3_error(void);

#ifdef __cplusplus
}
#endif
