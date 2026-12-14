import 'dart:math';
import 'dart:typed_data';

import 'audio_edit.dart';

/// Flex Time: moving the hits of a recording in time without changing its pitch.
///
/// Two ways, like a desktop audio workstation:
/// * Slicing (drums and percussion): the audio is cut at each hit and the pieces are moved.
///   Each hit keeps its exact sound; gaps left behind are silent, overlaps are cut with a fade.
/// * Smooth (anything that sustains): the audio is stretched by overlapping short windows that
///   are lined up so the waveform stays continuous (WSOLA).
///
/// All functions are pure, so they can run on another isolate with `compute`.
class Flex {
  Flex._();

  /// Pulls each hit toward the nearest line of a [bpm] grid with [perBeat] lines a beat.
  /// [strength] 1 = exactly on the grid, 0.5 = halfway. The grid starts at [origin] (a sample
  /// position; by default the first hit). Hits further than [range] of a grid step from a line
  /// are left alone (0.5 = every hit moves).
  static Float32List quantize(
    Float32List s,
    int rate, {
    required double bpm,
    int perBeat = 4,
    double strength = 1,
    int? origin,
    double range = 0.5,
    double sensitivity = 0.5,
  }) {
    final on = AudioEdit.onsets(s, rate, sensitivity: sensitivity);
    if (on.isEmpty) return Float32List.fromList(s);
    final grid = rate * 60 / bpm / perBeat;
    final o0 = origin ?? on.first;
    final targets = <int>[];
    for (final o in on) {
      final k = ((o - o0) / grid).round();
      final line = o0 + k * grid;
      final off = line - o;
      targets.add(off.abs() <= grid * range ? (o + off * strength).round() : o);
    }
    return _assemble(s, on, targets, rate);
  }

  /// Changes the tempo by moving the hits (drums): [ratio] = new tempo ÷ old tempo.
  static Float32List retimeSlices(Float32List s, int rate, double ratio, {double sensitivity = 0.5}) {
    final on = AudioEdit.onsets(s, rate, sensitivity: sensitivity);
    if (on.isEmpty) return stretch(s, 1 / ratio);
    final first = on.first;
    final targets = [for (final o in on) (first + (o - first) / ratio).round()];
    return _assemble(s, on, targets, rate, tailScale: 1 / ratio);
  }

  /// Places slice i (from onset i to onset i+1) at targets[i].
  static Float32List _assemble(Float32List s, List<int> on, List<int> targets, int rate, {double tailScale = 1}) {
    final fade = (rate * 0.004).round(); // 4 ms
    final minGap = (rate * 0.005).round();
    // Keep the order: a hit can never move past the one before it.
    final t = List<int>.of(targets);
    for (var i = 1; i < t.length; i++) {
      if (t[i] < t[i - 1] + minGap) t[i] = t[i - 1] + minGap;
    }
    final shift0 = t.first - on.first;
    final lastLen = s.length - on.last;
    final outLen = max(1, t.last + (lastLen * max(1.0, tailScale)).round());
    final out = Float32List(outLen);

    // Before the first hit: moves with it.
    for (var i = 0; i < on.first && i + shift0 < outLen; i++) {
      final j = i + shift0;
      if (j >= 0) out[j] = s[i];
    }
    for (var k = 0; k < on.length; k++) {
      final a = on[k];
      final b = k + 1 < on.length ? on[k + 1] : s.length;
      final dest = t[k];
      // Room until the next slice starts in the output.
      final room = k + 1 < on.length ? t[k + 1] - dest : outLen - dest;
      final len = min(b - a, room);
      for (var i = 0; i < len && dest + i < outLen; i++) {
        var x = s[a + i];
        // Cut short: fade out the last few ms so it never clicks.
        if (len < b - a && i > len - fade) x *= (len - i) / fade;
        out[dest + i] = x;
      }
    }
    return out;
  }

  /// Stretches audio to [factor] × its length without changing the pitch (WSOLA).
  /// factor 1.25 = 25 % longer (slower); 0.8 = faster.
  static Float32List stretch(Float32List x, double factor) {
    if ((factor - 1).abs() < 1e-4 || x.length < 4096) return Float32List.fromList(x);
    const win = 1024, hop = win ~/ 2, search = 384, corrLen = 512;
    final n = x.length;
    final outLen = (n * factor).round();
    final out = Float32List(outLen + win);
    final norm = Float32List(outLen + win);
    final w = Float32List(win);
    for (var i = 0; i < win; i++) {
      w[i] = 0.5 - 0.5 * cos(2 * pi * i / (win - 1));
    }
    var prev = 0;
    for (var outPos = 0; outPos < outLen; outPos += hop) {
      final ideal = (outPos / factor).round();
      var best = ideal;
      if (outPos > 0) {
        final natural = prev + hop;
        var bestC = double.negativeInfinity;
        final lo = max(0, ideal - search), hi = min(n - win, ideal + search);
        for (var c = lo; c <= hi; c += 2) {
          var sum = 0.0;
          for (var i = 0; i < corrLen && natural + i < n && c + i < n; i += 4) {
            sum += x[natural + i] * x[c + i];
          }
          if (sum > bestC) {
            bestC = sum;
            best = c;
          }
        }
      }
      best = best.clamp(0, max(0, n - win));
      for (var i = 0; i < win && best + i < n; i++) {
        out[outPos + i] += x[best + i] * w[i];
        norm[outPos + i] += w[i];
      }
      prev = best;
    }
    final res = Float32List(outLen);
    for (var i = 0; i < outLen; i++) {
      res[i] = norm[i] > 1e-3 ? out[i] / norm[i] : out[i];
    }
    return res;
  }

  /// Arguments packed for `compute` (one record per job).
  static Float32List quantizeJob((Float32List, int, double, int, double) a) =>
      quantize(a.$1, a.$2, bpm: a.$3, perBeat: a.$4, strength: a.$5);

  static Float32List retimeJob((Float32List, int, double, bool) a) =>
      a.$4 ? retimeSlices(a.$1, a.$2, a.$3) : stretch(a.$1, 1 / a.$3);
}
