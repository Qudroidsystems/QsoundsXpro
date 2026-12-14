/*
 * qsvst3 — the VST3 instrument host of QsoundsXpro. A plain C interface for dart:ffi.
 *
 * Strings returned are owned by the library and stay valid until the next call of the same
 * function. Instance ids are > 0; 0 means failure (see qs_vst3_error).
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

QS_API const char* qs_vst3_error(void);

#ifdef __cplusplus
}
#endif
