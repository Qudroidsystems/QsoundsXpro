import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:qsounds_xpro/audio/drum_voice.dart';
import 'package:qsounds_xpro/audio/metronome.dart';
import 'package:qsounds_xpro/audio/pattern.dart';
import 'package:qsounds_xpro/audio/renderer.dart';
import 'package:qsounds_xpro/audio/synth_kit.dart';
import 'package:qsounds_xpro/audio/wav.dart';
import 'package:qsounds_xpro/data/grooves.dart';

/// A tiny kit: every voice is one sample of 1.0 followed by zeros, so hits can be found exactly.
DrumKit pulseKit({int rate = 48000, int length = 10}) {
  final s = Float32List(length)..[0] = 1.0;
  return DrumKit('test', 'Test', rate, {for (final v in DrumVoice.values) v: s});
}

List<int> hitsIn(Float32List b) => [for (var i = 0; i < b.length; i++) if (b[i].abs() > 0.01) i];

void main() {
  group('pattern', () {
    test('json round trip keeps every hit', () {
      final p = DrumPattern(name: 'Test', bpm: 112, bars: 2, swing: 0.2)
        ..setHit(DrumVoice.kick, 0, Velocity.accent)
        ..setHit(DrumVoice.snare, 4, Velocity.normal)
        ..setHit(DrumVoice.snare, 7, Velocity.ghost)
        ..setHit(DrumVoice.hatOpen, 30, 80);
      final q = DrumPattern.fromJson(p.toJson());
      expect(q.id, p.id);
      expect(q.bpm, 112);
      expect(q.bars, 2);
      expect(q.swing, 0.2);
      expect(q.hit(DrumVoice.kick, 0), Velocity.accent);
      expect(q.hit(DrumVoice.snare, 7), Velocity.ghost);
      expect(q.hit(DrumVoice.hatOpen, 30), 80);
    });

    test('tapping cycles hit, accent, ghost, off', () {
      expect(Velocity.next(null), Velocity.normal);
      expect(Velocity.next(Velocity.normal), Velocity.accent);
      expect(Velocity.next(Velocity.accent), Velocity.ghost);
      expect(Velocity.next(Velocity.ghost), isNull);
    });

    test('16ths to triplets keeps the hits on the beats', () {
      final p = DrumPattern()
        ..setHit(DrumVoice.kick, 0, 100)
        ..setHit(DrumVoice.kick, 4, 100)
        ..setHit(DrumVoice.kick, 2, 100); // an "and": no triplet step there
      p.reshape(stepsPerBeat: 3);
      expect(p.tracks[DrumVoice.kick]!.keys.toList()..sort(), [0, 3]);
    });

    test('ids are UUID v4', () {
      expect(DrumPattern.newId(), matches(RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$')));
    });
  });

  group('renderer', () {
    test('every hit lands on its exact sample and the loop has the exact length', () {
      // 120 BPM, 16ths: a step is 0.125 s = 6000 samples at 48 kHz.
      final p = DrumPattern(bpm: 120)
        ..setHit(DrumVoice.kick, 0, 127)
        ..setHit(DrumVoice.snare, 4, 127)
        ..setHit(DrumVoice.kick, 10, 127);
      final r = PatternRenderer.render(p, pulseKit());
      expect(r.loopSamples, 16 * 6000);
      expect(r.countInSamples, 0);
      expect(hitsIn(r.samples), [0, 4 * 6000, 10 * 6000]);
    });

    test('count-in comes first, then the loop', () {
      final p = DrumPattern(bpm: 120)..setHit(DrumVoice.kick, 0, 127);
      final r = PatternRenderer.render(p, pulseKit(), const RenderOptions(countInBars: 1));
      expect(r.countInSamples, 16 * 6000);
      // Four count-in clicks on the beats, then the kick at the loop start.
      expect(hitsIn(r.samples), [0, 24000, 48000, 72000, 96000]);
      expect(r.countInBeatAt(const Duration(milliseconds: 600)), 2);
      expect(r.stepAt(const Duration(milliseconds: 2000)), 0);
    });

    test('swing delays the off-beat 16ths only', () {
      final p = DrumPattern(bpm: 120, swing: 0.5)
        ..setHit(DrumVoice.hatClosed, 0, 127)
        ..setHit(DrumVoice.hatClosed, 1, 127)
        ..setHit(DrumVoice.hatClosed, 2, 127);
      final r = PatternRenderer.render(p, pulseKit());
      expect(hitsIn(r.samples), [0, 6000 + 3000, 12000]);
    });

    test('a tail past the end of the loop wraps to its start (seamless repeat)', () {
      final kit = pulseKit(length: 20000);
      final long = Float32List(20000);
      long[0] = 1.0;
      long[15000] = 0.5;
      kit.samples[DrumVoice.crash] = long;
      final p = DrumPattern(bpm: 120)..setHit(DrumVoice.crash, 15, 127); // last step: 90000
      final r = PatternRenderer.render(p, kit);
      // 90000 + 15000 = 105000, past the 96000-sample loop: heard at 9000 on the repeat.
      expect(hitsIn(r.samples), [9000, 90000]);
    });

    test('gap training leaves the muted bars silent', () {
      const m = MetronomeSettings(bpm: 120, gapOnBars: 1, gapOffBars: 1);
      final r = PatternRenderer.render(m.toPattern(), pulseKit(), RenderOptions(mutedBars: m.mutedBars));
      expect(hitsIn(r.samples), [0, 24000, 48000, 72000]);
      expect(r.loopSamples, 2 * 96000);
    });

    test('the built-in kit renders without clipping', () {
      final g = StarterGrooves.all.firstWhere((g) => g.slug == 'afrobeat-1');
      final r = PatternRenderer.render(g.toPattern(), SynthKit.build());
      var peak = 0.0;
      for (final x in r.samples) {
        if (x.abs() > peak) peak = x.abs();
      }
      expect(peak, greaterThan(0.1));
      expect(peak, lessThanOrEqualTo(1.0));
    });
  });

  group('metronome and trainer', () {
    test('8th-note clicks with beat 1 accented', () {
      final p = const MetronomeSettings(subdivision: 2).toPattern();
      expect(p.tracks[DrumVoice.clickAccent]!.keys.toList(), [0]);
      expect(p.tracks[DrumVoice.click]!.keys.toList()..sort(), [2, 4, 6, 8, 10, 12, 14]);
    });

    test('tempo trainer steps up and stops at the target', () {
      const t = TempoTrainer(startBpm: 80, targetBpm: 90, stepBpm: 4, everyLoops: 2);
      expect(t.bpmAfter(0), 80);
      expect(t.bpmAfter(1), 80);
      expect(t.bpmAfter(2), 84);
      expect(t.bpmAfter(4), 88);
      expect(t.bpmAfter(6), 90);
      expect(t.reached(6), isTrue);
    });

    test('tap tempo', () {
      final tap = TapTempo();
      final t0 = DateTime(2026);
      tap.tap(t0);
      tap.tap(t0.add(const Duration(milliseconds: 500)));
      expect(tap.tap(t0.add(const Duration(milliseconds: 1000))), closeTo(120, 0.01));
    });
  });

  test('WAV header', () {
    final wav = Wav.encode(Float32List.fromList([0, 0.5, -0.5]), 44100);
    expect(String.fromCharCodes(wav.sublist(0, 4)), 'RIFF');
    expect(String.fromCharCodes(wav.sublist(8, 12)), 'WAVE');
    expect(wav.length, 44 + 3 * 2 * 2);
  });

  test('every starter groove is valid', () {
    expect(StarterGrooves.all.length, greaterThanOrEqualTo(15));
    for (final g in StarterGrooves.all) {
      final p = g.toPattern();
      expect(p.isEmpty, isFalse, reason: g.slug);
      for (final row in p.tracks.values) {
        for (final s in row.keys) {
          expect(s, lessThan(p.totalSteps), reason: g.slug);
        }
      }
    }
  });
}
