import 'dart:math';
import 'dart:typed_data';

/// Editing and analysis of a mono recording (-1…1 samples): the tools behind the recorder.
/// Everything returns a new buffer, so undo is just keeping the old one.
class AudioEdit {
  AudioEdit._();

  static Float32List slice(Float32List s, int a, int b) => Float32List.fromList(s.sublist(a.clamp(0, s.length), b.clamp(0, s.length)));

  static Float32List delete(Float32List s, int a, int b) {
    a = a.clamp(0, s.length);
    b = b.clamp(a, s.length);
    final out = Float32List(s.length - (b - a));
    out.setRange(0, a, s);
    out.setRange(a, out.length, s, b);
    return out;
  }

  static Float32List insert(Float32List s, int at, Float32List clip) {
    at = at.clamp(0, s.length);
    final out = Float32List(s.length + clip.length);
    out.setRange(0, at, s);
    out.setRange(at, at + clip.length, clip);
    out.setRange(at + clip.length, out.length, s, at);
    return out;
  }

  /// Keeps only a..b.
  static Float32List trim(Float32List s, int a, int b) => slice(s, a, b);

  static Float32List silence(Float32List s, int a, int b) {
    final out = Float32List.fromList(s);
    for (var i = a.clamp(0, s.length); i < b.clamp(0, s.length); i++) {
      out[i] = 0;
    }
    return out;
  }

  static Float32List insertSilence(Float32List s, int at, int length) => insert(s, at, Float32List(length));

  static Float32List _map(Float32List s, int a, int b, double Function(int i, double x) f) {
    final out = Float32List.fromList(s);
    a = a.clamp(0, s.length);
    b = b.clamp(a, s.length);
    for (var i = a; i < b; i++) {
      out[i] = f(i, s[i]).clamp(-1.0, 1.0);
    }
    return out;
  }

  static Float32List fadeIn(Float32List s, int a, int b) => _map(s, a, b, (i, x) => x * ((i - a) / max(1, b - a)));

  static Float32List fadeOut(Float32List s, int a, int b) => _map(s, a, b, (i, x) => x * (1 - (i - a) / max(1, b - a)));

  static Float32List amplify(Float32List s, int a, int b, double db) {
    final g = pow(10, db / 20).toDouble();
    return _map(s, a, b, (i, x) => x * g);
  }

  static double peak(Float32List s, [int a = 0, int? b]) {
    var m = 0.0;
    for (var i = a; i < (b ?? s.length); i++) {
      final v = s[i].abs();
      if (v > m) m = v;
    }
    return m;
  }

  /// Raises (or lowers) the part so its loudest point is at [targetDb] (default -1 dB).
  static Float32List normalize(Float32List s, int a, int b, {double targetDb = -1}) {
    final p = peak(s, a, b);
    if (p <= 0) return s;
    final g = pow(10, targetDb / 20) / p;
    return _map(s, a, b, (i, x) => x * g);
  }

  static Float32List reverse(Float32List s, int a, int b) {
    final out = Float32List.fromList(s);
    for (var i = a, j = b - 1; i < b; i++, j--) {
      out[i] = s[j];
    }
    return out;
  }

  /// Noise gate: quiet parts (below [thresholdDb]) are turned down, with smooth opening and closing.
  static Float32List noiseGate(Float32List s, int a, int b, int rate, {double thresholdDb = -45, double reduceDb = -30}) {
    final thr = pow(10, thresholdDb / 20).toDouble();
    final floor = pow(10, reduceDb / 20).toDouble();
    final attack = exp(-1 / (0.002 * rate)), release = exp(-1 / (0.08 * rate));
    var env = 0.0, gain = 1.0;
    final out = Float32List.fromList(s);
    for (var i = a; i < b; i++) {
      final x = s[i].abs();
      env = x > env ? x + (env - x) * attack : x + (env - x) * release;
      final target = env >= thr ? 1.0 : floor;
      gain = target > gain ? target + (gain - target) * attack : target + (gain - target) * release;
      out[i] = s[i] * gain;
    }
    return out;
  }

