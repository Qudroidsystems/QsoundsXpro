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
import 'package:qsounds_xpro/audio/multitrack/ms_vst.dart';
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
  int at = rate * 2;
  final songs = <Float32List>[];
  final gains = <(double, double)>[];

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
    songs.clear();
    gains.clear();
  }

  @override
  int songTrack(Float32List samples, double left, double right) {
    songs.add(samples);
    gains.add((left, right));
    return tracks++;
  }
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
  int get position => rolling ? at : -1;
  @override
  int get lead => rate;
  @override
  int get written => 100;
  @override
  int get dropped => 0;
  @override
  String get error => 'fake';
}

/// An effect that plays the left side at a gain and the right at half of it, and rings 100 samples.
class FakeFx implements MsFxHost {
  final gain = <int, double>{};
  final turned = <int, int>{};
  int loads = 0, renders = 0;
  bool rendering = false;

  void turn(int h, double g) {
    gain[h] = g;
    turned[h] = turned[h]! + 1;
  }

  @override
  int load(String path, String classId) {
    if (path == 'gone') throw 'not there';
    gain[++loads] = 1;
    turned[loads] = 0;
    return loads;
  }

  @override
  void unload(int handle) {
    expect(rendering, isFalse);
    gain.remove(handle);
  }

  @override
  int begin(int handle, double tempo, int beats) => 100;
  @override
  Future<(Float32List, Float32List)?> process(int handle, Float32List left, Float32List right) async {
    expect(rendering, isFalse);
    rendering = true;
    renders++;
    await Future<void>.delayed(const Duration(milliseconds: 20));
    rendering = false;
    final g = gain[handle]!;
    return (Float32List.fromList([for (final v in left) v * g]), Float32List.fromList([for (final v in right) v * g / 2]));
  }

  @override
  int changes(int handle) => turned[handle]!;
  @override
  Uint8List? state(int handle) => Uint8List.fromList([(gain[handle]! * 10).round()]);
  @override
  bool setState(int handle, Uint8List bytes) {
    gain[handle] = bytes[0] / 10;
    return true;
  }

  @override
  void openEditor(int handle, String title) {}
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

