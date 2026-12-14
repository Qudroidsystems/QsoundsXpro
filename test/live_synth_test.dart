import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:qsounds_xpro/audio/keys/live_synth.dart';
import 'package:qsounds_xpro/audio/keys/synth_patch.dart';
import 'package:qsounds_xpro/audio/keys/tuning.dart';

void main() {
  test('Scala: 12-tone equal temperament gives the usual pitches', () {
    final (name, hz) = Tuning.fromScala('! et.scl\n12-TET\n 12\n!\n100.0\n200.\n300.\n400.\n500.\n600.\n700.\n800.\n900.\n1000.\n1100.\n2/1\n');
    expect(name, '12-TET');
    final eq = Tuning.equal();
    for (var n = 0; n < 128; n++) {
      expect(hz[n], closeTo(eq[n], eq[n] * 1e-6), reason: 'note $n');
    }
  });

  test('Scala: ratios, a 5-note scale and its octaves', () {
    final (_, hz) = Tuning.fromScala('Pentatonic\n5\n9/8\n5/4\n3/2\n5/3\n2/1\n');
    const c = 261.6255653;
    expect(hz[60], closeTo(c, 1e-6));
    expect(hz[61], closeTo(c * 9 / 8, 1e-6));
    expect(hz[64], closeTo(c * 5 / 3, 1e-6));
    expect(hz[65], closeTo(c * 2, 1e-6));
    expect(hz[59], closeTo(c * 5 / 3 / 2, 1e-6));
  });

  test('Scala: junk is refused with a message', () {
    expect(() => Tuning.fromScala('hello'), throwsA(isA<String>()));
    expect(() => Tuning.fromScala('x\n3\n100.0\n'), throwsA(isA<String>()));
  });

  test('live settings survive saving and loading', () {
    final p = SynthPatch.factoryPatches.first.copyWith(id: 'x')
      ..liveOn = true
      ..live.filterType = 1
      ..live.mono = true
      ..live.glide = 0.2
      ..live.mpe = true
      ..live.mods[3] = LiveMod(source: 1, destination: 8, amount: -0.4)
      ..live.lfos[1].retrigger = true
      ..live.tuning = Tuning.equal(a4: 432)
      ..live.tuningName = '432'
      ..live.mseg = MsegPoint.shapes['Steps']!()
      ..live.msegLength = 2.5
      ..live.msegLoop = true;
    final back = SynthPatch.fromJson(p.toJson());
    expect(back.toJson(), p.toJson());
    expect(back.live.mods[3].amount, -0.4);
    expect(back.live.mods[0].used, isFalse);
    expect(back.live.mseg.length, 8);
    expect(back.live.msegLoop, isTrue);
    expect(LiveMod.sources.last, 'Drawn env');
    // The rendered sound does not change with live settings.
    expect(p.soundJson().containsKey('live'), isFalse);
  });

  final lib = QsSynthLib.instance;
  test('the live engine library loads and plays every factory patch', () async {
    for (final p in SynthPatch.factoryPatches) {
      final i = LiveSynthInstrument.create(p
        ..liveOn = true
        ..live.mods[0] = LiveMod(source: LiveMod.sources.length - 1, destination: 8, amount: 0.5));
      i.volume = 0; // silent: this only checks the calls
      i.noteOnCh(1, 60, 100);
      i.pressureCh(1, 90);
      i.pitchBendCh(1, 9000);
      i.controllerCh(1, 74, 64);
      i.noteOffCh(1, 60);
      await i.dispose();
    }
  }, skip: lib == null || !(Platform.isMacOS || Platform.isWindows) ? 'native/qssynth is not built here' : false);
}
