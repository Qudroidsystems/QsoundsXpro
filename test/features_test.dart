import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:qsounds_xpro/audio/drum_voice.dart';
import 'package:qsounds_xpro/audio/pattern.dart';
import 'package:qsounds_xpro/audio/renderer.dart';
import 'package:qsounds_xpro/audio/synth_kit.dart';
import 'package:qsounds_xpro/audio/wav.dart';
import 'package:qsounds_xpro/audio/wav_reader.dart';
import 'package:qsounds_xpro/services/library_service.dart';

DrumKit pulseKit({int rate = 48000}) {
  final s = Float32List(10)..[0] = 1.0;
  return DrumKit('test', 'Test', rate, {for (final v in DrumVoice.values) v: s});
}

List<int> hitsIn(Float32List b) => [for (var i = 0; i < b.length; i++) if (b[i].abs() > 0.01) i];

void main() {
  test('step extras survive a JSON round trip', () {
    final p = DrumPattern()..setHit(DrumVoice.snare, 4, 100);
    p.setParam(p.chance, DrumVoice.snare, 4, 50);
    p.setParam(p.repeat, DrumVoice.snare, 4, 3);
    p.setParam(p.pitch, DrumVoice.snare, 4, -5);
    p.setVolume(DrumVoice.snare, 0.6);
    final q = DrumPattern.fromJson(p.toJson());
    expect(q.chanceAt(DrumVoice.snare, 4), 50);
    expect(q.repeatAt(DrumVoice.snare, 4), 3);
    expect(q.pitchAt(DrumVoice.snare, 4), -5);
    expect(q.volumeOf(DrumVoice.snare), 0.6);
    expect(q.hasChance, isTrue);
  });

  test('a repeat splits the step into even hits', () {
    final p = DrumPattern(bpm: 120)..setHit(DrumVoice.snare, 4, 127);
    p.setParam(p.repeat, DrumVoice.snare, 4, 3);
    final r = PatternRenderer.render(p, pulseKit());
    expect(hitsIn(r.samples), [24000, 26000, 28000]);
  });

  test('chance 0–100 changes with the seed but not without it', () {
    final p = DrumPattern(bpm: 120);
    for (var s = 0; s < 16; s++) {
      p.setHit(DrumVoice.hatClosed, s, 127);
      p.setParam(p.chance, DrumVoice.hatClosed, s, 50);
    }
    final a = hitsIn(PatternRenderer.render(p, pulseKit(), const RenderOptions(seed: 1)).samples);
    final a2 = hitsIn(PatternRenderer.render(p, pulseKit(), const RenderOptions(seed: 1)).samples);
    final b = hitsIn(PatternRenderer.render(p, pulseKit(), const RenderOptions(seed: 2)).samples);
    expect(a, a2);
    expect(a.length, inInclusiveRange(1, 15));
    expect(a, isNot(equals(b)));
  });

  test('WAV written and read back', () {
    final src = Float32List.fromList([0, 0.5, -0.5, 0.25]);
    final wav = Wav.encode(src, 44100);
    final info = WavReader.info(wav)!;
    expect(info.sampleRate, 44100);
    expect(info.channels, 2);
    expect(info.bitDepth, 16);
    expect(info.frames, 4);
    final back = WavReader.mono(wav)!;
    expect(back[1], closeTo(0.5, 0.001));
    expect(back[2], closeTo(-0.5, 0.001));
  });

  test('library guesses category, tempo and key from names', () {
    expect(LibraryService.guessCategory('Afro Pack/Kicks/AP_Kick_03.wav'), 'Kicks');
    expect(LibraryService.guessCategory('Loops/Shaker Loop 120 BPM.wav'), 'Loops');
    expect(LibraryService.guessCategory('Drums/Closed HH 2.wav'), 'Hats');
    expect(LibraryService.guessBpm('Perc Loop 124 BPM'), 124);
    expect(LibraryService.guessBpm('Kick 1'), isNull);
    expect(LibraryService.guessKey('Horizon Kick 1 - C'), 'C');
    expect(LibraryService.guessKey('Bass One Shot F#m'), 'F#m');
  });

  test('pitch shifts make a hit shorter or longer', () {
    final kit = SynthKit.build();
    final p = DrumPattern(bpm: 60)..setHit(DrumVoice.tomMid, 0, 127);
    final normal = PatternRenderer.render(p, kit).samples;
    p.setParam(p.pitch, DrumVoice.tomMid, 0, 12);
    final up = PatternRenderer.render(p, kit).samples;
    int lastSound(Float32List b) {
      for (var i = b.length - 1; i >= 0; i--) {
        if (b[i].abs() > 0.001) return i;
      }
      return 0;
    }

    expect(lastSound(up), lessThan(lastSound(normal)));
  });
}
