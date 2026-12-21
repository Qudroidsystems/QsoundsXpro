import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qsounds_xpro/audio/keys/live_synth.dart';
import 'package:qsounds_xpro/audio/keys/macros.dart';
import 'package:qsounds_xpro/audio/keys/synth_patch.dart';
import 'package:qsounds_xpro/audio/keys/tuning.dart';

void main() {
  // MacroBank saves through GetStorage, which asks path_provider for a folder.
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    final tmp = Directory.systemTemp.createTempSync('live_synth_test');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (_) async => tmp.path);
  });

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
    expect(LiveMod.sources[10], 'Drawn env');
    // The rendered sound does not change with live settings.
    expect(p.soundJson().containsKey('live'), isFalse);
  });

  test('Surge-style settings survive saving and loading; old patches get the defaults', () {
    final p = SynthPatch.factoryPatches.first.copyWith(id: 'y')
      ..oscs[2].on = true
      ..oscs[2].wave = SynthWave.syncSaw
      ..live.fmRoute = 2
      ..live.fmDepth = 0.7
      ..live.ring12 = 0.4
      ..live.sync3 = true
      ..live.f2On = true
      ..live.f2Type = 9
      ..live.f2Cutoff = 900
      ..live.filterRoute = 1
      ..live.shaperType = 4
      ..live.shaperDrive = 0.8
      ..live.tempo = 96
      ..live.lfos[5].shape = 5
      ..live.lfos[5].sync = 0.25
      ..live.lfos[5].steps = [1, 0, -1, 0.5]
      ..live.rack[1] = LiveFx(type: 4, mix: 0.8, a: 1)
      ..live.rack[2] = LiveFx(type: 10)
      ..live.lfos[0].delay = 0.4
      ..live.lfos[0].fade = 1.5
      ..live.followTempo = true
      ..live.mods[15] = LiveMod(source: 2, destination: 1, amount: 0.1)
      ..live.mods[2] = LiveMod(source: LiveMod.sources.indexOf('Macro 4'), destination: LiveMod.destinations.indexOf('Ring mod'), amount: 1);
    final back = SynthPatch.fromJson(p.toJson());
    expect(back.toJson(), p.toJson());
    expect(back.oscs.length, 3);
    expect(back.oscs[2].wave, SynthWave.syncSaw);
    expect(back.live.lfos.length, 6);
    expect(back.live.lfos[5].steps, [1, 0, -1, 0.5]);
    expect(back.live.rack[1].type, 4);
    expect(back.live.rack.length, 4);
    expect(back.live.lfos[0].delay, 0.4);
    expect(back.live.followTempo, isTrue);
    expect(back.live.mods.length, 16);
    expect(back.live.mods[15].source, 2);
    expect(LiveFx.knobs.length, LiveFx.types.length);

    final old = SynthPatch.fromJson({'id': 'old', 'name': 'Old', 'oscs': [SynthOsc().toJson(), SynthOsc().toJson()], 'live': {'lfos': [LiveLfo().toJson()]}});
    expect(old.oscs.length, 3);
    expect(old.oscs[2].on, isFalse);
    expect(old.live.lfos.length, 6);
    expect(old.live.f2On, isFalse);
    expect(old.live.mods.length, 16);
    expect(old.live.followTempo, isFalse);
    expect(old.live.lfos[0].delay, 0);
    // Live-only waves are rendered as their nearest wave when not played live.
    expect(SynthWave.alias.offline, SynthWave.square);
    expect(SynthWave.string.index, 9); // as in native/qssynth
    expect(SynthWave.saw.offline, SynthWave.saw);
  });

  test('scenes: B is a copy of A at first, kept with the patch, never in the rendered sound', () {
    final p = SynthPatch.factoryPatches.first.copyWith(id: 's')..liveOn = true;
    expect(p.hasSceneB, isFalse);
    final b = p.ensureSceneB();
    expect(b.oscs[0].wave, p.oscs[0].wave);
    b.oscs[0].wave = SynthWave.alias;
    b.live.cutoff = 500;
    p
      ..sceneMode = 1
      ..splitNote = 55;
    expect(p.hasSceneB, isTrue);
    final back = SynthPatch.fromJson(p.toJson());
    expect(back.toJson(), p.toJson());
    expect(back.sceneB!.oscs[0].wave, SynthWave.alias);
    expect(back.sceneB!.live.cutoff, 500);
    expect(back.splitNote, 55);
    expect(back.sceneB!.sceneB, isNull);
    expect(p.soundJson().containsKey('sceneB'), isFalse);
    // A copy of the patch (a factory patch's first edit) keeps scene B.
    expect(p.copyWith(id: 't').sceneB!.live.cutoff, 500);
  });

  test('MIDI learn: the next knob moved turns the macro, sustain is never taken', () {
    final m = MacroBank.to;
    m.learn(2);
    expect(m.onController(0, 64, 127), isFalse);
    expect(m.onController(3, 21, 127), isTrue);
    expect(m.controllerOf(2), 21);
    expect(m.values[2], 1.0);
    expect(m.onController(5, 21, 0), isTrue); // any channel, any keyboard
    expect(m.values[2], 0.0);
    expect(m.onController(0, 22, 64), isFalse);
    m.forget(2);
    expect(m.onController(0, 21, 64), isFalse);
  });

  final lib = QsSynthLib.instance;
  test('the live engine library loads and plays every factory patch', () async {
    for (final p in SynthPatch.factoryPatches) {
      final i = LiveSynthInstrument.create(p
        ..liveOn = true
        ..live.mods[0] = LiveMod(source: 10, destination: 8, amount: 0.5)
        ..live.mods[1] = LiveMod(source: LiveMod.sources.indexOf('Macro 1'), destination: LiveMod.destinations.indexOf('Cutoff 2'), amount: 0.5)
        ..live.f2On = true
        ..live.lfos[4].shape = 5
        ..live.rack[0] = LiveFx(type: 1 + SynthPatch.factoryPatches.indexOf(p) % 10, mix: 0.6)
        ..sceneMode = SynthPatch.factoryPatches.indexOf(p) % 4);
      p.ensureSceneB();
      i.apply(p); // scene B joins
      i.noteOnCh(1, 40, 100);
      i.noteOnCh(1, 80, 100);
      i.noteOffCh(1, 40);
      i.noteOffCh(1, 80);
      i.apply(p..sceneMode = 0); // and leaves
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
