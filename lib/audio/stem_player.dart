import 'dart:async';

import 'package:flutter_soloud/flutter_soloud.dart';
import 'package:get/get.dart';

import '../data/song.dart';
import '../services/crash_log.dart';

/// Plays the stems of a song together, in sync: each stem can be muted, soloed and set louder or
/// softer; the whole song can loop between A and B and play slower or faster.
///
/// All stems start in one voice group, so they start and pause on the same audio frame.
class StemPlayer extends GetxService {
  static StemPlayer get to => Get.find();

  final SoLoud _sl = SoLoud.instance;

  final Rxn<Song> song = Rxn<Song>();
  final RxBool playing = false.obs;
  final Rx<Duration> position = Duration.zero.obs;
  final Rx<Duration> length = Duration.zero.obs;

  /// 0.5–1.0: practice speed. Pitch follows the speed for now.
  final RxDouble speed = 1.0.obs;

  /// Bumped when stem settings change (mute, solo, volume) so the lanes redraw.
  final RxInt version = 0.obs;
  final RxBool loopOn = false.obs;

  final List<AudioSource> _sources = [];
  final List<SoundHandle> _handles = [];
  SoundHandle? _group;
  Timer? _ticker;

  bool get loaded => _sources.isNotEmpty;

  Future<StemPlayer> start() async => this;

  /// Loads a song's stems (stopping whatever was loaded).
  Future<void> load(Song s) async {
    await unload();
    song.value = s;
    loopOn.value = s.loopStart != null && s.loopEnd != null;
    try {
      for (final st in s.stems) {
        final src = await _sl.loadFile(st.path);
        _sources.add(src);
      }
      if (_sources.isNotEmpty) {
        length.value = _sl.getLength(_sources.first);
        if (s.durationMs == 0) s.durationMs = length.value.inMilliseconds;
      }
    } catch (e, st) {
      CrashLog.error(e, st, where: 'stems load');
      await unload();
      rethrow;
    }
    position.value = Duration.zero;
  }

  Future<void> unload() async {
    await stop();
    for (final src in _sources) {
      try {
        await _sl.disposeSource(src);
      } catch (_) {}
    }
    _sources.clear();
    song.value = null;
    length.value = Duration.zero;
  }

  Future<void> play() async {
    final s = song.value;
    if (s == null || _sources.isEmpty) return;
    if (_handles.isEmpty) {
      final at = position.value >= length.value ? Duration.zero : position.value;
      for (var i = 0; i < _sources.length; i++) {
        final h = await _sl.play(_sources[i], paused: true, volume: _volumeOf(i));
        _sl.seek(h, at);
        _sl.setRelativePlaySpeed(h, speed.value);
        _handles.add(h);
      }
      _group = _sl.createVoiceGroup();
      _sl.addVoicesToGroup(_group!, _handles);
    }
    _sl.setPause(_group!, false);
    playing.value = true;
    _startTicker();
  }

  Future<void> pause() async {
    final g = _group;
    if (g != null) _sl.setPause(g, true);
    playing.value = false;
  }

  Future<void> toggle() => playing.value ? pause() : play();

  Future<void> stop() async {
    _ticker?.cancel();
    _ticker = null;
    for (final h in _handles) {
      try {
        await _sl.stop(h);
      } catch (_) {}
    }
    _handles.clear();
    if (_group != null) {
      try {
        _sl.destroyVoiceGroup(_group!);
      } catch (_) {}
      _group = null;
    }
    playing.value = false;
  }

  /// Jumps to a point (share of the song, 0–1) on every stem.
  void seekTo(double share) => seek(Duration(milliseconds: (length.value.inMilliseconds * share.clamp(0.0, 1.0)).round()));

  void seek(Duration at) {
    position.value = at;
    if (_handles.isEmpty) return;
    final g = _group;
    final was = playing.value;
    if (g != null && was) _sl.setPause(g, true);
    for (final h in _handles) {
      _sl.seek(h, at);
    }
    if (g != null && was) _sl.setPause(g, false);
  }

