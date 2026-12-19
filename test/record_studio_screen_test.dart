import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:get_storage/get_storage.dart';
import 'package:qsounds_xpro/audio/keys/keys_fx.dart';
import 'package:qsounds_xpro/audio/multitrack/ms_dsp.dart';
import 'package:qsounds_xpro/audio/multitrack/ms_model.dart';
import 'package:qsounds_xpro/controllers/record_studio.dart';
import 'package:qsounds_xpro/screens/record_studio/record_studio_screen.dart';

void main() {
  setUpAll(() {
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    m.setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (_) async => Directory.systemTemp.path);
    m.setMockMethodCallHandler(const MethodChannel('com.llfbandit.record/messages'), (_) async => null);
  });

  Future<RecordStudio> setUp(WidgetTester t) async {
    await t.runAsync(() => GetStorage.init());
    Get.reset();
    final s = await t.runAsync(() => RecordStudio().start());
    Get.put<RecordStudio>(s!, permanent: true);
    // Two tracks with a take each, one with an earlier take under it.
    const rate = MsProject.rate;
    final a = Float32List.fromList([for (var i = 0; i < rate * 6; i++) sin(i / 30) * (0.3 + 0.3 * sin(i / 20000))]);
    s.peaks['k1'] = MsDsp.peaks(a, per: RecordStudio.peakEvery);
    s.peaks['k2'] = s.peaks['k1']!;
    s.p.takes.addAll([MsTake(id: 'k1', name: 'Vox take 1', path: '/none', length: a.length), MsTake(id: 'k2', name: 'Guitar take 1', path: '/none', length: a.length)]);
    s.p.tracks[0]
      ..name = 'Vox'
      ..fx = KeysFx(reverbOn: true, eqOn: true)
      ..clips.add(MsClip(id: 'c1', takeId: 'k1', start: rate * 2, offset: 0, length: rate * 5, fadeIn: rate ~/ 2, alts: [MsClip(id: 'c0', takeId: 'k2', start: rate * 2, offset: 0, length: rate * 5)]));
    s.p.tracks[1]
      ..name = 'Guitar'
      ..clips.add(MsClip(id: 'c2', takeId: 'k2', start: 0, offset: 0, length: rate * 6));
    s.version.value++;
    return s;
  }

  testWidgets('Record Studio lays out on a computer and a phone, and edits clips', (t) async {
    final s = await setUp(t);
    for (final size in const [Size(1500, 950), Size(420, 860)]) {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      await t.pumpWidget(const GetMaterialApp(home: Scaffold(body: RecordStudioScreen())));
      await t.pump();
      expect(t.takeException(), isNull);
      expect(find.text('Vox'), findsWidgets);
    }
    t.view.physicalSize = const Size(1500, 950);
    await t.pump();

    // Select a clip: its tools appear; split it at the playhead.
    s.selectClip('c1');
    s.playhead.value = MsProject.rate * 4;
    await t.pump();
    expect(find.text('Split (S)'), findsOneWidget);
    s.splitAtPlayhead();
    expect(s.p.tracks[0].clips.length, 2);
    s.undo();
    expect(s.p.tracks[0].clips.length, 1);
    // Swap in the take underneath.
    s.selectClip('c1');
    s.useAlt(0);
    expect(s.p.tracks[0].clips.single.takeId, 'k2');
    expect(s.p.tracks[0].clips.single.alts.single.takeId, 'k1');
    s.undo();
    s.selectClip('c1');
    await t.pump(const Duration(seconds: 1));
    expect(t.takeException(), isNull);
    t.view.reset();
  });
}
