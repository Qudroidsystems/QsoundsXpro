import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:qsounds_xpro/audio/keys/synth_engine.dart';
import 'package:qsounds_xpro/audio/keys/synth_patch.dart';

double _peak(List<double> a) => a.fold(0.0, (m, x) => max(m, x.abs()));

void main() {
  test('patches survive saving and loading, effects included', () {
    for (final p in SynthPatch.factoryPatches) {
      final back = SynthPatch.fromJson(p.toJson());
      expect(back.toJson(), p.toJson(), reason: p.name);
    }
  });

  test('a copy is its own patch', () {
    final p = SynthPatch.factoryPatches.first;
    final c = p.copyWith(id: 'x', name: 'Mine');
    c.oscs[0].unison = 1;
    expect(p.oscs[0].unison, 7);
    expect(c.factory, isFalse);
    expect(c.sound, 'synth:x');
  });

  test('loading clamps and fills in', () {
    final p = SynthPatch.fromJson({'id': 'a', 'oscs': [{'wave': 'nope', 'unison': 40, 'octave': 9}], 'attack': -1, 'sustain': 3});
    expect(p.oscs.length, 3);
    expect(p.oscs[0].wave, SynthWave.saw);
    expect(p.oscs[0].unison, 7);
    expect(p.oscs[0].octave, 3);
    expect(p.attack, 0.001);
    expect(p.sustain, 1);
  });

  test('every factory patch renders clean notes on every key range', () {
    for (final p in SynthPatch.factoryPatches) {
      for (final root in [24, 60, 102]) {
        final (r, audio, loop) = SynthEngine.renderNote(p, root);
        expect(r, root);
        expect(audio.any((x) => x.isNaN || x.isInfinite), isFalse, reason: '${p.name} $root');
        expect(_peak(audio), closeTo(0.7, 0.01), reason: '${p.name} $root');
        if (p.sustain > 0.001) {
          expect(loop, isNotNull);
          expect(loop!, lessThan(audio.length));
        } else {
          expect(loop, isNull);
          expect(audio.last.abs(), lessThan(0.01), reason: 'one-shot ends quietly');
        }
      }
    }
  });

  test('the pitch is right: a sine at A4 crosses zero 880 times a second (660 in ¾ s)', () {
    final p = SynthPatch(id: 's', name: 'Sine', oscs: [SynthOsc(wave: SynthWave.sine), SynthOsc(on: false)], attack: 0.001, decay: 0.1, sustain: 1);
    final (_, audio, _) = SynthEngine.renderNote(p, 69);
    const rate = SynthEngine.rate;
    var crossings = 0;
    for (var i = rate ~/ 5 + 1; i < rate ~/ 5 + rate * 3 ~/ 4; i++) {
      if ((audio[i - 1] < 0) != (audio[i] < 0)) crossings++;
    }
    expect(crossings, closeTo(660, 3));
  });

  test('osc pitch: octave, semitones and cents', () {
    expect(SynthOsc(octave: 1).pitch, closeTo(2, 1e-9));
    expect(SynthOsc(semi: 12).pitch, closeTo(2, 1e-9));
    expect(SynthOsc(octave: -1, fine: 0).pitch, closeTo(0.5, 1e-9));
    expect(SynthOsc(semi: 7).pitch, closeTo(1.4983, 1e-3));
  });

  test('no partials above Nyquist on the highest notes (saw)', () {
    final p = SynthPatch(id: 's', name: 'Saw', oscs: [SynthOsc(wave: SynthWave.saw, shape: 1), SynthOsc(on: false)], sustain: 1, decay: 0.05);
    final (_, audio, _) = SynthEngine.renderNote(p, 102);
    // A band-limited saw changes smoothly: no sample-to-sample jumps near full scale.
    var maxStep = 0.0;
    for (var i = 1000; i < 20000; i++) {
      maxStep = max(maxStep, (audio[i] - audio[i - 1]).abs());
    }
    expect(maxStep, lessThan(0.9));
  });
}
