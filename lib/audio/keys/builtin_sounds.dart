import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import 'sampler.dart';

/// A built-in keyboard sound.
class BuiltinSound {
  const BuiltinSound(this.id, this.name, this.family);

  final String id;
  final String name;
  final String family;
}

/// The keyboard sounds that come with QsoundsXpro, made by the app itself (no recordings to ship):
/// the notes are synthesized once — every half octave across the range — when a sound is first
/// chosen, then played as a sampled instrument.
class BuiltinSounds {
  BuiltinSounds._();

  static const rate = 44100;

  static const all = [
    BuiltinSound('epiano', 'Electric Piano', 'Pianos'),
    BuiltinSound('piano', 'Stage Piano', 'Pianos'),
    BuiltinSound('organ', 'Gospel Organ', 'Organs'),
    BuiltinSound('organ_soft', 'Soft Organ', 'Organs'),
    BuiltinSound('strings', 'Strings', 'Strings & pads'),
    BuiltinSound('pad', 'Warm Pad', 'Strings & pads'),
    BuiltinSound('choir', 'Choir Aah', 'Strings & pads'),
    BuiltinSound('bass', 'Synth Bass', 'Bass'),
    BuiltinSound('bells', 'Bells', 'Mallets & bells'),
  ];

  static BuiltinSound? byId(String id) => all.where((s) => s.id == id).firstOrNull;

  /// The instrument, ready to load (synthesized on another isolate).
  static Future<SamplerInstrument> make(String id) async {
    final sound = byId(id) ?? all.first;
    final raw = await compute(_render, sound.id);
    final zones = <SampleZone>[];
    for (var i = 0; i < raw.length; i++) {
      final r = raw[i];
      final lo = i == 0 ? 0 : ((raw[i - 1].$1 + r.$1) ~/ 2) + 1;
      final hi = i == raw.length - 1 ? 127 : (r.$1 + raw[i + 1].$1) ~/ 2;
      zones.add(SampleZone(audio: r.$2, rate: rate, root: r.$1, loKey: lo, hiKey: hi, loopStart: r.$3, attack: r.$4, release: r.$5));
    }
    return SamplerInstrument(name: sound.name, source: 'built-in', zones: zones);
  }

  // ------------------------------------------------------------------ synthesis (isolate)

  /// (root note, audio, loop start, attack, release) per recorded note.
  static List<(int, Float32List, int?, double, double)> _render(String id) {
    final (lo, hi) = switch (id) {
      'bass' => (24, 66),
      'bells' => (48, 102),
      _ => (24, 102),
    };
    final out = <(int, Float32List, int?, double, double)>[];
    for (var root = lo; root <= hi; root += 6) {
      final f = 440 * pow(2, (root - 69) / 12).toDouble();
      final (audio, loop, attack, release) = switch (id) {
        'epiano' => (_epiano(f), null, 0.0, 0.35),
        'piano' => (_piano(f), null, 0.0, 0.25),
        'organ' => _looped(_organ(f, soft: false), 0.005, 0.08),
        'organ_soft' => _looped(_organ(f, soft: true), 0.01, 0.12),
        'strings' => _looped(_ensemble(f, voices: 5, detuneCents: 8, cutoff: 3200, vibrato: 0.0015), 0.25, 0.6),
        'pad' => _looped(_ensemble(f, voices: 6, detuneCents: 13, cutoff: 1400, vibrato: 0.0008), 0.6, 1.2),
        'choir' => _looped(_choir(f), 0.3, 0.5),
        'bass' => (_bass(f), null, 0.0, 0.12),
        'bells' => (_bells(f), null, 0.0, 0.9),
        _ => (_epiano(f), null, 0.0, 0.35),
      };
      _normalize(audio, 0.7);
      out.add((root, audio, loop, attack, release));
    }
    return out;
  }

  static (Float32List, int?, double, double) _looped(Float32List a, double attack, double release) {
    final start = (a.length * 0.35).round();
    _crossfadeLoop(a, start, (rate * 0.12).round());
    return (a, start, attack, release);
  }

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

