import 'dart:math';
import 'dart:typed_data';

import '../keys/keys_fx.dart';
import 'ms_model.dart';

/// The Record Studio's sound: a track's clips laid out and put through its effects, the click,
/// and the stereo mixdown. Pure Dart, so it runs the same on every platform (and in an isolate).
class MsDsp {
  MsDsp._();

  static const rate = MsProject.rate;

  // ------------------------------------------------------------------ tracks

  /// Job for `compute`: (clips as JSON, audio of their takes, effects as JSON, length) →
  /// the track's mono audio from 0, effects applied, with the effects' tail after [length].
  static Float32List renderTrackJob((List<Map<String, dynamic>>, Map<String, Float32List>, Map<String, dynamic>, int) job) {
    final (clipsJson, audio, fxJson, length) = job;
    final clips = [for (final j in clipsJson) MsClip.fromJson(j)];
    final dry = layClips(clips, audio, length);
    return applyFx(dry, KeysFx.fromJson(fxJson));
  }

  /// The clips' audio placed on a silent buffer of [length], with gain and fades.
  static Float32List layClips(List<MsClip> clips, Map<String, Float32List> audio, int length) {
    final out = Float32List(max(0, length));
    for (final c in clips) {
      final src = audio[c.takeId];
      if (src == null) continue;
      final fi = max(1, c.fadeIn), fo = max(1, c.fadeOut);
      for (var i = 0; i < c.length; i++) {
        final at = c.start + i, from = c.offset + i;
        if (at < 0 || from < 0) continue;
        if (at >= out.length || from >= src.length) break;
        var g = c.gain;
        if (c.fadeIn > 0 && i < c.fadeIn) g *= i / fi;
        final left = c.length - i;
        if (c.fadeOut > 0 && left < c.fadeOut) g *= left / fo;
        out[at] += src[from] * g;
      }
    }
    return out;
  }

  /// [dry] through the effects of [f] (filter, LFO, drive, bit crusher, EQ, chorus, delay, reverb),
  /// lengthened by the delay or reverb's tail.
  static Float32List applyFx(Float32List dry, KeysFx f) {
    if (f.isEmpty || dry.isEmpty) return dry;
    final tail = (f.tailSeconds * rate).round();
    final x = Float32List(dry.length + tail)..setRange(0, dry.length, dry);

    // Filter (with the LFO sweeping it) and tremolo.
    final sweep = f.lfoOn && f.lfoTarget == LfoTarget.cutoff;
    final trem = f.lfoOn && f.lfoTarget != LfoTarget.cutoff; // pan has no meaning on one channel: a tremolo
    if (f.filterOn || sweep) {
      final type = f.filterOn ? f.filterType : 0;
      final q = f.filterOn ? f.resonance.clamp(0.5, 12.0) : 0.7;
      final base = f.filterOn ? f.cutoff.clamp(20.0, 16000.0) : 6000.0;
      final bq = _Biquad();
      for (var i = 0; i < x.length; i++) {
        if (i % 32 == 0) {
          var fc = base;
          if (sweep) fc = base * pow(2, sin(2 * pi * f.lfoRate * i / rate) * f.lfoDepth * 2);
          bq.set(type, fc.clamp(20.0, 18000.0).toDouble(), q);
        }
        x[i] = bq.run(x[i]);
      }
    }
    if (trem) {
      for (var i = 0; i < x.length; i++) {
        x[i] *= 1 - f.lfoDepth * 0.5 * (1 + sin(2 * pi * f.lfoRate * i / rate));
      }
    }
    if (f.driveOn) {
      final k = 1 + f.drive * 12;
      final norm = 1 / _tanh(k);
      for (var i = 0; i < x.length; i++) {
        x[i] = _tanh(x[i] * k) * norm;
      }
    }
    if (f.crushOn) {
      final hold = max(1, (rate / f.crushRate).round());
      final steps = pow(2, f.crushBits - 1).toDouble();
      var held = 0.0;
      for (var i = 0; i < x.length; i++) {
        if (i % hold == 0) held = (x[i] * steps).round() / steps;
        x[i] = held;
      }
    }
    if (f.eqOn) {
      final lo = _Biquad()..shelf(low: true, fc: 350, gain: f.eqLow);
      final mid = _Biquad()..peak(fc: 1000, gain: f.eqMid, q: 0.7);
      final hi = _Biquad()..shelf(low: false, fc: 3000, gain: f.eqHigh);
      for (var i = 0; i < x.length; i++) {
        x[i] = hi.run(mid.run(lo.run(x[i])));
      }
    }
    if (f.chorusOn) {
      final n = (0.04 * rate).round();
      final buf = Float32List(n);
      for (var i = 0; i < x.length; i++) {
        buf[i % n] = x[i];
        final d = (0.015 + 0.005 * sin(2 * pi * f.chorusRate * i / rate)) * rate;
        final p = i - d;
        if (p < 0) continue;
        final a = p.floor(), fr = p - a;
        final wet = buf[a % n] * (1 - fr) + buf[(a + 1) % n] * fr;
        x[i] = x[i] * (1 - f.chorusMix * 0.5) + wet * f.chorusMix * 0.5;
      }
    }
    if (f.delayOn) {
      final d = max(1, (f.delayTime * rate).round());
      final buf = Float32List(d);
      final fb = f.delayFeedback.clamp(0.0, 0.9);
      for (var i = 0; i < x.length; i++) {
        final echo = buf[i % d];
        buf[i % d] = x[i] + echo * fb;
        x[i] += echo * f.delayMix;
      }
    }
    if (f.reverbOn) {
      final r = _Reverb(f.reverbSize, f.reverbDamp);
      for (var i = 0; i < x.length; i++) {
        x[i] = x[i] * (1 - f.reverbMix * 0.5) + r.run(x[i]) * f.reverbMix;
      }
    }
    return x;
  }

