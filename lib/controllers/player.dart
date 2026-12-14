import 'dart:async';

import 'package:get/get.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../audio/audio_engine.dart';
import '../audio/metronome.dart';
import '../audio/pattern.dart';
import '../audio/renderer.dart';
import '../audio/synth_kit.dart';
import '../core/storage.dart';
import '../data/local_db.dart';
import '../services/crash_log.dart';

/// What is playing: the metronome, or a pattern / groove from the sequencer.
enum PlayKind { metronome, pattern, song }

/// Everything that plays sound goes through here: the metronome, the sequencer and the grooves.
/// It renders, starts and swaps loops on the [AudioEngine], runs the tempo trainer and loop
/// counter, keeps the screen awake while playing, and logs practice time.
class Player extends GetxService {
  static Player get to => Get.find();

  AudioEngine get _engine => AudioEngine.to;

  /// The kit being played: the built-in synthesized kit, with any library samples the user
  /// put on kit pieces (see KitService).
  late final Rx<DrumKit> kit = builtInKit.obs;

  /// The built-in kit, kept for pieces without a sample of the user's.
  final DrumKit builtInKit = SynthKit.build();

  /// Swaps the kit (a sample was put on a kit piece) and re-renders what is playing.
  Future<void> setKit(DrumKit k) async {
    kit.value = k;
    if (isPlaying) await _engine.swap(_render());
  }

  final Rxn<PlayKind> kind = Rxn<PlayKind>();

  /// What is playing: 'metronome', a pattern id, or 'groove:<slug>'. Empty when stopped.
  final RxString playingItem = ''.obs;
  final RxDouble bpm = 100.0.obs;

  /// Tempo trainer while playing (null = off), and loops-then-stop (0 = forever).
  final Rxn<TempoTrainer> trainer = Rxn<TempoTrainer>();
  final RxInt stopAfterLoops = 0.obs;

  DrumPattern? _pattern;
  MetronomeSettings? _metro;
  RenderOptions _options = const RenderOptions();

  // Practice log
  DateTime? _startedAt;
  String _itemId = '';
  String _itemName = '';
  double _topBpm = 0;

  bool get isPlaying => _engine.playing.value;

  Future<Player> start() async {
    _engine.onLoop = _onLoop;
    return this;
  }

  // ------------------------------------------------------------------ metronome

  Future<void> playMetronome(MetronomeSettings s, {int? countInBars}) async {
    _pattern = null;
    _metro = s;
    _options = RenderOptions(countInBars: countInBars ?? Store.countInBars, mutedBars: s.mutedBars);
    await _begin(PlayKind.metronome, 'metronome', 'Metronome', s.bpm);
  }

  /// Applies new metronome settings while it plays (tempo, meter, gap training…).
  Future<void> updateMetronome(MetronomeSettings s) async {
    _metro = s;
    if (kind.value != PlayKind.metronome || !isPlaying) return;
    _options = RenderOptions(mutedBars: s.mutedBars);
    bpm.value = s.bpm;
    await _engine.swap(_render());
  }

  // ------------------------------------------------------------------ patterns and grooves

  /// Plays a pattern (with an optional click and count-in) until stopped.
  Future<void> playPattern(DrumPattern p, {bool click = false, int? countInBars, double humanize = 0, String? itemId, String? itemName}) async {
    _metro = null;
    _pattern = p;
    _options = RenderOptions(countInBars: countInBars ?? Store.countInBars, click: click, humanize: humanize);
    await _begin(PlayKind.pattern, itemId ?? p.id, itemName ?? p.name, p.bpm);
  }

  /// Live Loops: switches to [p] without stopping. If a pattern is playing, the new one carries
  /// on from the same point of the bar (so launching on the bar line starts it at its top).
  Future<void> launchPattern(DrumPattern p, {String? itemId, String? itemName, bool click = false}) async {
    if (kind.value != PlayKind.pattern || !isPlaying || _pattern == null) {
      return playPattern(p, click: click, countInBars: 0, itemId: itemId, itemName: itemName);
    }
    _pattern = p;
    bpm.value = p.bpm;
    playingItem.value = itemId ?? p.id;
    _itemId = playingItem.value;
    _itemName = itemName ?? p.name;
    _options = RenderOptions(click: click, humanize: _options.humanize, seed: _options.seed);
    await _engine.swap(_render());
  }