  /// Back to the loop start (or the song start).
  void restart() {
    final s = song.value;
    seekTo(loopOn.value && s?.loopStart != null ? s!.loopStart! : 0);
  }

  void setSpeed(double v) {
    speed.value = v.clamp(0.5, 1.5);
    for (final h in _handles) {
      _sl.setRelativePlaySpeed(h, speed.value);
    }
  }

  // ------------------------------------------------------------------ mixing

  double _volumeOf(int i) {
    final s = song.value;
    if (s == null || i >= s.stems.length) return 0;
    final st = s.stems[i];
    final anySolo = s.stems.any((x) => x.solo);
    if (anySolo ? !st.solo : st.muted) return 0;
    return st.volume;
  }

  void _applyVolumes() {
    for (var i = 0; i < _handles.length; i++) {
      _sl.setVolume(_handles[i], _volumeOf(i));
    }
    version.value++;
  }

  void setStemVolume(int i, double v) {
    song.value?.stems[i].volume = v.clamp(0.0, 1.0);
    _applyVolumes();
  }

  void toggleMute(int i) {
    final st = song.value?.stems[i];
    if (st == null) return;
    st.muted = !st.muted;
    _applyVolumes();
  }

  void toggleSolo(int i) {
    final st = song.value?.stems[i];
    if (st == null) return;
    st.solo = !st.solo;
    _applyVolumes();
  }

  /// Practice presets: everything but one stem ("drumless") or only one.
  void only(String name) {
    final s = song.value;
    if (s == null) return;
    for (final st in s.stems) {
      st.solo = false;
      st.muted = st.name.toLowerCase() != name.toLowerCase();
    }
    _applyVolumes();
  }

  void without(String name) {
    final s = song.value;
    if (s == null) return;
    for (final st in s.stems) {
      st.solo = false;
      st.muted = st.name.toLowerCase() == name.toLowerCase();
    }
    _applyVolumes();
  }

  // ------------------------------------------------------------------ loop A–B

  void setLoop(double? start, double? end) {
    final s = song.value;
    if (s == null) return;
    if (start == null || end == null || end - start < 0.002) {
      s.loopStart = null;
      s.loopEnd = null;
      loopOn.value = false;
    } else {
      s.loopStart = start;
      s.loopEnd = end;
      loopOn.value = true;
    }
    version.value++;
  }

  void toggleLoop() {
    final s = song.value;
    if (s == null) return;
    if (s.loopStart == null) {
      // No loop yet: 8 seconds from the playhead.
      final total = length.value.inMilliseconds;
      if (total <= 0) return;
      final a = position.value.inMilliseconds / total;
      setLoop(a, (a + 8000 / total).clamp(0.0, 1.0));
    } else {
      loopOn.value = !loopOn.value;
      version.value++;
    }
  }

  /// Watches the position: playhead, the A–B loop and the end of the song. Checked every 5 ms so
  /// the jump back to A lands close to B.
  void _startTicker() {
    _ticker?.cancel();
    _ticker = Timer.periodic(const Duration(milliseconds: 5), (_) {
      if (_handles.isEmpty) return;
      final h = _handles.first;
      if (!_sl.getIsValidVoiceHandle(h)) {
        // Reached the end.
        _handles.clear();
        _group = null;
        playing.value = false;
        position.value = Duration.zero;
        _ticker?.cancel();
        return;
      }
      final pos = _sl.getPosition(h);
      position.value = pos;
      final s = song.value;
      final total = length.value.inMilliseconds;
      if (loopOn.value && s?.loopStart != null && s?.loopEnd != null && total > 0) {
        final end = Duration(milliseconds: (total * s!.loopEnd!).round());
        if (pos >= end - const Duration(milliseconds: 4)) seekTo(s.loopStart!);
      }
    });
  }

  @override
  void onClose() {
    unload();
    super.onClose();
  }
}
