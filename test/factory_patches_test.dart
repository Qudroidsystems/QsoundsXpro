import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:qsounds_xpro/audio/keys/factory_live.dart';
import 'package:qsounds_xpro/audio/keys/live_synth.dart';
import 'package:qsounds_xpro/audio/keys/synth_patch.dart';

/// Plays the live engine's factory patches without the sound card: each one sounds, about as
/// loud as the others, in tune, and stops after its keys are let go.
void main() {
  double db(double x) => 20 * log(max(x, 1e-9)) / ln10;

  /// Level of the stereo samples between two times.
  double level(List<double> b, double from, double to) {
    final a = (from * 48000).round() * 2, z = (to * 48000).round() * 2;
    var sum = 0.0;
    for (var i = a; i < z; i++) {
      sum += b[i] * b[i];
    }
    return db(sqrt(sum / (z - a)));
  }

  /// How strongly [hz] is in [x] (Goertzel).
  double power(List<double> x, double hz) {
    final c = 2 * cos(2 * pi * hz / 48000);
    var a = 0.0, b = 0.0;
    for (final v in x) {
      final t = v + c * a - b;
      b = a;
      a = t;
    }
    return a * a + b * b - c * a * b;
  }

  final patches = liveFactoryPatches();

  test('30 or so patches, ids and names their own, every macro 1 used', () {
    expect(patches.length, greaterThanOrEqualTo(30));
    final all = SynthPatch.factoryPatches;
    expect({for (final p in all) p.id}.length, all.length);
    expect({for (final p in all) p.name}.length, all.length);
    for (final p in patches) {
      expect(p.live.mods.any((m) => LiveMod.sources[m.source] == 'Macro 1' && m.used), isTrue, reason: p.name);
      expect(SynthPatch.fromJson(p.toJson()).toJson(), p.toJson(), reason: p.name);
    }
  });

  test('without the live engine the filter and effects have stand-ins', () {
    final pad = patches.firstWhere((p) => p.id == 'l_strings').live.asFx();
    expect((pad.filterOn, pad.filterType, pad.cutoff, pad.reverbOn, pad.delayOn), (true, 0, 2600.0, true, false));
    // A notch has no match there: its second filter, a low-pass, is used.
    expect(patches.firstWhere((p) => p.id == 'l_notch').live.asFx().cutoff, 3800);
    expect(patches.firstWhere((p) => p.id == 'l_organ').live.asFx().filterOn, isFalse);
  });

  test('level, pitch and release through the engine', () {
    for (final p in patches) {
      final note = p.category == 'Bass' ? 40 : 60;
      final b = LiveSynthInstrument.offline(p, [note], held: 2, tail: 4);
      expect(b.every((x) => x.isFinite), isTrue, reason: p.name);
      final loudest = [for (var t = 0.0; t < 1.75; t += 0.1) level(b, t, t + 0.25)].reduce(max);
      expect(loudest, inInclusiveRange(-27, -13), reason: '${p.name}: level');
      expect(level(b, 5.7, 6), lessThan(-30), reason: '${p.name}: still sounding after its release');

      final chord = LiveSynthInstrument.offline(p, p.live.mono ? [note] : [48, 60, 64, 67, 72], held: 1.5, velocity: 127);
      expect(chord.fold<double>(0, (m, x) => max(m, x.abs())), lessThan(1.5), reason: '${p.name}: a hard chord peaks');

      // In tune: the note and its octaves are stronger than any other semitone (not for effects).
      if (p.category == 'Effects') continue;
      // A quarter second, so a detuned or vibrating partial still falls within a step of 20 cents.
      final x = [for (var i = 9600; i < 21600; i++) (b[i * 2] + b[i * 2 + 1]) * (0.5 - 0.5 * cos(2 * pi * (i - 9600) / 12000))];
      final classes = List.filled(12, 0.0);
      for (var cents = -2400; cents <= 2400; cents += 20) {
        final hz = 440 * pow(2, (note - 69) / 12 + cents / 1200).toDouble();
        if (hz > 30) classes[(cents / 100).round() % 12] += power(x, hz);
      }
      expect(classes.indexOf(classes.reduce(max)), 0, reason: '${p.name}: pitch');
    }
  }, skip: QsSynthLib.instance == null || !Platform.isMacOS ? 'native/qssynth is not built here' : false, timeout: const Timeout(Duration(minutes: 5)));
}
