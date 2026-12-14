import 'dart:math';
import 'dart:typed_data';

import 'drum_voice.dart';

/// The sounds of a kit: one mono sample per voice at [sampleRate].
///
/// A kit is either made here by synthesis (the built-in "studio" kit: no sample files, no licences,
/// always available offline) or loaded from WAV files later (recorded kits).
class DrumKit {
  DrumKit(this.id, this.name, this.sampleRate, this.samples, {Map<DrumVoice, double>? gains})
      : gains = gains ?? const {};

  final String id;
  final String name;
  final int sampleRate;
  final Map<DrumVoice, Float32List> samples;

  /// Per-voice level (1.0 = as recorded), for balancing a kit.
  final Map<DrumVoice, double> gains;

  Float32List? sample(DrumVoice v) => samples[v];
  double gain(DrumVoice v) => gains[v] ?? 1.0;
}

/// Builds the built-in kit by synthesis. Deterministic: the same sounds every time.
class SynthKit {
  SynthKit._();

  static const int defaultRate = 44100;

  static DrumKit build({int sampleRate = defaultRate}) {
    final s = _Synth(sampleRate);
    return DrumKit('studio', 'Studio (built in)', sampleRate, {
      DrumVoice.kick: s.kick(),
      DrumVoice.snare: s.snare(),
      DrumVoice.sideStick: s.sideStick(),
      DrumVoice.clap: s.clap(),
      DrumVoice.hatClosed: s.hat(decay: 0.045, level: 0.55),
      DrumVoice.hatPedal: s.hat(decay: 0.03, level: 0.4, tone: 0.6),
      DrumVoice.hatOpen: s.hat(decay: 0.32, level: 0.5),
      DrumVoice.ride: s.ride(),
      DrumVoice.rideBell: s.bell(),
      DrumVoice.crash: s.crash(),
      DrumVoice.tomHigh: s.tom(start: 260, end: 190),
      DrumVoice.tomMid: s.tom(start: 190, end: 140),
      DrumVoice.tomFloor: s.tom(start: 130, end: 92, length: 0.6),
      DrumVoice.shaker: s.shaker(),
      DrumVoice.cowbell: s.cowbell(),
      DrumVoice.talkingDrum: s.talkingDrum(),
      DrumVoice.conga: s.conga(),
      DrumVoice.click: s.click(1000, 0.5),
      DrumVoice.clickAccent: s.click(1600, 0.75),
    });
  }
}

class _Synth {
  _Synth(this.rate);

  final int rate;
  final _rand = Random(7); // fixed seed: identical sounds on every device

  Float32List _buf(double seconds) => Float32List((seconds * rate).round());

  double _noise() => _rand.nextDouble() * 2 - 1;

  /// Exponential decay envelope with a short attack (avoids clicks at the start).
  double _env(int i, double decay, {double attack = 0.001}) {
    final t = i / rate;
    final a = t < attack ? t / attack : 1.0;
    return a * exp(-t / decay);
  }

  /// One-pole high-pass, in place.
  void _highpass(Float32List b, double cutoff) {
    final rc = 1 / (2 * pi * cutoff), dt = 1 / rate, a = rc / (rc + dt);
    var prevIn = 0.0, prevOut = 0.0;
    for (var i = 0; i < b.length; i++) {
      final x = b[i];
      final y = a * (prevOut + x - prevIn);
      prevIn = x;
      prevOut = y;
      b[i] = y;
    }
  }

  /// One-pole low-pass, in place.
  void _lowpass(Float32List b, double cutoff) {
    final rc = 1 / (2 * pi * cutoff), dt = 1 / rate, a = dt / (rc + dt);
    var y = 0.0;
    for (var i = 0; i < b.length; i++) {
      y += a * (b[i] - y);
      b[i] = y;
    }
  }

  /// A sine whose pitch glides from [start] to [end] Hz.
  double _sweepPhase(int i, double start, double end, double glide, List<double> phase) {
    final t = i / rate;
    final f = end + (start - end) * exp(-t / glide);
    phase[0] += 2 * pi * f / rate;
    return sin(phase[0]);
  }

  Float32List kick() {
    final b = _buf(0.5);
    final ph = [0.0];
    for (var i = 0; i < b.length; i++) {
      final body = _sweepPhase(i, 150, 48, 0.03, ph) * _env(i, 0.16);
      final click = i < rate * 0.004 ? _noise() * (1 - i / (rate * 0.004)) * 0.35 : 0.0;
      b[i] = (body * 0.95 + click).toDouble();
    }
    return b;
  }

  Float32List snare() {
    final b = _buf(0.35);
    final noise = _buf(0.35);
    for (var i = 0; i < noise.length; i++) {
      noise[i] = _noise();
    }
    _highpass(noise, 1200);
    final ph = [0.0];
    for (var i = 0; i < b.length; i++) {
      final body = _sweepPhase(i, 260, 180, 0.02, ph) * _env(i, 0.06) * 0.55;
      b[i] = body + noise[i] * _env(i, 0.11) * 0.8;
    }
    return b;
  }

  Float32List sideStick() {
    final b = _buf(0.12);
    final ph = [0.0];
    for (var i = 0; i < b.length; i++) {
      final tone = _sweepPhase(i, 1800, 1500, 0.01, ph) * _env(i, 0.012) * 0.6;
      b[i] = tone + _noise() * _env(i, 0.004) * 0.4;
    }
    _highpass(b, 400);
    return b;
  }

