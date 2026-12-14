import 'package:flutter_test/flutter_test.dart';
import 'package:qsounds_xpro/audio/keys/keys_fx.dart';
import 'package:qsounds_xpro/audio/keys/keys_service.dart';

void main() {
  test('a new layer has no effects and saves none', () {
    final l = KeysLayer(sound: 'builtin:epiano');
    expect(l.fx.isEmpty, isTrue);
    expect(l.toJson().containsKey('fx'), isFalse);
  });

  test('effects survive saving and loading a layer', () {
    final fx = KeysFx.presets['Synth pluck']!()..lfoOn = true..lfoTarget = LfoTarget.pan;
    final l = KeysLayer(sound: 'builtin:pad', fx: fx);
    final back = KeysLayer.fromJson(l.toJson()).fx;
    expect(back.toJson(), fx.toJson());
    expect(back.lfoTarget, LfoTarget.pan);
  });

  test('loading clamps values out of range and ignores junk', () {
    final fx = KeysFx.fromJson({'cutoff': 99999, 'resonance': -3, 'filterType': 9, 'lfoTarget': 'nope', 'delayFeedback': 5});
    expect(fx.cutoff, 16000);
    expect(fx.resonance, 0.5);
    expect(fx.filterType, 2);
    expect(fx.lfoTarget, LfoTarget.cutoff);
    expect(fx.delayFeedback, 0.9);
  });

  test('tails: only delay and reverb ring on, never past the padding', () {
    expect(KeysFx().tailSeconds, 0);
    expect((KeysFx(reverbOn: true, reverbSize: 1)).tailSeconds, closeTo(5.7, 0.01));
    expect((KeysFx(delayOn: true, delayTime: 1.5, delayFeedback: 0.9)).tailSeconds, KeysFx.maxTail);
    expect(KeysFx(chorusOn: true, filterOn: true).hasTail, isFalse);
  });

  test('key tracking moves the cutoff with the note', () {
    final fx = KeysFx(cutoff: 1000, keyTrack: 1);
    expect(fx.cutoffFor(60), closeTo(1000, 0.01));
    expect(fx.cutoffFor(72), closeTo(2000, 0.01));
    expect(KeysFx(cutoff: 1000, keyTrack: 0).cutoffFor(96), closeTo(1000, 0.01));
  });

  test('every preset round-trips', () {
    for (final make in KeysFx.presets.values) {
      final fx = make();
      expect(KeysFx.fromJson(fx.toJson()).toJson(), fx.toJson());
    }
  });
}