  /// Plays the part faster or slower (pitch changes with it, like a tape).
  static Float32List changeSpeed(Float32List s, int a, int b, double ratio) {
    final part = slice(s, a, b);
    final n = (part.length / ratio).floor();
    final res = Float32List(n);
    for (var i = 0; i < n; i++) {
      final x = i * ratio;
      final k = x.floor();
      final f = x - k;
      final y = k + 1 < part.length ? part[k + 1] : 0.0;
      res[i] = part[k] * (1 - f) + y * f;
    }
    return insert(delete(s, a, b), a, res);
  }

  /// Removes silence from the start and the end (below [thresholdDb]), keeping a short margin.
  static (int, int) soundBounds(Float32List s, int rate, {double thresholdDb = -48}) {
    final thr = pow(10, thresholdDb / 20).toDouble();
    var a = 0, b = s.length;
    while (a < s.length && s[a].abs() < thr) {
      a++;
    }
    while (b > a && s[b - 1].abs() < thr) {
      b--;
    }
    final margin = (rate * 0.02).round();
    return ((a - margin).clamp(0, s.length), (b + margin).clamp(0, s.length));
  }

  // ------------------------------------------------------------------ analysis

  /// Where hits start (sample positions): a jump in loudness compared with just before.
  static List<int> onsets(Float32List s, int rate, {double sensitivity = 0.5}) {
    final hop = (rate * 0.005).round(); // 5 ms
    final frames = s.length ~/ hop;
    if (frames < 4) return const [];
    final env = Float64List(frames);
    for (var f = 0; f < frames; f++) {
      var e = 0.0;
      for (var i = f * hop; i < (f + 1) * hop; i++) {
        e += s[i] * s[i];
      }
      env[f] = 10 * log(e / hop + 1e-10) / ln10; // dB
    }
    // Rise compared with the quietest of the last 20 ms.
    final flux = Float64List(frames);
    for (var f = 4; f < frames; f++) {
      var lo = env[f - 1];
      for (var k = 2; k <= 4; k++) {
        lo = min(lo, env[f - k]);
      }
      flux[f] = max(0.0, env[f] - lo);
    }
    final loudEnough = _percentile(env, 0.9) - 30; // ignore the noise floor
    final thr = 6 + (1 - sensitivity) * 10; // dB of rise
    final minGap = (0.06 * rate / hop).round(); // 60 ms between hits
    final out = <int>[];
    var last = -minGap;
    for (var f = 1; f < frames - 1; f++) {
      if (flux[f] >= thr && flux[f] >= flux[f - 1] && flux[f] >= flux[f + 1] && env[f] > loudEnough && f - last >= minGap) {
        out.add(f * hop);
        last = f;
      }
    }
    return out;
  }

  static double _percentile(Float64List v, double p) {
    final c = Float64List.fromList(v)..sort();
    return c[(p * (c.length - 1)).round()];
  }

  /// The tempo the hits suggest (60–200 BPM), or null if there are too few.
  static double? estimateBpm(List<int> onsets, int rate) {
    if (onsets.length < 6) return null;
    // Score each candidate tempo by how many hits fall near its grid of 8th notes.
    double score(double bpm) {
      final step = 60 / bpm / 2 * rate;
      var s = 0.0;
      for (final o in onsets) {
        final phase = (o - onsets.first) / step;
        final d = (phase - phase.round()).abs();
        s += exp(-d * d * 40);
      }
      return s;
    }

    var best = 0.0, bestBpm = 0.0;
    for (var b = 60.0; b <= 200; b += 0.5) {
      final sc = score(b) - 0.002 * (b - 110).abs(); // gently prefer common tempos
      if (sc > best) {
        best = sc;
        bestBpm = b;
      }
    }
    return bestBpm;
  }

