import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:get/get.dart';

import '../audio/audio_engine.dart';
import '../audio/beat_breaker.dart';
import '../audio/drum_pads.dart';
import '../audio/flashback.dart';
import '../audio/keys/keys_service.dart';
import '../audio/keys/plugin_host.dart';
import '../audio/music_player.dart';
import '../audio/recorder.dart';
import '../audio/sample_player.dart';
import '../audio/stem_player.dart';
import '../controllers/record_studio.dart';
import '../controllers/account.dart';
import '../controllers/live_loops.dart';
import '../controllers/player.dart';
import '../controllers/sequencer.dart';
import '../controllers/studio.dart';
import '../core/config.dart';
import '../data/local_db.dart';
import 'crash_log.dart';
import 'library_service.dart';
import 'license_service.dart';
import 'midi_input.dart';
import 'music_library.dart';
import 'quit_guard.dart';
import 'stems_service.dart';
import 'sync_service.dart';

/// Starts everything the app needs, step by step, while the boot screen animates.
///
/// Every Get.putAsync names its type (Get.putAsync<Player>): inside these `Future<void> Function()`
/// steps Dart would otherwise infer `void`, and the service would be registered under the wrong
/// type — then `Player.to` cannot find it.
class Boot {
  Boot._();

  static bool done = false;
  static Future<void>? _running;

  /// What is being started now ("Opening the audio engine…").
  static final RxString step = ''.obs;

  /// 0–1.
  static final RxDouble progress = 0.0.obs;

  /// Steps that failed, with the error (shown on the boot screen instead of a broken window).
  static final List<String> problems = [];

  /// The services every screen needs did not start: the app cannot open its window.
  static bool get fatal => !Get.isRegistered<Player>() || !Get.isRegistered<Sequencer>() || !Get.isRegistered<Studio>() || !Get.isRegistered<SyncService>();

  static Future<void> start() => _running ??= _start();

  static Future<void> _start() async {
    final steps = <(String, Future<void> Function())>[
      ('Opening your library', () async => LocalDb.open()),
      if (AppConfig.isDesktop) ('Checking the licence', () => Get.putAsync<LicenseService>(() => LicenseService().start(), permanent: true)),
      ('Signing you in', () => Get.putAsync<Account>(() => Account().start(), permanent: true)),
      ('Getting ready to sync', () => Get.putAsync<SyncService>(() => SyncService().start(), permanent: true)),
      ('Starting the audio engine', () => Get.putAsync<AudioEngine>(() => AudioEngine().start(), permanent: true)),
      ('Tuning the drums', () => Get.putAsync<Player>(() => Player().start(), permanent: true)),
      ('Loading the players', () async {
        await Get.putAsync<StemPlayer>(() => StemPlayer().start(), permanent: true);
        await Get.putAsync<SamplePlayer>(() => SamplePlayer().start(), permanent: true);
        await Get.putAsync<RecorderService>(() => RecorderService().start(), permanent: true);
        await Get.putAsync<RecordStudio>(() => RecordStudio().start(), permanent: true);
      }),
      ('Opening the sequencer', () => Get.putAsync<Sequencer>(() => Sequencer().start(), permanent: true)),
      ('Setting up the studio', () => Get.putAsync<Studio>(() => Studio().start(), permanent: true)),
      ('Loading your samples', () => Get.putAsync<LibraryService>(() => LibraryService().start(), permanent: true)),
      ('Loading your songs', () => Get.putAsync<StemsService>(() => StemsService().start(), permanent: true)),
      ('Opening your music', () async {
        await Get.putAsync<MusicLibrary>(() => MusicLibrary().start(), permanent: true);
        await Get.putAsync<MusicPlayer>(() => MusicPlayer().start(), permanent: true);
        MusicPlayer.to.restoreSession();
      }),
      ('Connecting your drum kit', () async {
        await Get.putAsync<MidiInput>(() => MidiInput().start(), permanent: true);
        await Get.putAsync<DrumPads>(() => DrumPads().start(), permanent: true);
        await Get.putAsync<Flashback>(() => Flashback().start(), permanent: true);
      }),
      ('Setting up Live Loops', () async {
        await Get.putAsync<LiveLoops>(() => LiveLoops().start(), permanent: true);
        await Get.putAsync<BeatBreaker>(() => BeatBreaker().start(), permanent: true);
      }),
      ('Warming up the keys', () async {
        await Get.putAsync<PluginHost>(() => PluginHost().start(), permanent: true);
        await Get.putAsync<KeysService>(() => KeysService().start(), permanent: true);
      }),
    ];
    for (var i = 0; i < steps.length; i++) {
      step.value = steps[i].$1;
      try {
        await steps[i].$2();
      } catch (e, s) {
        CrashLog.error(e, s, where: 'boot: ${steps[i].$1}');
        debugPrint('BOOT FAILED at "${steps[i].$1}": $e\n$s');
        final where = s.toString().split('\n').where((l) => l.contains('package:qsounds_xpro')).take(4).join('\n');
        problems.add('${steps[i].$1}: $e${where.isEmpty ? '' : '\n$where'}');
      }
      progress.value = (i + 1) / steps.length;
    }

    if (fatal) {
      step.value = 'Could not start';
      done = true;
      return;
    }

    // On desktop, ask before quitting only while something is playing, recording or unsaved.
    QuitGuard.busy = () => Player.to.isPlaying || StemPlayer.to.playing.value || Sequencer.to.dirty.value || RecorderService.to.recording.value || RecordStudio.to.recording.value;
    QuitGuard.beforeQuit = () async {
      await Player.to.stop();
      await StemPlayer.to.stop();
      await SamplePlayer.to.stop();
      await RecorderService.to.stopRecording();
      await RecordStudio.to.stop(); // keeps the take being recorded
    };
    if (AppConfig.isDesktop) QuitGuard.install();
    step.value = 'Ready';
    done = true;
  }
}
