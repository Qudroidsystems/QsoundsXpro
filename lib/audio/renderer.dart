import 'dart:math';
import 'dart:typed_data';

import 'drum_voice.dart';
import 'pattern.dart';
import 'synth_kit.dart';

/// A rendered loop, ready to play: mono samples at [sampleRate].
///
/// The buffer is [countInSamples] of count-in followed by one loop of [loopSamples]. The player
/// plays the whole buffer once and then repeats from [countInSamples]: the loop restarts on the
/// exact sample, with no gap, because the timing was worked out here and not by a clock.
class RenderedLoop {
  RenderedLoop({
    required this.samples,
    required this.sampleRate,
    required this.countInSamples,
    required this.loopSamples,
    required this.totalSteps,
    required this.stepsPerBeat,
    required this.bpm,
  });

  final Float32List samples;
  final int sampleRate;
  final int countInSamples;
  final int loopSamples;
  final int totalSteps;
  final int stepsPerBeat;
  final double bpm;

  double get samplesPerStep => loopSamples / totalSteps;
  Duration get loopStart => Duration(microseconds: (countInSamples * 1e6 / sampleRate).round());
  Duration get loopLength => Duration(microseconds: (loopSamples * 1e6 / sampleRate).round());

  /// Where in the loop (step, counted from 0) a playback position falls; null during the count-in.
  int? stepAt(Duration position) {
    final s = position.inMicroseconds * sampleRate / 1e6;
    if (s < countInSamples) return null;
    final inLoop = (s - countInSamples) % loopSamples;
    return (inLoop / samplesPerStep).floor().clamp(0, totalSteps - 1);
  }

  /// Count-in beat (1-based) at a position, or null after the count-in.
  int? countInBeatAt(Duration position) {
    final s = position.inMicroseconds * sampleRate / 1e6;
    if (s >= countInSamples) return null;
    return (s / (samplesPerStep * stepsPerBeat)).floor() + 1;
  }
}

/// What to put on top of the pattern while rendering.
class RenderOptions {
  const RenderOptions({
    this.countInBars = 0,
    this.click = false,
    this.clickSubdivision = 1,
    this.clickVolume = 0.8,
    this.mutedBars = const {},
    this.volumes = const {},
    this.muted = const {},
    this.humanize = 0,
    this.masterGain = 0.9,
    this.seed = 1,
  });

  RenderOptions copyWith({int? countInBars, bool? click, Set<int>? mutedBars, Set<DrumVoice>? muted, double? humanize, int? seed, double? masterGain}) =>
      RenderOptions(
        countInBars: countInBars ?? this.countInBars,
        click: click ?? this.click,
        clickSubdivision: clickSubdivision,
        clickVolume: clickVolume,
        mutedBars: mutedBars ?? this.mutedBars,
        volumes: volumes,
        muted: muted ?? this.muted,
        humanize: humanize ?? this.humanize,
        masterGain: masterGain ?? this.masterGain,
        seed: seed ?? this.seed,
      );

  /// Bars of click before the loop starts (played once).
  final int countInBars;

  /// A click on every beat of the loop (beat 1 accented).
  final bool click;

  /// Clicks per beat: 1 = beats, 2 = 8ths, 3 = triplets, 4 = 16ths.
  final int clickSubdivision;
  final double clickVolume;

  /// Bars (from 0) where nothing plays: gap training. The player keeps time alone.
  final Set<int> mutedBars;

  /// Per-voice level 0–1 (default 1) and voices switched off.
  final Map<DrumVoice, double> volumes;
  final Set<DrumVoice> muted;

  /// 0–1: random timing (up to ±12 ms) and velocity changes, so the groove sounds played, not programmed.
  final double humanize;
  final double masterGain;
  final int seed;
}

/// Turns a pattern into samples, placing every hit on its exact sample.
class PatternRenderer {
  PatternRenderer._();