  /// Timing against a grid: each hit's distance (ms) from the nearest [perBeat] subdivision at [bpm],
  /// with the grid starting at [startSample].
  static TimingReport timing(List<int> onsets, int rate, double bpm, {int perBeat = 4, int startSample = 0}) {
    final step = 60 / bpm / perBeat * rate;
    final offsets = <double>[];
    final at = <int>[];
    for (final o in onsets) {
      if (o < startSample) continue;
      final phase = (o - startSample) / step;
      final nearest = phase.round();
      offsets.add((phase - nearest) * step / rate * 1000);
      at.add(o);
    }
    return TimingReport(bpm: bpm, perBeat: perBeat, onsets: at, offsetsMs: offsets);
  }

  /// Rough kind of each hit, from where its energy sits: low (kick), high (hi-hat) or middle (snare).
  static String hitKind(Float32List s, int at, int rate) {
    final n = min((rate * 0.04).round(), s.length - at);
    if (n <= 8) return 'snare';
    var low = 0.0, high = 0.0, all = 0.0, lp = 0.0, prev = 0.0, hp = 0.0;
    final aLow = 1 - exp(-2 * pi * 150 / rate);
    final rc = 1 / (2 * pi * 5000), dt = 1 / rate, aHigh = rc / (rc + dt);
    for (var i = 0; i < n; i++) {
      final x = s[at + i];
      lp += aLow * (x - lp);
      hp = aHigh * (hp + x - prev);
      prev = x;
      low += lp * lp;
      high += hp * hp;
      all += x * x;
    }
    if (all <= 0) return 'snare';
    if (low / all > 0.45) return 'kick';
    if (high / all > 0.35) return 'hihat';
    return 'snare';
  }
}

/// How well a performance sits on the grid.
class TimingReport {
  TimingReport({required this.bpm, required this.perBeat, required this.onsets, required this.offsetsMs});

  final double bpm;
  final int perBeat;
  final List<int> onsets;

  /// Each hit: negative = early (rushing), positive = late (dragging).
  final List<double> offsetsMs;

  int get hits => offsetsMs.length;

  double get meanMs => hits == 0 ? 0 : offsetsMs.reduce((a, b) => a + b) / hits;

  double get spreadMs {
    if (hits < 2) return 0;
    final m = meanMs;
    return sqrt(offsetsMs.map((x) => (x - m) * (x - m)).reduce((a, b) => a + b) / (hits - 1));
  }

  /// Share of hits within ±[ms] of the grid.
  double within(double ms) => hits == 0 ? 0 : offsetsMs.where((x) => x.abs() <= ms).length / hits;

  /// 0–100: mostly how many hits are tight, a little for steadiness.
  int get score => (100 * (0.75 * within(20) + 0.25 * (1 - (spreadMs / 40).clamp(0.0, 1.0)))).round();

  String get summary {
    if (hits == 0) return 'No hits found.';
    final lean = meanMs < -6 ? 'rushing (early by ${meanMs.abs().round()} ms on average)' : meanMs > 6 ? 'dragging (late by ${meanMs.round()} ms on average)' : 'centred on the beat';
    return '$hits hits, ${(within(20) * 100).round()}% within ±20 ms, $lean, spread ±${spreadMs.round()} ms.';
  }

  Map<String, dynamic> toJson() => {
        'bpm': bpm,
        'subdivision': perBeat,
        'hits': hits,
        'mean_ms': meanMs,
        'spread_ms': spreadMs,
        'within_10ms': within(10),
        'within_20ms': within(20),
        'within_40ms': within(40),
        'score': score,
        // A sample of offsets in order, so the coach can see where it drifts.
        'offsets_ms': [for (var i = 0; i < offsetsMs.length; i += max(1, offsetsMs.length ~/ 120)) offsetsMs[i].round()],
      };
}