  /// Call after editing the pattern that is playing (or with the new version of it): the change is
  /// heard from the same point of the bar.
  Future<void> patternChanged({DrumPattern? pattern, bool? click, double? humanize}) async {
    if (kind.value != PlayKind.pattern || !isPlaying || _pattern == null) return;
    if (pattern != null) _pattern = pattern;
    _options = RenderOptions(click: click ?? _options.click, humanize: humanize ?? _options.humanize, seed: _options.seed);
    bpm.value = _pattern!.bpm;
    await _engine.swap(_render());
  }

  // ------------------------------------------------------------------ studio song

  RenderedLoop Function()? _songRender;

  /// Plays a whole arrangement from the studio; [render] makes it again after mixer changes.
  Future<void> playSong(RenderedLoop Function() render, {required double bpm, String itemId = 'studio', String itemName = 'Studio song'}) async {
    _metro = null;
    _pattern = null;
    _songRender = render;
    _options = const RenderOptions();
    trainer.value = null;
    await _begin(PlayKind.song, itemId, itemName, bpm);
  }

  /// Re-renders the playing song (mixer or arrangement changed) and swaps it in at the same point.
  Future<void> songChanged() async {
    if (kind.value != PlayKind.song || !isPlaying) return;
    await _engine.swap(_render());
  }

  // ------------------------------------------------------------------ common

  Future<void> stop() async {
    await _engine.stop();
    kind.value = null;
    playingItem.value = '';
    await _logSession();
    try {
      await WakelockPlus.disable();
    } catch (_) {}
  }

  Future<void> _begin(PlayKind k, String itemId, String itemName, double startBpm) async {
    if (isPlaying) await stop();
    final t = trainer.value;
    bpm.value = t != null ? t.startBpm : startBpm;
    kind.value = k;
    playingItem.value = itemId;
    _itemId = itemId;
    _itemName = itemName;
    _startedAt = DateTime.now();
    _topBpm = bpm.value;
    try {
      await _engine.play(_render());
      if (Store.keepAwake) await WakelockPlus.enable();
    } catch (e, s) {
      CrashLog.error(e, s, where: 'play');
      kind.value = null;
      playingItem.value = '';
    }
    Store.setLastBpm(bpm.value.round());
  }

  RenderedLoop _render() {
    if (kind.value == PlayKind.song && _songRender != null) return _songRender!();
    if (kind.value == PlayKind.metronome && _metro != null) {
      final p = _metro!.copyWith(bpm: bpm.value).toPattern();
      return PatternRenderer.render(p, kit.value, _options);
    }
    final src = _pattern!;
    final p = src.bpm == bpm.value ? src : (src.copy(id: src.id)..bpm = bpm.value);
    return PatternRenderer.render(p, kit.value, _options);
  }

  /// The pattern playing now, if any.
  DrumPattern? get pattern => _pattern;

  /// The rendered loop playing now (for drawing its waveform).
  RenderedLoop? get loop => _engine.current;

  void _onLoop(int loops) {
    // Steps left to chance: roll the dice again for the next pass.
    final pat = _pattern;
    if (kind.value == PlayKind.pattern && pat != null && pat.hasChance && trainer.value == null) {
      _options = _options.copyWith(seed: loops + 1);
      unawaited(_engine.swap(_render()));
    }
    final t = trainer.value;
    if (t != null) {
      final next = t.bpmAfter(loops);
      if (next != bpm.value) {
        bpm.value = next;
        if (next > _topBpm) _topBpm = next;
        unawaited(_engine.swap(_render()));
      }
    }
    final limit = stopAfterLoops.value;
    if (limit > 0 && loops >= limit) unawaited(stop());
  }

  /// Changes the tempo now (the +/- buttons and the slider while playing).
  Future<void> setBpm(double v) async {
    bpm.value = v.clamp(30, 300).toDouble();
    if (bpm.value > _topBpm) _topBpm = bpm.value;
    if (_pattern != null && kind.value == PlayKind.pattern) _pattern!.bpm = bpm.value;
    if (isPlaying) await _engine.swap(_render());
  }

  Future<void> _logSession() async {
    final started = _startedAt;
    _startedAt = null;
    if (started == null) return;
    final secs = DateTime.now().difference(started).inSeconds;
    if (secs < 5) return;
    try {
      await LocalDb.instance.logPractice(PracticeEntry(
        kind: _itemId == 'metronome' ? 'metronome' : (_itemId.startsWith('groove:') ? 'groove' : (_itemId == 'studio' ? 'song' : 'pattern')),
        itemId: _itemId,
        itemName: _itemName,
        bpm: _topBpm,
        seconds: secs,
        startedAt: started,
      ));
    } catch (e, s) {
      CrashLog.error(e, s, where: 'practice log');
    }
  }
}