  static double _tanh(double v) {
    if (v > 9) return 1;
    if (v < -9) return -1;
    final e = exp(2 * v);
    return (e - 1) / (e + 1);
  }

  // ------------------------------------------------------------------ click

  /// The click from timeline sample [from] for [length] samples, with [countInBars] bars of
  /// count-in before it. Accents on the first beat of each bar.
  static Float32List click({required double bpm, required int beatsPerBar, required int from, required int length, int countInBars = 0, double volume = 0.7, bool clickOn = true}) {
    final spb = rate * 60 / bpm;
    final countIn = (spb * beatsPerBar * countInBars).round();
    final out = Float32List(countIn + max(0, length));
    final hi = _blip(1760, volume), lo = _blip(1320, volume * 0.8);
    void put(Float32List b, int at) {
      for (var i = 0; i < b.length && at + i < out.length; i++) {
        if (at + i >= 0) out[at + i] += b[i];
      }
    }

    for (var k = 0; k < countInBars * beatsPerBar; k++) {
      put(k % beatsPerBar == 0 ? hi : lo, (k * spb).round());
    }
    if (clickOn) {
      var beat = (from / spb).ceil();
      while (true) {
        final at = (beat * spb).round() - from + countIn;
        if (at >= out.length) break;
        put(beat % beatsPerBar == 0 ? hi : lo, at);
        beat++;
      }
    }
    return out;
  }

  static Float32List _blip(double hz, double vol) {
    final n = (0.035 * rate).round();
    final b = Float32List(n);
    for (var i = 0; i < n; i++) {
      b[i] = sin(2 * pi * hz * i / rate) * exp(-i / (0.006 * rate)) * vol;
    }
    return b;
  }

  // ------------------------------------------------------------------ measuring the delay

  /// A short rising tone, easy to find again in a recording.
  static Float32List ping() {
    final n = (0.02 * rate).round();
    return Float32List.fromList([
      for (var i = 0; i < n; i++) sin(2 * pi * (1000 * i / rate + 2500 * i * i / (n * rate))) * sin(pi * i / n) * 0.6,
    ]);
  }

