import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:qsounds_xpro/audio/keys/keys_fx.dart';
import 'package:qsounds_xpro/audio/multitrack/ms_dsp.dart';
import 'package:qsounds_xpro/audio/multitrack/ms_model.dart';

void main() {
  const rate = MsProject.rate;
  Float32List tone(int n) => Float32List.fromList([for (var i = 0; i < n; i++) sin(2 * pi * 440 * i / rate) * 0.5]);

  test('clips are laid out at their place with gain and fades', () {
    final a = Float32List.fromList(List.filled(1000, 1.0));
    final c = MsClip(id: 'c', takeId: 't', start: 100, offset: 200, length: 300, gain: 0.5, fadeIn: 100);
    final out = MsDsp.layClips([c], {'t': a}, 1000);
    expect(out[99], 0);
    expect(out[100], 0); // fade starts at silence
    expect(out[250], closeTo(0.5, 1e-6));
    expect(out[399], closeTo(0.5, 1e-6));
    expect(out[400], 0);
  });

  test('every effect runs, stays finite and adds its tail', () {
    final dry = tone(rate);
    final fx = KeysFx(eqOn: true, eqLow: 1.5, filterOn: true, cutoff: 2000, driveOn: true, crushOn: true, chorusOn: true, delayOn: true, reverbOn: true, lfoOn: true, lfoTarget: LfoTarget.cutoff);
    final wet = MsDsp.applyFx(dry, fx);
    expect(wet.length, greaterThan(dry.length));
    expect(wet.every((v) => v.isFinite), isTrue);
    expect(wet.map((v) => v.abs()).reduce(max), greaterThan(0.01));
    expect(MsDsp.applyFx(dry, KeysFx()), same(dry));
  });

  test('reverb tail is audible but not louder than the dry sound', () {
    final dry = tone(rate ~/ 2);
    final wet = MsDsp.applyFx(dry, KeysFx(reverbOn: true, reverbMix: 0.4));
    final tail = wet.sublist(dry.length + 2000).map((v) => v.abs()).reduce(max);
    expect(tail, greaterThan(0.001));
    expect(wet.map((v) => v.abs()).reduce(max), lessThan(1.2));
  });

  test('click has the count-in before the song and lands on beats', () {
    final c = MsDsp.click(bpm: 120, beatsPerBar: 4, from: 0, length: rate * 2, countInBars: 1);
    expect(c.length, rate * 2 + rate * 2); // a 4/4 bar at 120 BPM is 2 s
    const beat = rate ~/ 2;
    expect(c[beat * 4 + 20].abs(), greaterThan(0.01)); // first beat after the count-in
    expect(c[beat * 4 - 200].abs(), lessThan(1e-6));
  });

  test('mixdown pans and writes a stereo WAV', () {
    final t = Float32List.fromList(List.filled(100, 0.5));
    final lr = MsDsp.mixJob(([t], [1.0], [-1.0], 1.0));
    expect(lr.length, 200);
    expect(lr[0], greaterThan(0.6));
    expect(lr[1].abs(), lessThan(1e-6));
    final wav = MsDsp.wavStereo(lr);
    expect(wav.length, 44 + 400);
    expect(String.fromCharCodes(wav.sublist(0, 4)), 'RIFF');
  });

  test('project survives a save and load', () {
    final p = MsProject(id: 'p', name: 'Song', bpm: 92, tracks: [
      MsTrack(id: 't', name: 'Vox', fx: KeysFx(reverbOn: true), clips: [
        MsClip(id: 'c', takeId: 'k', start: 10, offset: 5, length: 50, alts: [MsClip(id: 'a', takeId: 'k2', start: 10, offset: 0, length: 50)]),
      ]),
    ], takes: [MsTake(id: 'k', name: 'Take', path: '/x.wav', length: 100)]);
    final q = MsProject.fromJson(p.toJson());
    expect(q.bpm, 92);
    expect(q.tracks.single.fx.reverbOn, isTrue);
    expect(q.tracks.single.clips.single.alts.single.takeId, 'k2');
    expect(q.end, 60);
  });
}
