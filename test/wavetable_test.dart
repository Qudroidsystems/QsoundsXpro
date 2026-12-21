import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:qsounds_xpro/audio/keys/keys_service.dart';
import 'package:qsounds_xpro/audio/keys/live_synth.dart';
import 'package:qsounds_xpro/audio/keys/synth_patch.dart';
import 'package:qsounds_xpro/audio/keys/wavetable.dart';
import 'package:qsounds_xpro/audio/wav.dart';
import 'package:qsounds_xpro/screens/keys/synth_panel.dart';

void main() {
  late Directory tmp;
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    tmp = Directory.systemTemp.createTempSync('wavetable_test');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (_) async => tmp.path);
  });
  tearDownAll(() => tmp.deleteSync(recursive: true));

  // Frame k is a sine with k + 1 cycles.
  Float32List sines(int frames, int len) => Float32List.fromList([
        for (var k = 0; k < frames; k++)
          for (var i = 0; i < len; i++) 0.5 * sin(2 * pi * (k + 1) * i / len),
      ]);
  Uint8List wav(Float32List x) => Wav.encode(x, 44100, channels: 1);
  Uint8List withChunk(Uint8List w, String id, List<int> body) {
    final size = ByteData(4)..setUint32(0, body.length, Endian.little);
    return Uint8List.fromList([...w.sublist(0, 12), ...id.codeUnits, ...size.buffer.asUint8List(), ...body, if (body.length.isOdd) 0, ...w.sublist(12)]);
  }

  test('WAV: 2048-sample frames, scaled to full level', () {
    final t = Wavetable.parse(wav(sines(3, 2048)));
    expect(t.frames, 3);
    expect(t.samples.reduce(max), closeTo(1, 1e-3));
    expect(t.at(1, 2048 ~/ 12), closeTo(1, 0.02)); // the last frame: three cycles
    expect(t.at(0, 512), closeTo(1, 0.02));
  });

  test('WAV: a marked frame length wins, a short file is one cycle', () {
    expect(Wavetable.parse(wav(sines(4, 512))).frames, 1); // 2048 samples, not marked
    final t = Wavetable.parse(withChunk(wav(sines(4, 512)), 'clm ', '<!>512 10000000 wavetable'.codeUnits));
    expect(t.frames, 4);
    expect(t.at(0, 512), closeTo(1, 0.01)); // stretched to 2048
    final one = Wavetable.parse(wav(sines(1, 600)));
    expect(one.frames, 1);
    expect(one.at(0.7, 512), closeTo(1, 0.01));
  });

  test('Surge .wt: 16-bit and float', () {
    final x = sines(5, 256);
    for (final int16 in [true, false]) {
      final b = ByteData(12 + x.length * (int16 ? 2 : 4));
      'vawt'.codeUnits.asMap().forEach(b.setUint8);
      b
        ..setUint32(4, 256, Endian.little)
        ..setUint16(8, 5, Endian.little)
        ..setUint16(10, int16 ? 4 : 0, Endian.little);
      for (var i = 0; i < x.length; i++) {
        int16 ? b.setInt16(12 + i * 2, (x[i] * 32767).round(), Endian.little) : b.setFloat32(12 + i * 4, x[i], Endian.little);
      }
      final t = Wavetable.parse(b.buffer.asUint8List());
      expect(t.frames, 5);
      expect(t.at(0, 512), closeTo(1, 0.01));
      expect(() => Wavetable.parse(b.buffer.asUint8List(0, 100)), throwsA(isA<String>()));
    }
  });

  test('long tables keep 64 frames, first and last included; recordings and junk are refused', () {
    final t = Wavetable.parse(wav(sines(200, 2048)));
    expect(t.frames, 64);
    expect(t.at(0, 512), closeTo(1, 0.02));
    expect(t.at(1, (2048 / 800).round()), greaterThan(0.9)); // 200 cycles
    expect(() => Wavetable.parse(wav(Float32List.fromList(List.filled(44101, 0.5)))), throwsA(contains('recording')));
    expect(() => Wavetable.parse(wav(Float32List(2048))), throwsA(contains('silent')));
    expect(() => Wavetable.parse(Uint8List.fromList(List.filled(100, 7))), throwsA(isA<String>()));
  });

  test('the library keeps a copy, and two tables with one name', () async {
    final lib = WavetableLibrary.to;
    final a = File('${tmp.path}/a/Vox.wav')..createSync(recursive: true)..writeAsBytesSync(wav(sines(2, 2048)));
    final b = File('${tmp.path}/b/Vox.wav')..createSync(recursive: true)..writeAsBytesSync(wav(sines(3, 2048)));
    expect(await lib.add(a.path), 'Vox.wav');
    expect(await lib.add(a.path), 'Vox.wav'); // the same again: no second copy
    expect(await lib.add(b.path), 'Vox 2.wav');
    expect(lib.files, ['Vox 2.wav', 'Vox.wav']);
    a.deleteSync();
    expect((await lib.load('Vox.wav'))!.frames, 2);
    expect(await lib.load('Gone.wav'), isNull);
  });

  test('a patch keeps its table, and the live engine takes it', () async {
    final p = SynthPatch.init('w')
      ..liveOn = true
      ..oscs[0].wave = SynthWave.wavetable
      ..oscs[0].table = 'Vox.wav';
    expect(SynthPatch.fromJson(p.toJson()).oscs[0].table, 'Vox.wav');
    expect(SynthOsc.fromJson(SynthOsc().toJson()).table, isNull);
    final lib = QsSynthLib.instance;
    if (lib == null || !Platform.isMacOS) return;
    expect(lib.playsWavetables, isTrue);
    final i = LiveSynthInstrument.create(p)..volume = 0;
    i.noteOn(60, 100);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    i.apply(p..oscs[0].table = 'Gone.wav');
    i.apply(p..oscs[0].table = null);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    await i.dispose();
  });

  testWidgets('the oscillator panel shows the player\'s tables', (t) async {
    t.view.physicalSize = const Size(1000, 4000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    addTearDown(Get.reset);
    // The app's font: the test font is far wider.
    await t.runAsync(() async {
      for (final family in ['Poppins', 'Roboto']) {
        final f = FontLoader(family);
        for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
          f.addFont(rootBundle.load('assets/fonts/Poppins-$w.ttf'));
        }
        await f.load();
      }
    });
    final k = Get.put(KeysService());
    final p = SynthPatch.init('panel')
      ..liveOn = true
      ..oscs[0].wave = SynthWave.wavetable
      ..oscs[0].table = 'Vox.wav';
    k.synthPatches.assignAll([p]);
    k.layers.assignAll([KeysLayer(sound: p.sound)]);
    await t.pumpWidget(GetMaterialApp(theme: ThemeData(fontFamily: 'Poppins'), home: const Scaffold(body: SingleChildScrollView(child: SynthPanel(layer: 0)))));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await t.pump();
    await t.pump();
    expect(t.takeException(), isNull);
    expect(find.text('Table'), findsOneWidget);
    expect(find.text('Vox'), findsOneWidget);
  }, skip: !(QsSynthLib.instance?.playsWavetables ?? false));
}