  /// Job for `compute`: (recording, where each [ping] would be without any delay) → the delay in
  /// samples, or null when the pings weren't clearly heard.
  static int? findDelayJob((Float32List, List<int>) job) {
    final (rec, at) = job;
    final tone = ping();
    const back = rate ~/ 50, ahead = rate * 2 ~/ 5;
    final found = <int>[];
    for (final t in at) {
      var best = 0.0, where = 0;
      for (var d = -back; d < ahead; d++) {
        final s = t + d;
        if (s < 0 || s + tone.length > rec.length) continue;
        var dot = 0.0, e = 1e-6;
        for (var i = 0; i < tone.length; i += 2) {
          final v = rec[s + i];
          dot += v * tone[i];
          e += v * v;
        }
        final score = dot.abs() / sqrt(e);
        if (score > best) {
          best = score;
          where = d;
        }
      }
      var norm = 0.0;
      for (var i = 0; i < tone.length; i += 2) {
        norm += tone[i] * tone[i];
      }
      if (best / sqrt(norm) > 0.35) found.add(where);
    }
    if (found.length < 3) return null;
    found.sort();
    final mid = found[found.length ~/ 2];
    final agree = found.where((d) => (d - mid).abs() < rate ~/ 500).length;
    return agree * 2 > at.length ? mid : null;
  }

  // ------------------------------------------------------------------ mixdown

  /// Job for `compute`: (tracks' processed audio, their volume, pan, master) → interleaved
  /// stereo, gently limited.
  static Float32List mixJob((List<Float32List>, List<double>, List<double>, double) job) {
    final (tracks, vols, pans, master) = job;
    var n = 0;
    for (final t in tracks) {
      n = max(n, t.length);
    }
    final out = Float32List(n * 2);
    for (var k = 0; k < tracks.length; k++) {
      final a = (pans[k].clamp(-1.0, 1.0) + 1) * pi / 4;
      final l = cos(a) * vols[k] * master * sqrt2, r = sin(a) * vols[k] * master * sqrt2;
      final t = tracks[k];
      for (var i = 0; i < t.length; i++) {
        out[i * 2] += t[i] * l;
        out[i * 2 + 1] += t[i] * r;
      }
    }
    for (var i = 0; i < out.length; i++) {
      final v = out[i];
      if (v.abs() > 0.9) out[i] = v.sign * (0.9 + 0.1 * _tanh((v.abs() - 0.9) * 10));
    }
    return out;
  }

  /// Interleaved stereo (−1…1) as a 16-bit WAV.
  static Uint8List wavStereo(Float32List lr) {
    final frames = lr.length ~/ 2;
    final dataBytes = frames * 4;
    final b = ByteData(44 + dataBytes);
    void str(int at, String s) {
      for (var i = 0; i < s.length; i++) {
        b.setUint8(at + i, s.codeUnitAt(i));
      }
    }

    str(0, 'RIFF');
    b.setUint32(4, 36 + dataBytes, Endian.little);
    str(8, 'WAVE');
    str(12, 'fmt ');
    b.setUint32(16, 16, Endian.little);
    b.setUint16(20, 1, Endian.little);
    b.setUint16(22, 2, Endian.little);
    b.setUint32(24, rate, Endian.little);
    b.setUint32(28, rate * 4, Endian.little);
    b.setUint16(32, 4, Endian.little);
    b.setUint16(34, 16, Endian.little);
    str(36, 'data');
    b.setUint32(40, dataBytes, Endian.little);
    for (var i = 0; i < frames * 2; i++) {
      b.setInt16(44 + i * 2, (lr[i].clamp(-1.0, 1.0) * 32767).round(), Endian.little);
    }
    return b.buffer.asUint8List();
  }

  /// Peak outline of [s]: the loudest sample of every [per] samples.
  static Float32List peaks(Float32List s, {int per = 256}) {
    final out = Float32List((s.length / per).ceil());
    for (var k = 0; k < out.length; k++) {
      var m = 0.0;
      final e = min(s.length, (k + 1) * per);
      for (var i = k * per; i < e; i++) {
        final v = s[i].abs();
        if (v > m) m = v;
      }
      out[k] = m;
    }
    return out;
  }
}

/// A biquad filter (RBJ cookbook).
class _Biquad {
  double b0 = 1, b1 = 0, b2 = 0, a1 = 0, a2 = 0;
  double x1 = 0, x2 = 0, y1 = 0, y2 = 0;

  static const _rate = MsProject.rate;

