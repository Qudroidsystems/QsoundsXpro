import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter_soloud/flutter_soloud.dart';

import '../data/song.dart';

/// Chord ID: finds the chords of a song, on the device.
///
/// Uses the song's harmonic stems (bass, guitar, piano, other — not drums or vocals, which only
/// blur the picture): a chromagram (how much of each of the 12 notes sounds, every ~0.19 s),
/// matched against major, minor, 7th and minor-7th chord shapes, with the bass note favouring the
/// chord's root, then smoothed so a chord only changes when the music clearly moves.
///
/// Songs separated on the server already come with chords (librosa); this is for the rest.
class ChordId {
  ChordId._();

  static const rate = 11025;
  static const notes = ['C', 'C#', 'D', 'Eb', 'E', 'F', 'F#', 'G', 'Ab', 'A', 'Bb', 'B'];

  /// The chords of [song], read from its stems.
  static Future<List<ChordSpan>> forSong(Song song) async {
    final harmonic = song.stems.where((s) => !['drums', 'vocals'].contains(s.name.toLowerCase())).toList();
    final use = harmonic.isNotEmpty ? harmonic : song.stems.where((s) => s.name.toLowerCase() != 'drums').toList();
    if (use.isEmpty) return const [];
    final seconds = max(1, song.durationMs) / 1000;
    final n = (seconds * rate).round();
    Float32List? mix;
    for (final st in use) {
      final raw = await SoLoud.instance.readSamplesFromFile(st.path, n);
      mix ??= Float32List(raw.length);
      for (var i = 0; i < raw.length && i < mix.length; i++) {
        mix[i] += raw[i];
      }
    }
    if (mix == null) return const [];
    return compute(detect, mix);
  }

  /// [audio] is mono at [rate].
  static List<ChordSpan> detect(Float32List audio) {
    const frame = 4096, hop = 2048;
    if (audio.length < frame * 2) return const [];
    final frames = (audio.length - frame) ~/ hop + 1;
    final window = Float64List(frame);
    for (var i = 0; i < frame; i++) {
      window[i] = 0.5 - 0.5 * cos(2 * pi * i / (frame - 1));
    }
    // Bin → pitch class, for the treble (110–2000 Hz) and the bass (40–250 Hz).
    final pc = Int8List(frame ~/ 2);
    final isTreble = List<bool>.filled(frame ~/ 2, false);
    final isBass = List<bool>.filled(frame ~/ 2, false);
    for (var k = 1; k < frame ~/ 2; k++) {
      final f = k * rate / frame;
      final midi = (69 + 12 * log(f / 440) / ln2).round();
      pc[k] = (midi % 12).toInt();
      isTreble[k] = f >= 110 && f <= 2000;
      isBass[k] = f >= 40 && f <= 250;
    }

    final chroma = List.generate(frames, (_) => Float64List(12));
    final bass = List.generate(frames, (_) => Float64List(12));
    final energy = Float64List(frames);
    final re = Float64List(frame), im = Float64List(frame);
    for (var f = 0; f < frames; f++) {
      final off = f * hop;
      for (var i = 0; i < frame; i++) {
        re[i] = audio[off + i] * window[i];
        im[i] = 0;
      }
      _fft(re, im);
      var e = 0.0;
      for (var k = 1; k < frame ~/ 2; k++) {
        final m = sqrt(re[k] * re[k] + im[k] * im[k]);
        e += m;
        if (isTreble[k]) chroma[f][pc[k]] += m;
        if (isBass[k]) bass[f][pc[k]] += m;
      }
      energy[f] = e;
      _normalize(chroma[f]);
      _normalize(bass[f]);
    }

    // Chord shapes: 12 roots × (major, minor, 7, m7), plus "no chord".
    final shapes = <(String, List<int>)>[('', [0, 4, 7]), ('m', [0, 3, 7]), ('7', [0, 4, 7, 10]), ('m7', [0, 3, 7, 10])];
    final names = <String>[];
    final templates = <Float64List>[];
    final roots = <int>[];
    for (var r = 0; r < 12; r++) {
      for (final (suffix, ints) in shapes) {
        final t = Float64List(12);
        for (final i in ints) {
          t[(r + i) % 12] = i == 0 ? 1.2 : 1.0;
        }
        _normalize(t);
        names.add('${notes[r]}$suffix');
        templates.add(t);
        roots.add(r);
      }
    }
    final states = names.length + 1; // last = no chord
    final quiet = _percentile(energy, 0.15) * 1.2;

    // Score of each state in each frame.
    final score = List.generate(frames, (_) => Float64List(states));
    for (var f = 0; f < frames; f++) {
      final silent = energy[f] <= quiet;
      for (var s = 0; s < names.length; s++) {
        var d = 0.0;
        for (var i = 0; i < 12; i++) {
          d += chroma[f][i] * templates[s][i];
        }
        // 7ths only when clearly there (they otherwise steal plain triads).
        if (names[s].endsWith('7')) d -= 0.04;
        d += 0.18 * bass[f][roots[s]];
        score[f][s] = silent ? 0 : d;
      }
      score[f][states - 1] = silent ? 1 : 0.35;
    }

    // Viterbi: best path where changing chord costs a little.
    const change = 0.22;
    final best = Float64List(states);
    final back = List.generate(frames, (_) => Int16List(states));
    for (var s = 0; s < states; s++) {
      best[s] = score[0][s];
    }
    final next = Float64List(states);
    for (var f = 1; f < frames; f++) {
      var top = 0;
      for (var s = 1; s < states; s++) {
        if (best[s] > best[top]) top = s;
      }
      for (var s = 0; s < states; s++) {
        final stay = best[s];
        final move = best[top] - change;
        if (stay >= move) {
          next[s] = stay + score[f][s];
          back[f][s] = s;
        } else {
          next[s] = move + score[f][s];
          back[f][s] = top;
        }
      }
      best.setAll(0, next);
    }
    var s = 0;
    for (var k = 1; k < states; k++) {
      if (best[k] > best[s]) s = k;
    }
    final path = Int16List(frames);
    for (var f = frames - 1; f >= 0; f--) {
      path[f] = s;
      s = back[f][s];
    }

    // Frames to spans; very short chords join their neighbour.
    final secPerFrame = hop / rate;
    final spans = <ChordSpan>[];
    var start = 0;
    for (var f = 1; f <= frames; f++) {
      if (f == frames || path[f] != path[start]) {
        final st = path[start];
        if (st < names.length) {
          spans.add(ChordSpan(start * secPerFrame, f * secPerFrame + (frame - hop) / rate, names[st]));
        }
        start = f;
      }
    }
    final merged = <ChordSpan>[];
    for (final c in spans) {
      if (merged.isNotEmpty && (c.name == merged.last.name || c.end - c.start < 0.6)) {
        final l = merged.removeLast();
        merged.add(ChordSpan(l.start, c.end, l.name));
      } else {
        merged.add(c);
      }
    }
    // A short gap (a chord ringing out) belongs to the chord before it.
    for (var i = 0; i + 1 < merged.length; i++) {
      final a = merged[i], b = merged[i + 1];
      if (b.start - a.end < 2.0) merged[i] = ChordSpan(a.start, b.start, a.name);
    }
    return merged;
  }