  /// One period of a waveform from harmonic amplitudes, for table playback.
  static Float32List _table(List<double> amps, {int size = 2048}) {
    final t = Float32List(size);
    for (var k = 1; k <= amps.length; k++) {
      final a = amps[k - 1];
      if (a == 0) continue;
      for (var i = 0; i < size; i++) {
        t[i] += a * sin(2 * pi * k * i / size);
      }
    }
    return t;
  }

  static double _read(Float32List t, double phase) {
    final p = phase * t.length;
    final i = p.floor();
    final fr = p - i;
    final a = t[i % t.length], b = t[(i + 1) % t.length];
    return a + (b - a) * fr;
  }

  /// FM electric piano: a bell-like tine over a warm body, softening as it rings.
  static Float32List _epiano(double f) {
    final n = (rate * 3.0).round();
    final out = Float32List(n);
    final dec = 0.9 + f / 900;
    for (var i = 0; i < n; i++) {
      final t = i / rate;
      final index = 1.6 * exp(-t * 2.4) + 0.25;
      final body = sin(2 * pi * f * t + index * sin(2 * pi * f * t));
      final tine = 14 * f < rate / 2.2 ? 0.22 * exp(-t * 14) * sin(2 * pi * 14 * f * t) : 0.0;
      final env = min(1.0, t / 0.002) * exp(-t * dec);
      out[i] = (body + tine) * env;
    }
    return out;
  }

  /// A piano: slightly stretched partials from two strings a hair apart, each dying away at its
  /// own pace, with the thump of the hammer.
  static Float32List _piano(double f) {
    final n = (rate * 3.2).round();
    final out = Float32List(n);
    const b = 0.00035; // inharmonicity
    final rnd = Random(f.round());
    for (var k = 1; k <= 14; k++) {
      final fk = k * f * sqrt(1 + b * k * k);
      if (fk > rate / 2.3) break;
      final amp = 1 / pow(k, 1.15) * (k == 1 ? 0.8 : 1.0);
      final dec = 0.55 + 0.22 * k + f / 1800;
      for (final cents in const [-0.7, 0.7]) {
        final w = 2 * pi * fk * pow(2, cents / 1200) / rate;
        // Phasor recurrence: cheap sines.
        var c = 1.0, s = 0.0;
        final cw = cos(w), sw = sin(w);
        var env = amp * 0.5;
        final dEnv = exp(-dec / rate);
        for (var i = 0; i < n; i++) {
          out[i] += s * env;
          final nc = c * cw - s * sw;
          s = c * sw + s * cw;
          c = nc;
          env *= dEnv;
        }
      }
    }
    // Hammer: a short burst of filtered noise.
    var lp = 0.0;
    final hn = (rate * 0.012).round();
    for (var i = 0; i < hn && i < n; i++) {
      lp += (rnd.nextDouble() * 2 - 1 - lp) * 0.2;
      out[i] += lp * 0.6 * (1 - i / hn);
    }
    for (var i = 0; i < min(n, 80); i++) {
      out[i] *= i / 80;
    }
    return out;
  }

  /// A drawbar organ: footages 16', 8', 5⅓', 4', 2⅔', 2', with key click and a slow tremolo.
  static Float32List _organ(double f, {required bool soft}) {
    final n = (rate * 1.6).round();
    final out = Float32List(n);
    // Drawbars as multiples of the note: 0.5, 1, 1.5, 2, 3, 4 (soft: fewer upper bars).
    final bars = soft ? const [(0.5, 0.5), (1.0, 1.0), (2.0, 0.35)] : const [(0.5, 0.7), (1.0, 1.0), (1.5, 0.6), (2.0, 0.8), (3.0, 0.45), (4.0, 0.5)];
    final rnd = Random(3);
    for (var i = 0; i < n; i++) {
      final t = i / rate;
      var s = 0.0;
      for (final (m, a) in bars) {
        if (m * f < rate / 2.3) s += a * sin(2 * pi * m * f * t);
      }
      final trem = 1 + (soft ? 0.04 : 0.08) * sin(2 * pi * 6.2 * t);
      final click = !soft && i < rate * 0.004 ? (rnd.nextDouble() * 2 - 1) * 0.3 * (1 - i / (rate * 0.004)) : 0.0;
      out[i] = s * trem + click;
    }
    return out;
  }