  static RenderedLoop render(DrumPattern p, DrumKit kit, [RenderOptions o = const RenderOptions()]) {
    final rate = kit.sampleRate;
    final samplesPerStep = rate * p.secondsPerStep;
    final loopSamples = (samplesPerStep * p.totalSteps).round();
    final stepsPerBeat = p.stepsPerBeat;
    final countInSteps = o.countInBars * p.stepsPerBar;
    final countInSamples = (samplesPerStep * countInSteps).round();

    final out = Float32List(countInSamples + loopSamples);
    final rand = Random(o.seed);

    // Count-in: clicks on the beats.
    for (var s = 0; s < countInSteps; s += stepsPerBeat) {
      final accent = s % p.stepsPerBar == 0;
      _mix(out, kit, accent ? DrumVoice.clickAccent : DrumVoice.click, (s * samplesPerStep).round(), o.clickVolume, wrapFrom: null, loopStart: 0);
    }

    // The loop: hits wrap past the end back to the loop start, so the tail of a crash on the last
    // step rings into the first step on the repeat, exactly as when played.
    void place(DrumVoice v, int step, double level, {double timing = 0, double offset = 0, double ratio = 1}) {
      final bar = step ~/ p.stepsPerBar;
      if (o.mutedBars.contains(bar)) return;
      var at = step * samplesPerStep + offset;
      final inBeat = step % stepsPerBeat;
      if (p.swing > 0 && stepsPerBeat.isEven && inBeat.isOdd) at += p.swing.clamp(0.0, 0.75) * samplesPerStep;
      at += timing * rate;
      final pos = countInSamples + (at.round() % loopSamples + loopSamples) % loopSamples;
      _mix(out, kit, v, pos, level, wrapFrom: countInSamples + loopSamples, loopStart: countInSamples, ratio: ratio);
    }

    // Chance uses its own dice, seeded per repeat of the loop, so each pass can differ.
    final dice = Random(o.seed * 7919 + 13);
    p.tracks.forEach((v, hits) {
      if (o.muted.contains(v)) return;
      final vol = (o.volumes[v] ?? 1.0) * kit.gain(v) * p.volumeOf(v);
      if (vol <= 0) return;
      final steps = hits.keys.toList()..sort();
      for (final step in steps) {
        final vel = hits[step]!;
        if (step < 0 || step >= p.totalSteps) continue;
        final chance = p.chanceAt(v, step);
        if (chance < 100 && dice.nextInt(100) >= chance) continue;
        var v01 = vel / 127.0;
        var timing = 0.0;
        if (o.humanize > 0) {
          timing = (rand.nextDouble() * 2 - 1) * 0.012 * o.humanize;
          v01 = (v01 * (1 + (rand.nextDouble() * 2 - 1) * 0.15 * o.humanize)).clamp(0.05, 1.0);
        }
        final semis = p.pitchAt(v, step);
        final ratio = semis == 0 ? 1.0 : pow(2, semis / 12).toDouble();
        final reps = p.repeatAt(v, step).clamp(1, 4);
        // Velocity curve: ghost notes clearly softer, accents clearly louder.
        final level = vol * pow(v01, 1.6).toDouble();
        for (var k = 0; k < reps; k++) {
          // Repeats split the step evenly (a roll); each one a little softer.
          place(v, step, k == 0 ? level : level * (0.78 - 0.06 * k), timing: timing, offset: k * samplesPerStep / reps, ratio: ratio);
        }
      }
    });

    if (o.click) {
      final every = max(1, stepsPerBeat ~/ o.clickSubdivision.clamp(1, stepsPerBeat));
      for (var s = 0; s < p.totalSteps; s += every) {
        final onBeat = s % stepsPerBeat == 0;
        final accent = s % p.stepsPerBar == 0;
        final level = o.clickVolume * (onBeat ? 1.0 : 0.55);
        final bar = s ~/ p.stepsPerBar;
        if (o.mutedBars.contains(bar)) continue;
        final pos = countInSamples + (s * samplesPerStep).round();
        _mix(out, kit, accent ? DrumVoice.clickAccent : DrumVoice.click, pos, level,
            wrapFrom: countInSamples + loopSamples, loopStart: countInSamples);
      }
    }

    _limit(out, o.masterGain);

    return RenderedLoop(
      samples: out,
      sampleRate: rate,
      countInSamples: countInSamples,
      loopSamples: loopSamples,
      totalSteps: p.totalSteps,
      stepsPerBeat: stepsPerBeat,
      bpm: p.bpm,
    );
  }

  /// Adds a voice at [pos]. Samples past [wrapFrom] go back to [loopStart] (the loop wraps);
  /// with no [wrapFrom] (the count-in) they carry on into the loop, as a real count-in does.
  ///
  /// [ratio] above 1 plays the sample higher (and shorter), below 1 lower: pitch by resampling.
  static void _mix(Float32List out, DrumKit kit, DrumVoice v, int pos, double level,
      {required int? wrapFrom, required int loopStart, double ratio = 1}) {
    final src = kit.sample(v);
    if (src == null || level <= 0) return;
    final s = ratio == 1 ? src : _resample(src, ratio);
    final loopLen = wrapFrom == null ? 0 : wrapFrom - loopStart;
    for (var i = 0; i < s.length; i++) {
      var at = pos + i;
      if (wrapFrom != null && at >= wrapFrom) {
        if (loopLen <= 0) return;
        at = loopStart + (at - loopStart) % loopLen;
        // A tail longer than the loop itself (a crash over a 1-beat loop) fades instead of piling up.
        if (i > loopLen) return;
      }
      if (at >= out.length) return;
      out[at] += s[i] * level;
    }
  }

  static final Map<(Float32List, double), Float32List> _pitched = {};

  /// The sample played [ratio] times faster (linear interpolation). Cached per sample and ratio.
  static Float32List _resample(Float32List src, double ratio) {
    if (_pitched.length > 200 && !_pitched.containsKey((src, ratio))) _pitched.clear();
    return _pitched.putIfAbsent((src, ratio), () {
      final n = (src.length / ratio).floor();
      final out = Float32List(n);
      for (var i = 0; i < n; i++) {
        final x = i * ratio;
        final a = x.floor();
        final f = x - a;
        final b = a + 1 < src.length ? src[a + 1] : 0.0;
        out[i] = src[a] * (1 - f) + b * f;
      }
      return out;
    });
  }

  /// Soft limiter: loud hits that add up never clip harshly.
  static void _limit(Float32List b, double gain) {
    for (var i = 0; i < b.length; i++) {
      final x = b[i] * gain;
      b[i] = x.abs() < 0.6 ? x : (x.sign * (0.6 + 0.4 * _tanh((x.abs() - 0.6) / 0.4))).toDouble();
    }
  }

  static double _tanh(double x) {
    if (x > 10) return 1;
    final e = exp(2 * x);
    return (e - 1) / (e + 1);
  }
}