  /// 0 low-pass, 1 high-pass, 2 band-pass.
  void set(int type, double fc, double q) {
    final w = 2 * pi * fc / _rate, c = cos(w), al = sin(w) / (2 * q);
    final a0 = 1 + al;
    switch (type) {
      case 1:
        b0 = (1 + c) / 2;
        b1 = -(1 + c);
        b2 = (1 + c) / 2;
      case 2:
        b0 = al;
        b1 = 0;
        b2 = -al;
      default:
        b0 = (1 - c) / 2;
        b1 = 1 - c;
        b2 = (1 - c) / 2;
    }
    a1 = -2 * c;
    a2 = 1 - al;
    b0 /= a0;
    b1 /= a0;
    b2 /= a0;
    a1 /= a0;
    a2 /= a0;
  }

  /// [gain] is linear (0…2); 0 is taken as −24 dB.
  void shelf({required bool low, required double fc, required double gain}) {
    final a = sqrt(max(0.063, gain));
    final w = 2 * pi * fc / _rate, c = cos(w), s = sin(w);
    final al = s / 2 * sqrt2;
    final sa = 2 * sqrt(a) * al;
    double n0, n1, n2, d0, d1, d2;
    if (low) {
      n0 = a * ((a + 1) - (a - 1) * c + sa);
      n1 = 2 * a * ((a - 1) - (a + 1) * c);
      n2 = a * ((a + 1) - (a - 1) * c - sa);
      d0 = (a + 1) + (a - 1) * c + sa;
      d1 = -2 * ((a - 1) + (a + 1) * c);
      d2 = (a + 1) + (a - 1) * c - sa;
    } else {
      n0 = a * ((a + 1) + (a - 1) * c + sa);
      n1 = -2 * a * ((a - 1) + (a + 1) * c);
      n2 = a * ((a + 1) + (a - 1) * c - sa);
      d0 = (a + 1) - (a - 1) * c + sa;
      d1 = 2 * ((a - 1) - (a + 1) * c);
      d2 = (a + 1) - (a - 1) * c - sa;
    }
    b0 = n0 / d0;
    b1 = n1 / d0;
    b2 = n2 / d0;
    a1 = d1 / d0;
    a2 = d2 / d0;
  }

  void peak({required double fc, required double gain, required double q}) {
    final a = sqrt(max(0.063, gain));
    final w = 2 * pi * fc / _rate, c = cos(w), al = sin(w) / (2 * q);
    final d0 = 1 + al / a;
    b0 = (1 + al * a) / d0;
    b1 = -2 * c / d0;
    b2 = (1 - al * a) / d0;
    a1 = -2 * c / d0;
    a2 = (1 - al / a) / d0;
  }

  double run(double x) {
    final y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2;
    x2 = x1;
    x1 = x;
    y2 = y1;
    y1 = y;
    return y;
  }
}

/// A small mono Freeverb: eight damped combs into four all-passes.
class _Reverb {
  _Reverb(double size, double damp)
      : _fb = 0.7 + size.clamp(0.0, 1.0) * 0.28,
        _damp = damp.clamp(0.0, 1.0) * 0.4 {
    for (final n in const [1116, 1188, 1277, 1356, 1422, 1491, 1557, 1617]) {
      _combs.add(Float32List(n));
    }
    for (final n in const [556, 441, 341, 225]) {
      _alls.add(Float32List(n));
    }
    _cs = List.filled(_combs.length, 0.0);
    _ci = List.filled(_combs.length, 0);
    _ai = List.filled(_alls.length, 0);
  }

  final double _fb, _damp;
  final _combs = <Float32List>[];
  final _alls = <Float32List>[];
  late List<double> _cs;
  late List<int> _ci, _ai;

  double run(double x) {
    final inp = x * 0.015;
    var out = 0.0;
    for (var k = 0; k < _combs.length; k++) {
      final b = _combs[k];
      final y = b[_ci[k]];
      _cs[k] = y * (1 - _damp) + _cs[k] * _damp;
      b[_ci[k]] = inp + _cs[k] * _fb;
      _ci[k] = (_ci[k] + 1) % b.length;
      out += y;
    }
    for (var k = 0; k < _alls.length; k++) {
      final b = _alls[k];
      final bo = b[_ai[k]];
      b[_ai[k]] = out + bo * 0.5;
      out = bo - out;
      _ai[k] = (_ai[k] + 1) % b.length;
    }
    return out * 3;
  }
}
