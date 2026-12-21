import 'dart:math';

import 'package:flutter/foundation.dart';

import 'sampler.dart';
import 'synth_patch.dart';

/// Turns a [SynthPatch] into a playable instrument: every half octave across the keyboard one
/// note is rendered (band-limited oscillators, unison, FM, wavetable, sub, noise, envelope) on
/// another isolate, then played by the [SamplerInstrument] like the built-in sounds. Held notes
/// loop their sustain; notes without sustain ring out once.
class SynthEngine {
  SynthEngine._();

  static const rate = 44100;

  static Future<SamplerInstrument> make(SynthPatch p) async {
    final raw = await compute(render, p.toJson());
    final zones = <SampleZone>[];
    for (var i = 0; i < raw.length; i++) {
      final r = raw[i];
      final lo = i == 0 ? 0 : ((raw[i - 1].$1 + r.$1) ~/ 2) + 1;
      final hi = i == raw.length - 1 ? 127 : (r.$1 + raw[i + 1].$1) ~/ 2;
      // The attack is in the recording; the release is the sampler's fade.
      zones.add(SampleZone(audio: r.$2, rate: rate, root: r.$1, loKey: lo, hiKey: hi, loopStart: r.$3, attack: 0, release: p.release));
    }
    return SamplerInstrument(name: p.name, source: 'synth', zones: zones);
  }

  /// (root note, audio, loop start) for each rendered note. Runs on an isolate.
  static List<(int, Float32List, int?)> render(Map<String, dynamic> json) {
    final p = SynthPatch.fromJson(json);
    return [
      for (var root = 24; root <= 102; root += 6) renderNote(p, root),
    ];
  }

  /// One note of [p] at MIDI [root].
  static (int, Float32List, int?) renderNote(SynthPatch p, int root) {
    final f = 440 * pow(2, (root - 69) / 12).toDouble();
    final held = p.sustain > 0.001;
    final a = p.attack, d = p.decay;
    // Held: attack, decay, then a second of sustain to loop. Not held: until the decay has died.
    final loopAt = held ? min(7.0, a + d + 0.05) : null;
    final seconds = held ? loopAt! + 1.0 : min(8.0, a + d * 2 + 0.05);
    final n = (seconds * rate).round();
    final out = Float32List(n);
    final rnd = Random(root * 31 + 7);

    for (final o in p.oscs) {
      if (!o.on || o.level <= 0) continue;
      final fo = f * o.pitch;
      if (fo * 0.5 > rate / 2) continue;
      final voices = o.unison;
      final gain = o.level / sqrt(voices);
      // One table for all the unison voices, safe for the highest of them.
      final top = fo * pow(2, (voices == 1 ? 0 : o.spread) / 1200).toDouble();
      final wave = o.wave.offline;
      final table = wave == SynthWave.fm ? null : _table(_spectrum(wave, o.shape, top));
      for (var v = 0; v < voices; v++) {
        final cents = voices == 1 ? 0.0 : o.spread * (2 * v / (voices - 1) - 1);
        final fv = fo * pow(2, cents / 1200).toDouble();
        if (table == null) {
          _fm(out, fv, o.ratio, o.shape, gain, rnd.nextDouble());
        } else {
          _read(out, table, fv, gain, rnd.nextDouble());
        }
      }
    }
    if (p.subLevel > 0) {
      final w = 2 * pi * f * 0.5 / rate;
      for (var i = 0; i < n; i++) {
        out[i] += p.subLevel * sin(w * i);
      }
    }
    if (p.noiseLevel > 0) {
      var lp = 0.0;
      for (var i = 0; i < n; i++) {
        lp += (rnd.nextDouble() * 2 - 1 - lp) * 0.6;
        out[i] += p.noiseLevel * 0.5 * lp;
      }
    }

    // Amplitude envelope: linear attack, exponential decay to the sustain level.
    final tau = d / 3;
    for (var i = 0; i < n; i++) {
      final t = i / rate;
      final e = t < a ? t / a : p.sustain + (1 - p.sustain) * exp(-(t - a) / tau);
      out[i] *= e;
    }
    final declick = min(n, (rate * 0.002).round());
    for (var i = 0; i < declick; i++) {
      out[i] *= i / declick;
    }

    int? loopStart;
    if (held) {
      loopStart = (loopAt! * rate).round();
      _crossfadeLoop(out, loopStart, (rate * 0.15).round());
    } else {
      final tail = min(n, (rate * 0.01).round());
      for (var i = 0; i < tail; i++) {
        out[n - 1 - i] *= i / tail;
      }
    }
    _normalize(out, 0.7);
    return (root, out, loopStart);
  }

  // ------------------------------------------------------------------ oscillators