  Float32List clap() {
    final b = _buf(0.3);
    for (var i = 0; i < b.length; i++) {
      final t = i / rate;
      // Three quick slaps, then the room.
      var e = 0.0;
      for (final start in const [0.0, 0.011, 0.023]) {
        if (t >= start) e += exp(-(t - start) / 0.006);
      }
      e += t > 0.023 ? 0.6 * exp(-(t - 0.023) / 0.09) : 0;
      b[i] = _noise() * e * 0.5;
    }
    _highpass(b, 900);
    _lowpass(b, 6000);
    return b;
  }

  Float32List hat({required double decay, required double level, double tone = 1.0}) {
    final b = _buf(decay * 6);
    // Metallic: square waves at inharmonic ratios, plus noise.
    const ratios = [2.0, 3.0, 4.16, 5.43, 6.79, 8.21];
    final base = 40.0 * tone;
    for (var i = 0; i < b.length; i++) {
      final t = i / rate;
      var m = 0.0;
      for (final r in ratios) {
        m += sin(2 * pi * base * r * 20 * t) >= 0 ? 1 : -1;
      }
      b[i] = (m / ratios.length * 0.5 + _noise() * 0.5) * _env(i, decay, attack: 0.0005);
    }
    _highpass(b, 7000);
    for (var i = 0; i < b.length; i++) {
      b[i] *= level * 1.6;
    }
    return b;
  }

  Float32List ride() {
    final b = _buf(1.2);
    const partials = [[3150.0, 0.5], [4630.0, 0.35], [5410.0, 0.3], [7120.0, 0.25]];
    for (var i = 0; i < b.length; i++) {
      final t = i / rate;
      var m = 0.0;
      for (final p in partials) {
        m += sin(2 * pi * p[0] * t) * p[1];
      }
      b[i] = (m * 0.6 + _noise() * 0.25) * _env(i, 0.35) * 0.55 + _noise() * _env(i, 0.01) * 0.25;
    }
    _highpass(b, 2500);
    return b;
  }

  Float32List bell() {
    final b = _buf(1.0);
    for (var i = 0; i < b.length; i++) {
      final t = i / rate;
      final m = sin(2 * pi * 1250 * t) * 0.6 + sin(2 * pi * 1870 * t) * 0.35 + sin(2 * pi * 3010 * t) * 0.2;
      b[i] = m * _env(i, 0.28) * 0.6;
    }
    return b;
  }

  Float32List crash() {
    final b = _buf(2.2);
    for (var i = 0; i < b.length; i++) {
      final t = i / rate;
      final m = sin(2 * pi * 4250 * t) * 0.2 + sin(2 * pi * 5900 * t) * 0.15;
      b[i] = (_noise() * 0.85 + m) * _env(i, 0.55, attack: 0.002) * 0.55;
    }
    _highpass(b, 3000);
    return b;
  }

  Float32List tom({required double start, required double end, double length = 0.45}) {
    final b = _buf(length);
    final ph = [0.0];
    for (var i = 0; i < b.length; i++) {
      final body = _sweepPhase(i, start, end, 0.05, ph) * _env(i, length / 3);
      b[i] = body * 0.85 + _noise() * _env(i, 0.006) * 0.15;
    }
    return b;
  }

  Float32List shaker() {
    final b = _buf(0.12);
    for (var i = 0; i < b.length; i++) {
      final t = i / rate;
      final e = t < 0.02 ? t / 0.02 : exp(-(t - 0.02) / 0.03);
      b[i] = _noise() * e * 0.45;
    }
    _highpass(b, 5000);
    return b;
  }

  Float32List cowbell() {
    final b = _buf(0.4);
    for (var i = 0; i < b.length; i++) {
      final t = i / rate;
      final sq1 = sin(2 * pi * 540 * t) >= 0 ? 1.0 : -1.0;
      final sq2 = sin(2 * pi * 800 * t) >= 0 ? 1.0 : -1.0;
      b[i] = (sq1 + sq2) * 0.25 * _env(i, 0.09);
    }
    _highpass(b, 500);
    _lowpass(b, 5000);
    return b;
  }

  /// A pitch that bends up then down, like a squeezed talking drum.
  Float32List talkingDrum() {
    final b = _buf(0.5);
    var phase = 0.0;
    for (var i = 0; i < b.length; i++) {
      final t = i / rate;
      final f = 150 + 90 * sin(pi * min(t / 0.35, 1.0));
      phase += 2 * pi * f / rate;
      b[i] = sin(phase) * _env(i, 0.18) * 0.8 + _noise() * _env(i, 0.005) * 0.2;
    }
    return b;
  }

  Float32List conga() {
    final b = _buf(0.4);
    final ph = [0.0];
    for (var i = 0; i < b.length; i++) {
      b[i] = _sweepPhase(i, 420, 330, 0.015, ph) * _env(i, 0.09) * 0.75 + _noise() * _env(i, 0.003) * 0.3;
    }
    return b;
  }

  Float32List click(double freq, double level) {
    final b = _buf(0.05);
    for (var i = 0; i < b.length; i++) {
      final t = i / rate;
      b[i] = sin(2 * pi * freq * t) * _env(i, 0.012, attack: 0.0003) * level;
    }
    return b;
  }
}
