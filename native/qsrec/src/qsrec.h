/*
 * qsrec: the recording engine of QsoundsXpro's Record Studio (Mac, Windows, Linux).
 *
 * Records several inputs of one audio interface at once (one mono WAV each), lets the player hear
 * the armed inputs through their effects, and plays the song's tracks and the click meanwhile.
 * The sound card's own clocks line the recording up with the song.
 *
 * One engine per process. Call from one thread at a time; the audio threads are its own.
 */
#ifndef QSREC_H
#define QSREC_H

#include <stdint.h>

#if defined(_WIN32)
#define QR_API __declspec(dllexport)
#else
#define QR_API __attribute__((visibility("default")))
#endif

#define QR_SLOTS 8
#define QR_FX_PARAMS 28

#ifdef __cplusplus
extern "C" {
#endif

/* Bumped when the interface changes: the app ignores a library of another version. */
QR_API int qs_rec_version(void);

/* Looks the inputs up again; returns how many there are. */
QR_API int qs_rec_inputs(void);
/* Id and name (UTF-8) of input i; returns its channels, 0 if unknown, -1 if there is no such input. */
QR_API int qs_rec_input(int i, char* id, int id_size, char* name, int name_size, int* is_default);

/* Opens the input (NULL or "" = the system's) and the default output. Returns the input's channels, 0 on failure. */
QR_API int qs_rec_open(const char* input_id, double sample_rate, int block_size);
QR_API void qs_rec_close(void);
QR_API int qs_rec_is_open(void);
/* 1 once both devices are running steadily: the song can start. */
QR_API int qs_rec_ready(void);
/* 1 if a device stopped by itself (unplugged). */
QR_API int qs_rec_lost(void);
QR_API const char* qs_rec_error(void);

/* An input slot (one per armed track): input channel (from 0, -1 = off), heard or not, and its place in the mix. */
QR_API void qs_rec_slot(int slot, int channel, int monitor, float gain_left, float gain_right);
/* The slot's effects, as QR_FX_PARAMS values (see the fx list in qsrec.cpp); NULL = none. */
QR_API void qs_rec_slot_fx(int slot, const float* params);
/* The slot's peak since the last call. */
QR_API float qs_rec_level(int slot);

/* The song: clear it, add tracks (mono, from the song's start), the click (a count-in, then a loop). */
QR_API void qs_rec_song_clear(void);
QR_API int qs_rec_song_track(const float* samples, int64_t frames, float gain_left, float gain_right);
QR_API void qs_rec_song_gain(int track, float gain_left, float gain_right);
QR_API void qs_rec_song_click(const float* samples, int64_t frames, int64_t count_in);

/* Starts writing a slot's input to a mono 32-bit float WAV. Call for each slot, then qs_rec_record(1). */
QR_API int qs_rec_file(int slot, const char* path);
QR_API int qs_rec_record(int on);
/* Rolls the song from a sample of it (after the count-in). Record first, so nothing is missed. */
QR_API void qs_rec_roll(int64_t from);
QR_API void qs_rec_halt(void);
/* Samples since the roll, count-in included; -1 when not rolling. */
QR_API int64_t qs_rec_position(void);

/* Which sample of the recorded files was played along with the song's first sample after the count-in. */
QR_API int64_t qs_rec_lead(void);
/* Samples written to each file, and samples lost because the disk could not keep up. */
QR_API int64_t qs_rec_written(void);
QR_API int64_t qs_rec_dropped(void);

/* The effects on a buffer, in place (to check them against the app's own mix). */
QR_API void qs_rec_fx(const float* params, float* samples, int64_t frames, double sample_rate);

#ifdef __cplusplus
}
#endif
#endif