  /// Several detuned, gently filtered saws: strings and pads.
  static Float32List _ensemble(double f, {required int voices, required double detuneCents, required double cutoff, required double vibrato}) {
    final n = (rate * 2.0).round();
    final out = Float32List(n);
    final kmax = max(1, min(256, (rate / 2.3 / f).floor()));
    final table = _table([for (var k = 1; k <= kmax; k++) 1 / k / (1 + pow(k * f / cutoff, 2))]);
    final rnd = Random(f.round() * 7);
    for (var v = 0; v < voices; v++) {
      final det = pow(2, ((v / max(1, voices - 1)) * 2 - 1) * detuneCents / 1200).toDouble();
      var phase = rnd.nextDouble();
      final vibRate = 5.0 + rnd.nextDouble();
      final vibPhase = rnd.nextDouble() * 2 * pi;
      for (var i = 0; i < n; i++) {
        final t = i / rate;
        final fi = f * det * (1 + vibrato * sin(2 * pi * vibRate * t + vibPhase));
        phase += fi / rate;
        if (phase >= 1) phase -= 1;
        out[i] += _read(table, phase) / voices;
      }
    }
    return out;
  }

  /// "Aah": voices shaped by the vowel's formants, with vibrato.
  static Float32List _choir(double f) {
    final n = (rate * 2.0).round();
    final out = Float32List(n);
    const formants = [(700.0, 110.0, 1.0), (1220.0, 120.0, 0.5), (2600.0, 160.0, 0.25)];
    final kmax = max(1, min(200, (rate / 2.3 / f).floor()));
    final amps = <double>[];
    for (var k = 1; k <= kmax; k++) {
      final fk = k * f;
      var a = 0.0;
      for (final (fc, bw, g) in formants) {
        a += g * exp(-pow((fk - fc) / bw, 2) / 2);
      }
      amps.add(a / sqrt(k) + (k == 1 ? 0.15 : 0.0));
    }
    final table = _table(amps);
    final rnd = Random(11);
    for (var v = 0; v < 4; v++) {
      final det = pow(2, (v - 1.5) * 6 / 1200).toDouble();
      var phase = rnd.nextDouble();
      final vr = 4.8 + rnd.nextDouble() * 0.8;
      for (var i = 0; i < n; i++) {
        final t = i / rate;
        phase += f * det * (1 + 0.004 * sin(2 * pi * vr * t + v)) / rate;
        if (phase >= 1) phase -= 1;
        out[i] += _read(table, phase) / 4;
      }
    }
    return out;
  }

  /// A synth bass: saw and sub sine through a filter that closes after the attack.
  static Float32List _bass(double f) {
    final n = (rate * 2.0).round();
    final out = Float32List(n);
    var phase = 0.0;
    const block = 256;
    for (var b0 = 0; b0 < n; b0 += block) {
      final t = b0 / rate;
      final cutoff = 250 + 2200 * exp(-t * 9);
      final kmax = max(1, min(24, (rate / 2.3 / f).floor()));
      final amps = [for (var k = 1; k <= kmax; k++) 1 / k / (1 + pow(k * f / cutoff, 4))];
      for (var i = b0; i < min(n, b0 + block); i++) {
        phase += f / rate;
        if (phase >= 1) phase -= 1;
        var s = 0.9 * sin(2 * pi * phase); // sub
        for (var k = 0; k < amps.length; k++) {
          s += amps[k] * sin(2 * pi * (k + 1) * phase) * 0.6;
        }
        final tt = i / rate;
        out[i] = s * min(1.0, tt / 0.003) * exp(-tt * 0.6);
      }
    }
    return out;
  }

  /// FM bells: an inharmonic ring that fades slowly.
  static Float32List _bells(double f) {
    final n = (rate * 4.0).round();
    final out = Float32List(n);
    for (var i = 0; i < n; i++) {
      final t = i / rate;
      final index = 3.5 * exp(-t * 1.6) + 0.3;
      out[i] = sin(2 * pi * f * t + index * sin(2 * pi * f * 3.5 * t)) * min(1.0, t / 0.001) * exp(-t * 1.1);
    }
    return out;
  }
}