  /// Harmonic amplitudes (sine part, cosine part) of [wave], only up to what stays below Nyquist
  /// when the note is bent and pitched up within its zone.
  static (List<double>, List<double>) _spectrum(SynthWave wave, double shape, double f) {
    final kmax = max(1, min(400, (rate / 2 / (f * 1.45)).floor()));
    final s = List<double>.filled(kmax, 0), c = List<double>.filled(kmax, 0);
    switch (wave) {
      case SynthWave.sine:
        s[0] = 1;
      case SynthWave.triangle:
        _triangle(s);
      case SynthWave.saw:
        final cutoff = 300 * pow(2, shape * 6.5);
        for (var k = 1; k <= kmax; k++) {
          s[k - 1] = 1 / k / (1 + pow(k * f / cutoff, 2));
        }
      case SynthWave.square:
        _pulse(c, 0.05 + shape * 0.45);
      case SynthWave.wavetable:
        // Frames: sine → triangle → saw → square → "aah" → organ; the position sweeps them.
        final frames = <List<double>>[
          for (var fr = 0; fr < 6; fr++) List<double>.filled(kmax, 0),
        ];
        frames[0][0] = 1;
        _triangle(frames[1]);
        for (var k = 1; k <= kmax; k++) {
          frames[2][k - 1] = 1 / k;
          frames[3][k - 1] = k.isOdd ? 1 / k : 0;
          frames[4][k - 1] = _aah(k * f) / sqrt(k);
        }
        const organ = [1.0, 0.7, 0.55, 0.65, 0, 0.45, 0, 0.4];
        for (var k = 0; k < min(kmax, organ.length); k++) {
          frames[5][k] = organ[k].toDouble();
        }
        final pos = shape.clamp(0.0, 1.0) * (frames.length - 1);
        final i0 = pos.floor().clamp(0, frames.length - 2), w = pos - i0;
        for (var k = 0; k < kmax; k++) {
          s[k] = frames[i0][k] * (1 - w) + frames[i0 + 1][k] * w;
        }
      case SynthWave.fm:
        s[0] = 1; // (rendered directly)
      case SynthWave.syncSaw || SynthWave.shNoise || SynthWave.alias || SynthWave.string:
        s[0] = 1; // live engine only: callers pass [SynthWave.offline]
    }
    return (s, c);
  }

  static void _triangle(List<double> s) {
    for (var k = 1; k <= s.length; k += 2) {
      s[k - 1] = ((k ~/ 2).isEven ? 1 : -1) / (k * k);
    }
  }

  static void _pulse(List<double> c, double width) {
    for (var k = 1; k <= c.length; k++) {
      c[k - 1] = 2 / (k * pi) * sin(pi * k * width);
    }
  }

  /// The "aah" vowel's formants.
  static double _aah(double hz) {
    var a = 0.0;
    for (final (fc, bw, g) in const [(700.0, 130.0, 1.0), (1220.0, 140.0, 0.5), (2600.0, 180.0, 0.25)]) {
      a += g * exp(-pow((hz - fc) / bw, 2) / 2);
    }
    return a + 0.02;
  }

  static const _size = 4096;

  /// One period (plus a wrap-around sample) built from [spec], peak 1.
  static Float32List _table((List<double>, List<double>) spec) {
    final (s, c) = spec;
    final t = Float32List(_size + 1);
    for (var k = 1; k <= s.length; k++) {
      final as = s[k - 1], ac = c[k - 1];
      if (as == 0 && ac == 0) continue;
      final w = 2 * pi * k / _size;
      // Phasor recurrence: one sin/cos per harmonic.
      var cs = 1.0, sn = 0.0;
      final cw = cos(w), sw = sin(w);
      for (var i = 0; i < _size; i++) {
        t[i] += as * sn + ac * cs;
        final nc = cs * cw - sn * sw;
        sn = cs * sw + sn * cw;
        cs = nc;
      }
    }
    var peak = 0.0;
    for (var i = 0; i < _size; i++) {
      peak = max(peak, t[i].abs());
    }
    if (peak > 0) {
      for (var i = 0; i < _size; i++) {
        t[i] /= peak;
      }
    }
    t[_size] = t[0];
    return t;
  }

  /// Adds a voice reading [t] at [hz], starting at [phase] (0…1).
  static void _read(Float32List out, Float32List t, double hz, double gain, double phase) {
    final inc = hz / rate * _size;
    var p = phase * _size;
    for (var i = 0; i < out.length; i++) {
      final j = p.floor();
      final fr = p - j;
      out[i] += gain * (t[j] + (t[j + 1] - t[j]) * fr);
      p += inc;
      if (p >= _size) p -= _size;
    }
  }

  /// Two-operator FM: a sine carrier at [hz] whose phase a sine at [ratio] × [hz] moves.
  /// [amount] (0…1) sets the modulation index, eased off for high notes to keep it clean.
  static void _fm(Float32List out, double hz, double ratio, double amount, double gain, double phase) {
    final mod = hz * ratio;
    final index = amount * 8 * min(1.0, 2500 / mod);
    final wc = 2 * pi * hz / rate, wm = 2 * pi * mod / rate;
    final p0 = phase * 2 * pi;
    for (var i = 0; i < out.length; i++) {
      out[i] += gain * sin(p0 + wc * i + index * sin(wm * i));
    }
  }

  // ------------------------------------------------------------------ helpers

  /// Makes the end flow into [start]: the last [fade] samples blend into the ones before [start].
  static void _crossfadeLoop(Float32List a, int start, int fade) {
    final end = a.length;
    for (var i = 0; i < fade; i++) {
      final w = i / fade;
      final e = end - fade + i, s = start - fade + i;
      if (s < 0) continue;
      a[e] = a[e] * (1 - w) + a[s] * w;
    }
  }

  static void _normalize(Float32List a, double to) {
    var p = 0.0;
    for (final x in a) {
      if (x.abs() > p) p = x.abs();
    }
    if (p < 1e-9) return;
    final g = to / p;
    for (var i = 0; i < a.length; i++) {
      a[i] *= g;
    }
  }
}
