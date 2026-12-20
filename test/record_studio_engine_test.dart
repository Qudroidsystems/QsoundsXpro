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
import 'package:qsounds_xpro/audio/multitrack/ms_native.dart';
import 'package:qsounds_xpro/audio/wav.dart';
import 'package:qsounds_xpro/controllers/record_studio.dart';
import 'package:qsounds_xpro/screens/record_studio/record_studio_screen.dart';

const rate = MsProject.rate;

/// A two-input interface that isn't there. Each recorded file holds 3 s of its channel's level.
class FakeEngine implements MsEngine {
  bool opened = false, recording = false, rolling = false, gone = false;
  int opens = 0, rolledFrom = -1;
  final channel = <int, int>{};
  final monitored = <int, bool>{};
  final files = <int, String>{};
  final fx = <int, KeysFx?>{};
  int tracks = 0;

  @override
  Future<List<MsInput>> inputs() async => [
        (id: 'mic', name: 'Microphone', channels: 1, isDefault: true),
        (id: 'box', name: 'Interface', channels: 2, isDefault: false),
      ];
  @override
  Future<int> open(String inputId) async {
    opened = true;
    gone = false;
    opens++;
    return inputId == 'box' ? 2 : 1;
  }

  @override
  Future<void> close() async => opened = false;
  @override
  bool get isOpen => opened;
  @override
  bool get ready => true;
  @override
  bool get lost => gone;
  @override
  void slot(int slot, {required int channel, required bool monitor, double left = 0, double right = 0}) {
    this.channel[slot] = channel;
    monitored[slot] = monitor;
  }

  @override
  void slotFx(int slot, KeysFx? f) => fx[slot] = f;
  @override
  double level(int slot) => 0.5;
  @override
  void songClear() {
    rolling = false;
    tracks = 0;
  }

  @override
  int songTrack(Float32List samples, double left, double right) => tracks++;
  @override
  void songGain(int track, double left, double right) {}
  @override
  void songClick(Float32List samples, int countIn) {}
  @override
  bool file(int slot, String path) {
    files[slot] = path;
    return true;
  }

  @override
  bool record(bool on) {
    if (!on && recording) {
      files.forEach((slot, path) => File(path).writeAsBytesSync(Wav.encode(Float32List(rate * 3)..fillRange(0, rate * 3, 0.1 * (channel[slot]! + 1)), rate, channels: 1)));
      files.clear();
    }
    recording = on;
    return true;
  }

  @override
  void roll(int from) {
    rolling = true;
    rolledFrom = from;
  }

  @override
  void halt() => rolling = false;
  @override
  int get position => rolling ? rate * 2 : -1;
  @override
  int get lead => rate;
  @override
  int get written => 100;
  @override
  int get dropped => 0;
  @override
  String get error => 'fake';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final dir = Directory.systemTemp.createTempSync('rs_engine');

