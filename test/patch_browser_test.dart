import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:get_storage/get_storage.dart';
import 'package:qsounds_xpro/audio/keys/keys_service.dart';
import 'package:qsounds_xpro/audio/keys/live_synth.dart';
import 'package:qsounds_xpro/audio/keys/synth_patch.dart';
import 'package:qsounds_xpro/screens/keys/patch_browser.dart';
import 'package:qsounds_xpro/ui/tokens.dart';

void main() {
  late Directory tmp;
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    tmp = Directory.systemTemp.createTempSync('patch_browser_test');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (_) async => tmp.path);
    await GetStorage.init();
  });
  tearDownAll(() => tmp.deleteSync(recursive: true));

  KeysService service() {
    Get.reset();
    final k = Get.put(KeysService());
    k.synthPatches.assignAll(SynthPatch.factoryPatches.take(16)); // a short list to count
    k.synthFavourites.clear();
    return k;
  }

  test('search: every word, over name, category and waves', () {
    final fmBass = SynthPatch.factoryPatches.firstWhere((p) => p.id == 'f_fm_bass');
    expect(fmBass.matches(''), isTrue);
    expect(fmBass.matches('  Bass FM '), isTrue);
    expect(fmBass.matches('factory'), isTrue);
    expect(fmBass.matches('fm lead'), isFalse);
    expect(SynthPatch.factoryPatches.where((p) => p.matches('string')).map((p) => p.id), contains('f_tape_harp'));
  });

  test('every factory patch has a known category; old "Mine" patches go under Other', () {
    for (final p in SynthPatch.factoryPatches) {
      expect(SynthPatch.categories, contains(p.category), reason: p.name);
    }
    expect(SynthPatch.fromJson({'id': 'x', 'category': 'Mine'}).group, 'Other');
  });

  test('a copy keeps its category; deleting a patch takes its star away', () {
    final k = service();
    final copy = k.newSynth(from: k.synthPatch('f_reese'));
    expect(copy.category, 'Bass');
    expect(copy.factory, isFalse);
    k.toggleSynthFavourite(copy.id);
    expect(GetStorage().read<List>('keys_synth_favs'), [copy.id]);
    k.deleteSynth(copy.id);
    expect(k.synthFavourites, isEmpty);
    expect(GetStorage().read<List>('keys_synth_favs'), isEmpty);
  });

  test('choosing patches quickly leaves only the last one playing', () async {
    final k = service();
    k.layers.assignAll([KeysLayer(sound: 'synth:f_string')]);
    await Future.wait([for (final id in ['f_string', 'f_tape_harp', 'f_slow_lead', 'f_tape_harp', 'f_slow_lead']) k.setSound(0, 'synth:$id')]);
    final l = k.layers.single;
    expect(l.sound, 'synth:f_slow_lead');
    expect(l.loading, isFalse);
    expect(l.problem, isNull);
    expect((l.instrument! as LiveSynthInstrument).name, 'Late Vibrato Lead');
    await k.removeLayer(0);
  }, skip: !QsSynthLib.available);

  testWidgets('categories, favourites, search and the arrows', (t) async {
    t.view.physicalSize = const Size(300, 760);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.runAsync(() async {
      final f = FontLoader('Poppins');
      for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
        f.addFont(rootBundle.load('assets/fonts/Poppins-$w.ttf'));
      }
      await f.load();
      final icons = File('${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
      if (icons.existsSync()) await (FontLoader('MaterialIcons')..addFont(icons.readAsBytes().then((b) => ByteData.sublistView(b)))).load();
    });
    final k = service();
    final mine = k.newSynth(from: k.synthPatch('f_reese'))..name = 'Deep One';
    k.layers.assignAll([KeysLayer(sound: 'synth:f_fm_bass')]);
    final picked = <String>[];
    Future<void> show(String q) => t.pumpWidget(GetMaterialApp(
          theme: ThemeData(fontFamily: 'Poppins'),
          home: Scaffold(
            body: Container(color: Qs.panel, child: PatchBrowser(
              layer: 0,
              query: q,
              onNew: () {},
              onPick: (p) async {
                picked.add(p.name);
                k.layers[0].sound = p.sound;
                k.version.value++;
              },
            )),
          ),
        ));
    await show('');
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(find.text('17 patches'), findsOneWidget);

    await t.tap(find.text('Bass'));
    await t.pumpAndSettle();
    expect(find.text('5 patches'), findsOneWidget);
    expect(find.text('Supersaw Lead'), findsNothing);
    // Deep One, FM Bass (playing), Reese Bass, Square Bass, Sub Bass: the arrows go round.
    await t.tap(find.byTooltip('Next patch'));
    await t.pumpAndSettle();
    for (var i = 0; i < 3; i++) {
      await t.tap(find.byTooltip('Previous patch'));
      await t.pumpAndSettle();
    }
    expect(picked, ['Reese Bass', 'FM Bass', 'Deep One', 'Sub Bass']);

    await t.tap(find.text('Mine').first);
    await t.pumpAndSettle();
    expect(find.text('1 patch'), findsOneWidget);
    await t.tap(find.byTooltip('Add to favourites'));
    await t.pumpAndSettle();
    expect(k.synthFavourites, {mine.id});
    await t.tap(find.text('Favourites'));
    await t.pumpAndSettle();
    expect(find.text('Deep One'), findsOneWidget);
    await t.tap(find.byTooltip('Remove from favourites'));
    await t.pumpAndSettle();
    expect(find.textContaining('Tap the star'), findsOneWidget);

    await t.tap(find.text('All'));
    await show('wavetable pad');
    await t.pumpAndSettle();
    expect(find.text('Wavetable Pad'), findsOneWidget);
    await show('zzz');
    await t.pumpAndSettle();
    expect(find.textContaining('No patch matches'), findsOneWidget);
    await t.pump(const Duration(seconds: 1));
  });
}
