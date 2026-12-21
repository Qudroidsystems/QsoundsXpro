import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:get_storage/get_storage.dart';
import 'package:qsounds_xpro/audio/keys/keys_service.dart';
import 'package:qsounds_xpro/audio/keys/patch_file.dart';
import 'package:qsounds_xpro/audio/keys/synth_patch.dart';
import 'package:qsounds_xpro/audio/keys/wavetable.dart';
import 'package:qsounds_xpro/audio/wav.dart';
import 'package:qsounds_xpro/screens/keys/synth_panel.dart';

void main() {
  late Directory tmp;
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    tmp = Directory.systemTemp.createTempSync('patch_file_test');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (_) async => tmp.path);
    await GetStorage.init();
  });
  tearDownAll(() => tmp.deleteSync(recursive: true));

  Uint8List table(int cycles) => Wav.encode(Float32List.fromList([for (var i = 0; i < 2048; i++) 0.5 * sin(2 * pi * cycles * i / 2048)]), 44100, channels: 1);

  test('a patch file brings the sound, scene B and its wavetables', () async {
    final lib = WavetableLibrary.to;
    await lib.addBytes('Vox.wav', table(1));
    final p = SynthPatch.factoryPatches.firstWhere((p) => p.id == 'l_shimmer').copyWith(id: 'mine', name: 'Halo');
    p.oscs[0]
      ..wave = SynthWave.wavetable
      ..table = 'Vox.wav';
    p.sceneB!.oscs[0]
      ..wave = SynthWave.wavetable
      ..table = 'Vox.wav';
    final file = await PatchFile.encode(p);

    // On another computer, where a different table already has that name.
    File('${tmp.path}/wavetables/Vox.wav').writeAsBytesSync(table(3));
    final back = await PatchFile.decode(file, 'new');
    expect(back.id, 'new');
    expect(back.factory, isFalse);
    expect(back.oscs[0].table, 'Vox 2.wav');
    expect(back.sceneB!.oscs[0].table, 'Vox 2.wav');
    expect(await lib.bytes('Vox 2.wav'), table(1));
    back.oscs[0].table = back.sceneB!.oscs[0].table = 'Vox.wav';
    expect(back.toJson()..remove('id'), p.toJson()..remove('id'));
  });

  test('other files, damaged ones and newer ones are refused with a message', () async {
    Future<void> refused(Object j, String message) => expectLater(PatchFile.decode(utf8.encode(j is String ? j : jsonEncode(j)), 'x'), throwsA(allOf(isA<String>(), contains(message))));
    await refused('hello', 'not a Qsounds');
    await refused([1, 2], 'not a Qsounds');
    await refused({'format': 'x', 'patch': {}}, 'not a Qsounds');
    await refused({'format': 'qsounds-synth-patch', 'version': 9, 'patch': {}}, 'newer');
    await refused({'format': 'qsounds-synth-patch', 'patch': {'oscs': 'no'}}, 'not a Qsounds');
    Map with_(String name, String data) => {
          'format': 'qsounds-synth-patch',
          'patch': {'oscs': [{'wave': 'wavetable', 'table': name}]},
          'tables': {name: data},
        };
    await refused(with_('a.wav', '###'), 'damaged');
    await refused(with_('a.sh', base64Encode(table(1))), 'not a wavetable');
    // A name that points elsewhere stays in the library's folder.
    final p = await PatchFile.decode(utf8.encode(jsonEncode(with_('../../evil.wav', base64Encode(table(1))))), 'x');
    expect(p.oscs[0].table, 'evil.wav');
    expect(File('${tmp.path}/wavetables/evil.wav').existsSync(), isTrue);
  });

  test('file names leave out what file systems refuse', () {
    expect(PatchFile.fileName(SynthPatch(id: 'a', name: r'A/B\C "x"')), 'A_B_C _x_.qspatch');
    expect(PatchFile.fileName(SynthPatch(id: 'a', name: ' ')), 'Patch.qspatch');
  });

  test('history: changes close together are one step, a new change drops redo', () {
    final h = PatchHistory();
    var p = SynthPatch.init('a');
    var t = DateTime(2026);
    void change(double v, int ms) {
      t = t.add(Duration(milliseconds: ms));
      h.before(p, now: t);
      p.attack = v;
    }

    change(0.1, 0);
    change(0.2, 100);
    change(0.3, 100); // one turn of a knob
    change(0.5, 2000);
    change(0.5, 2000); // changes nothing
    p = h.undo(p)!;
    expect(p.attack, 0.3);
    p = h.undo(p)!;
    expect(p.attack, 0.003);
    expect(h.canUndo('a'), isFalse);
    p = h.redo(p)!;
    p = h.redo(p)!;
    expect(p.attack, 0.5);
    p = h.undo(p)!;
    change(1, 10);
    expect(h.canRedo('a'), isFalse);
    expect(h.undo(p)!.attack, 0.3);
  });

  testWidgets('the panel undoes and redoes, on a phone too', (t) async {
    t.view.physicalSize = const Size(400, 4000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.runAsync(() async {
      final f = FontLoader('Poppins');
      for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
        f.addFont(rootBundle.load('assets/fonts/Poppins-$w.ttf'));
      }
      await f.load();
    });
    Get.reset();
    final k = Get.put(KeysService());
    final p = SynthPatch.init('panel');
    k.synthPatches.assignAll([p]);
    k.layers.assignAll([KeysLayer(sound: p.sound)]);
    await t.pumpWidget(GetMaterialApp(theme: ThemeData(fontFamily: 'Poppins'), home: const Scaffold(body: SingleChildScrollView(child: SynthPanel(layer: 0)))));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    await t.tap(find.text('FM').first);
    await t.pumpAndSettle();
    expect(k.synthPatch('panel')!.oscs[0].wave, SynthWave.fm);
    await t.tap(find.byTooltip('Undo the last change'));
    await t.pumpAndSettle();
    expect(k.synthPatch('panel')!.oscs[0].wave, SynthWave.saw);
    await t.tap(find.byTooltip('Redo'));
    await t.pumpAndSettle();
    expect(k.synthPatch('panel')!.oscs[0].wave, SynthWave.fm);
    await t.pump(const Duration(seconds: 2));
    expect(t.takeException(), isNull);
  });
}