  setUpAll(() async {
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    m.setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (_) async => dir.path);
    m.setMockMethodCallHandler(const MethodChannel('com.llfbandit.record/messages'), (c) async => c.method == 'hasPermission' ? true : null);
    await GetStorage.init();
  });
  tearDownAll(() => dir.deleteSync(recursive: true));

  Future<(RecordStudio, FakeEngine)> studio() async {
    Get.reset();
    await GetStorage().erase();
    final e = FakeEngine();
    final s = await RecordStudio(engine: e).start();
    await s.refreshInputs();
    return (s, e);
  }

  test('one microphone arms one track; an interface arms several, each on its own input', () async {
    final (s, _) = await studio();
    final a = s.p.tracks[0].id, b = s.p.tracks[1].id;
    expect(s.armed, [a]);
    s.arm(b);
    expect(s.armed, [b]);
    s.setInput('box');
    s.arm(a);
    expect(s.armed, [b, a]);
    expect({s.track(a)!.input, s.track(b)!.input}, {0, 1});
    s.setInput('');
    expect(s.armed.length, 1);
  });

  test('two tracks record at once and line up with the song', () async {
    final (s, e) = await studio();
    final a = s.p.tracks[0], b = s.p.tracks[1];
    s.setInput('box');
    s.arm(b.id);
    s.playhead.value = rate * 4;
    await s.record();
    expect(s.recording.value, isTrue);
    expect(e.rolledFrom, rate * 4);
    s.arm(a.id); // can't be disarmed while recording
    expect(s.armed.length, 2);
    await s.stopRecording();
    for (final t in [a, b]) {
      final c = t.clips.single;
      expect(c.start, rate * 4);
      expect(c.offset, rate); // the engine's lead
      expect(c.length, rate * 2);
    }
    expect(s.p.takes.map((t) => t.name).toSet(), {'Track 1 take 1', 'Track 2 take 1'});
    expect((await s.clipAudio(b.clips.single.id))![rate], closeTo(0.2, 0.001)); // input 2
    await s.setMonitor(false);
    expect(e.opened, isFalse); // the microphone isn't left on
    s.undo();
    expect(s.p.tracks.every((t) => t.clips.isEmpty), isTrue);

    // Recording again plays what is there.
    s.redo();
    await s.record();
    expect(e.tracks, 2);
    await s.stopRecording();
    expect(a.id, s.p.tracks[0].id);
    expect(s.p.tracks[0].clips.single.alts.length, 1); // the first take is kept under the new one
  });

  test('hearing the input opens the engine, follows the effects and closes it', () async {
    final (s, e) = await studio();
    expect(e.opened, isFalse);
    await s.setMonitor(true);
    expect(e.opened, isTrue);
    expect(e.monitored[0], isTrue);
    s.setFx(s.armed.first, KeysFx(reverbOn: true));
    await s.setMonitor(true);
    expect(e.fx[0]!.reverbOn, isTrue);
    await s.setMonitor(false);
    expect(e.opened, isFalse);
  });

  test('an unplugged interface stops the recording and keeps the take', () async {
    final (s, e) = await studio();
    await s.record();
    e.gone = true;
    await Future<void>.delayed(const Duration(milliseconds: 600));
    expect(s.recording.value, isFalse);
    expect(s.p.tracks[0].clips.length, 1);
    expect(s.problem.value, contains('disconnected'));
  });

  testWidgets('the screen shows the inputs and the switch to hear yourself', (t) async {
    final (s, _) = (await t.runAsync(studio))!;
    Get.put<RecordStudio>(s);
    s.setInput('box');
    s.arm(s.p.tracks[1].id);
    for (final size in const [Size(1500, 950), Size(700, 900)]) {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      await t.pumpWidget(const GetMaterialApp(home: Scaffold(body: RecordStudioScreen())));
      await t.pump(const Duration(seconds: 1));
      expect(t.takeException(), isNull);
      expect(find.text('In 1'), findsOneWidget);
      expect(find.text('In 2'), findsOneWidget);
      expect(find.text('Hear yourself'), findsOneWidget);
    }
    if (Platform.environment['SHOT'] != null) {
      t.view.physicalSize = const Size(1500, 950);
      await t.pump();
      await expectLater(find.byType(RecordStudioScreen), matchesGoldenFile(Platform.environment['SHOT']!));
    }
    t.view.reset();
  });

  test('the delay is found from the pings, not from noise', () {
    final rnd = Random(1);
    final rec = Float32List.fromList([for (var i = 0; i < rate * 3; i++) (rnd.nextDouble() - 0.5) * 0.02]);
    final at = [for (var i = 0; i < 5; i++) rate ~/ 4 + i * rate ~/ 2];
    expect(MsDsp.findDelayJob((rec, at)), isNull);
    final ping = MsDsp.ping();
    for (final t in at) {
      for (var i = 0; i < ping.length; i++) {
        rec[t + 617 + i] -= ping[i] * 0.1; // quiet, and upside down
      }
    }
    expect(MsDsp.findDelayJob((rec, at)), closeTo(617, 1));
  });

  final lib = File('native/qsrec/build/libqsrec.dylib').absolute.path;
  test('what is heard while recording sounds like the mix', () {
    final native = MsNative.load(lib)!;
    final rnd = Random(3);
    final dry = Float32List.fromList([for (var i = 0; i < rate; i++) sin(i * 0.05) * 0.4 + (rnd.nextDouble() - 0.5) * 0.2]);
    final cases = <KeysFx>[
      KeysFx(eqOn: true, eqLow: 1.6, eqMid: 0.5, eqHigh: 0),
      for (var t = 0; t < 3; t++) KeysFx(filterOn: true, filterType: t, cutoff: 1200, resonance: 3),
      KeysFx(lfoOn: true, lfoTarget: LfoTarget.volume, lfoRate: 5, lfoDepth: 0.7),
      KeysFx(lfoOn: true, lfoTarget: LfoTarget.cutoff, lfoRate: 2, lfoDepth: 0.9),
      KeysFx(driveOn: true, drive: 0.7),
      KeysFx(crushOn: true, crushRate: 6000, crushBits: 6),
      KeysFx(chorusOn: true),
      KeysFx(delayOn: true, delayTime: 0.11),
      KeysFx(reverbOn: true),
    ];
    for (final fx in cases) {
      final mix = MsDsp.applyFx(dry, fx), live = native.applyFx(dry, fx);
      var worst = 0.0;
      for (var i = 0; i < dry.length; i++) {
        worst = max(worst, (mix[i] - live[i]).abs());
      }
      expect(worst, lessThan(0.001), reason: '${cases.indexOf(fx)}');
    }
  }, skip: File(lib).existsSync() ? false : 'build native/qsrec first');
}