  Future<(RecordStudio, FakeEngine)> studio({MsFxHost? plugins}) async {
    Get.reset();
    await GetStorage().erase();
    final e = FakeEngine();
    final s = await RecordStudio(engine: e, plugins: plugins).start();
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

  test('punch in and out: rolls from before, keeps only the part between, and stops by itself', () async {
    final (s, e) = await studio();
    final t = s.p.tracks[0];
    await s.record(); // 2 s from the start
    await s.stopRecording();
    final first = t.clips.single.takeId;
    s.setPunch(rate, rate + rate ~/ 2);
    s.p.punch = true;
    s.playhead.value = rate ~/ 2;
    e.at = 0;
    await s.record();
    expect(e.rolledFrom, rate ~/ 2);
    expect(s.recFrom.value, rate);
    final old = e.songs.single; // what is replaced isn't heard
    expect(old[rate ~/ 2], closeTo(0.1, 0.01));
    expect(old[rate + 100], 0);
    expect(old[rate * 7 ~/ 4], closeTo(0.1, 0.01));
    e.at = rate * 10; // far past the punch out (the count-in comes first)
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(s.recording.value, isFalse);
    expect(s.playhead.value, rate ~/ 2);
    expect(t.clips.length, 3);
    final c = t.clips[1];
    expect(c.start, rate);
    expect(c.length, rate ~/ 2);
    expect(c.offset, rate + rate ~/ 2); // the lead, and the half second before the punch in
    expect(c.alts.single.takeId, first);
    expect(t.clips[0].end, rate);
    expect(t.clips[2].start, rate * 3 ~/ 2);

    // Past the punch in: rolls from a bar before it (or the start).
    s.playhead.value = rate * 5;
    e.at = 0;
    await s.record();
    expect(e.rolledFrom, 0);
    await s.stop();
  });

  test('punch points stay apart, and start at the selected clip', () async {
    final (s, _) = await studio();
    await s.record();
    await s.stopRecording();
    s.togglePunch();
    final c = s.p.tracks[0].clips.single;
    expect((s.p.punch, s.p.punchIn, s.p.punchOut), (true, c.start, c.end));
    s.setPunch(rate, 0);
    expect(s.p.punchOut, greaterThan(s.p.punchIn));
    final again = MsProject.fromJson(s.p.toJson());
    expect((again.punch, again.punchIn, again.punchOut), (true, s.p.punchIn, s.p.punchOut));
  });

  Future<Float32List> mix(RecordStudio s) async {
    final b = ByteData.sublistView((await s.exportMix())!, 44);
    return Float32List.fromList([for (var i = 0; i < b.lengthInBytes; i += 2) b.getInt16(i, Endian.little) / 32767]);
  }

  test('a track goes through its plug-in in stereo, and what is changed in its window is kept', () async {
    final fx = FakeFx();
    final (s, e) = await studio(plugins: fx);
    await s.record();
    await s.stopRecording();
    final t = s.p.tracks[0];
    final dry = await mix(s);
    s.addPlugin(t.id, path: 'a', classId: 'b', name: 'Half right');
    final wet = await mix(s);
    expect(wet.length, dry.length + 200); // rings on
    expect(wet[rate], closeTo(dry[rate], 0.001));
    expect(wet[rate + 1], closeTo(dry[rate + 1] / 2, 0.001));
    await mix(s);
    expect(fx.renders, 1); // nothing changed: not again

    fx.turn(1, 0.5);
    await Future<void>.delayed(const Duration(milliseconds: 1300));
    expect(t.plugins.single.state, isNotNull);
    expect((await mix(s))[rate], closeTo(dry[rate] / 2, 0.001));

    // Undo takes the knob back, redo turns it again.
    s.undo();
    expect((await mix(s))[rate], closeTo(dry[rate], 0.001));
    s.redo();
    expect((await mix(s))[rate], closeTo(dry[rate] / 2, 0.001));

    // Both sides play while recording over it.
    s.playhead.value = 0;
    await s.record();
    expect(e.songs.length, 2);
    expect(e.gains[0].$2, 0);
    expect(e.gains[1].$1, 0);
    await s.stop();

    s.removePlugin(s.p.tracks[0].plugins.single.id);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(fx.gain, isEmpty);
  });

  test('a plug-in that is missing is left out, and said once', () async {
    final (s, _) = await studio(plugins: FakeFx());
    await s.record();
    await s.stopRecording();
    final dry = await mix(s);
    s.addPlugin(s.p.tracks[0].id, path: 'gone', classId: 'b', name: 'Lost');
    expect(await mix(s), dry);
    expect(s.problem.value, contains('Lost'));
  });

  final vst = MsVst3.open(File('native/qsvst3/build/libqsvst3.dylib').absolute.path);
  final delay = Directory('native/qsvst3/build/VST3/Release/adelay.vst3').absolute.path;
  test('a real VST3 effect is heard on the track', () async {
    final (s, _) = await studio(plugins: vst);
    await s.record();
    await s.stopRecording();
    final dry = await mix(s);
    s.addPlugin(s.p.tracks[0].id, path: delay, classId: '0CDBB66985D548A9BFD8371909D24BB3', name: 'ADelay');
    final wet = await mix(s);
    expect(s.problem.value, isNull);
    expect(wet[rate], 0); // half a second in: not there yet, it comes a second later
    expect(wet[rate * 3], closeTo(dry[rate], 0.001));
    s.removePlugin(s.p.tracks[0].plugins.single.id);
    await Future<void>.delayed(const Duration(milliseconds: 200));
  }, skip: vst != null && Directory(delay).existsSync() ? false : 'build native/qsvst3 with -DQSVST3_TESTS=ON first');

  testWidgets('the screen shows the inputs and the switch to hear yourself', (t) async {
    final (s, _) = (await t.runAsync(studio))!;
    Get.put<RecordStudio>(s);
    s.setInput('box');
    s.arm(s.p.tracks[1].id);
    s.togglePunch();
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
    t.view.physicalSize = const Size(1500, 950);
    await t.pump();
    final was = s.p.punchOut;
    final box = t.getRect(find.byWidgetPredicate((w) => w is MouseRegion && w.cursor == SystemMouseCursors.resizeLeftRight).last);
    await t.dragFrom(box.center, const Offset(300, 0));
    expect(s.p.punchOut, greaterThan(was));
    await t.tap(find.text('FX').first);
    await t.pumpAndSettle();
    expect(find.text('VST3 plug-ins'), findsOneWidget);
    expect(t.takeException(), isNull);
    await t.tap(find.text('Cancel'));
    await t.pumpAndSettle();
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