  static void _normalize(Float64List v) {
    var m = 0.0;
    for (final x in v) {
      m += x * x;
    }
    m = sqrt(m);
    if (m < 1e-9) return;
    for (var i = 0; i < v.length; i++) {
      v[i] /= m;
    }
  }

  static double _percentile(Float64List v, double p) {
    final c = Float64List.fromList(v)..sort();
    return c[(p * (c.length - 1)).round()];
  }

  /// In-place radix-2 FFT (length a power of two).
  static void _fft(Float64List re, Float64List im) {
    final n = re.length;
    for (var i = 1, j = 0; i < n; i++) {
      var bit = n >> 1;
      for (; j & bit != 0; bit >>= 1) {
        j ^= bit;
      }
      j ^= bit;
      if (i < j) {
        var t = re[i];
        re[i] = re[j];
        re[j] = t;
        t = im[i];
        im[i] = im[j];
        im[j] = t;
      }
    }
    for (var len = 2; len <= n; len <<= 1) {
      final ang = -2 * pi / len;
      final wr = cos(ang), wi = sin(ang);
      for (var i = 0; i < n; i += len) {
        var cr = 1.0, ci = 0.0;
        for (var k = 0; k < len ~/ 2; k++) {
          final ar = re[i + k], ai = im[i + k];
          final br = re[i + k + len ~/ 2] * cr - im[i + k + len ~/ 2] * ci;
          final bi = re[i + k + len ~/ 2] * ci + im[i + k + len ~/ 2] * cr;
          re[i + k] = ar + br;
          im[i + k] = ai + bi;
          re[i + k + len ~/ 2] = ar - br;
          im[i + k + len ~/ 2] = ai - bi;
          final ncr = cr * wr - ci * wi;
          ci = cr * wi + ci * wr;
          cr = ncr;
        }
      }
    }
  }
}
