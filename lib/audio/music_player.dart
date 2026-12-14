import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart' show Icons;
import 'package:flutter_soloud/flutter_soloud.dart';
import 'package:get/get.dart';
import 'package:get_storage/get_storage.dart';

import '../data/music_track.dart';
import '../services/crash_log.dart';
import '../services/music_library.dart';
import '../ui/toast.dart';
import '../ui/tokens.dart';
import '../ui/waveform.dart';
import 'stem_player.dart';

enum MusicRepeat { off, all, one }

/// The music player: plays the user's songs one after another from a queue, with shuffle,
/// repeat, volume, a practice speed and an A–B loop.
///
/// Songs stream from disk so a long album does not fill the memory; an MP3 with an A–B loop is
/// opened in memory instead, because seeking back to A in a streamed MP3 lags.
class MusicPlayer extends GetxService {
  static MusicPlayer get to => Get.find();

  final SoLoud _sl = SoLoud.instance;
  final _box = GetStorage();

  final RxList<MusicTrack> queue = <MusicTrack>[].obs;

  /// The song in [queue] that is playing or ready to play (-1: none).
  final RxInt index = (-1).obs;
  final RxBool playing = false.obs;
  final RxBool loading = false.obs;
  final Rx<Duration> position = Duration.zero.obs;
  final Rx<Duration> length = Duration.zero.obs;

  final RxBool shuffle = false.obs;
  final Rx<MusicRepeat> repeat = MusicRepeat.off.obs;
  final RxDouble volume = 0.85.obs;

  /// 0.5–1.5. The pitch follows the speed.
  final RxDouble speed = 1.0.obs;

  /// The A–B practice loop (both set: it loops).
  final Rxn<Duration> loopA = Rxn<Duration>();
  final Rxn<Duration> loopB = Rxn<Duration>();

  /// The waveform outline of the song, once read.
  final RxList<double> peaks = <double>[].obs;

  /// The queue's order before shuffling, to put it back.
  List<MusicTrack>? _unshuffled;

  AudioSource? _src;
  SoundHandle? _h;
  LoadMode _mode = LoadMode.disk;
  String? _srcPath;
  Timer? _ticker;
  Timer? _persistTimer;
  int _token = 0;

  MusicTrack? get current => index.value >= 0 && index.value < queue.length ? queue[index.value] : null;
  bool get hasSong => current != null;
  bool get loopOn => loopA.value != null && loopB.value != null;

  Future<MusicPlayer> start() async {
    volume.value = (_box.read<num>('music_volume') ?? 0.85).toDouble();
    shuffle.value = _box.read<bool>('music_shuffle') ?? false;
    repeat.value = MusicRepeat.values.firstWhere((r) => r.name == _box.read<String>('music_repeat'), orElse: () => MusicRepeat.off);
    return this;
  }

  /// Puts back the queue of last time (not playing), once the library is loaded.
  void restoreSession() {
    final m = _box.read<Map>('music_session');
    if (m == null) return;
    final list = MusicLibrary.to.resolve([for (final p in (m['paths'] as List? ?? const [])) '$p']);
    if (list.isEmpty) return;
    final i = ((m['index'] as num?) ?? 0).toInt().clamp(0, list.length - 1);
    queue.assignAll(list);
    index.value = i;
    position.value = Duration(milliseconds: ((m['pos'] as num?) ?? 0).toInt());
    length.value = list[i].duration;
    _readPeaks(list[i]);
  }

  void _persist() {
    _persistTimer?.cancel();
    _persistTimer = Timer(const Duration(seconds: 2), () {
      _box.write('music_session', {
        'paths': [for (final t in queue.take(2000)) t.path],
        'index': index.value,
        'pos': position.value.inMilliseconds,
      });
    });
  }

  // ------------------------------------------------------------------ starting songs

  /// Plays [list] as the new queue, from song [start] (shuffled if shuffle is on, with the chosen
  /// song first).
  Future<void> playList(List<MusicTrack> list, {int start = 0, bool? shuffled}) async {
    if (list.isEmpty) return;
    if (shuffled != null) _setShuffleFlag(shuffled);
    final first = list[start.clamp(0, list.length - 1)];
    if (shuffle.value) {
      _unshuffled = [...list];
      final rest = [...list]..removeAt(start.clamp(0, list.length - 1));
      rest.shuffle(Random());
      queue.assignAll([first, ...rest]);
      await _open(0);
    } else {
      _unshuffled = null;
      queue.assignAll(list);
      await _open(start.clamp(0, list.length - 1));
    }
  }

  /// Plays song [i] of the queue.
  Future<void> jumpTo(int i) async {
    if (i < 0 || i >= queue.length) return;
    await _open(i);
  }

  Future<void> _open(int i, {bool autoplay = true, Duration at = Duration.zero}) async {
    final t = queue[i];
    final token = ++_token;
    await _release();
    index.value = i;
    position.value = at;
    length.value = t.duration;
    loopA.value = null;
    loopB.value = null;
    peaks.clear();
    _persist();
    if (autoplay) {
      await _load(t, token);
      if (token != _token) return;
      await play();
      MusicLibrary.to.markPlayed(t.path);
    }
    _readPeaks(t);
  }

  Future<void> _load(MusicTrack t, int token, {LoadMode mode = LoadMode.disk}) async {
    loading.value = true;
    try {
      final src = await _sl.loadFile(t.path, mode: mode);
      if (token != _token) {
        await _sl.disposeSource(src);
        return;
      }
      _src = src;
      _srcPath = t.path;
      _mode = mode;
      final len = _sl.getLength(src);
      if (len > Duration.zero) {
        length.value = len;
        MusicLibrary.to.setDuration(t.path, len.inMilliseconds);
      }
    } catch (e, s) {
      CrashLog.error(e, s, where: 'music load ${t.path}');
      rethrow;
    } finally {
      if (token == _token) loading.value = false;
    }
  }

  void _readPeaks(MusicTrack t) {
    final path = t.path;
    _sl.readSamplesFromFile(path, 900).then((raw) {
      if (current?.path != path) return;
      peaks.assignAll(Peaks.normalize([for (final v in raw) v.abs().toDouble()]));
    }, onError: (Object _) {});
  }

  // ------------------------------------------------------------------ transport

  Future<void> play() async {
    final t = current;
    if (t == null) return;
    try {
      if (_src == null || _srcPath != t.path) {
        final token = ++_token;
        await _load(t, token, mode: _wantedMode(t));
        if (token != _token) return;
      }
      if (_h == null || !_sl.getIsValidVoiceHandle(_h!)) {
        var at = position.value;
        if (at >= length.value - const Duration(milliseconds: 200)) at = Duration.zero;
        final h = await _sl.play(_src!, paused: true, volume: volume.value);
        if (at > Duration.zero) _sl.seek(h, at);
        _sl.setRelativePlaySpeed(h, speed.value);
        _h = h;
      }
      _sl.setPause(_h!, false);
      playing.value = true;
      _startTicker();
      // One song at a time: the stem player pauses.
      if (Get.isRegistered<StemPlayer>() && StemPlayer.to.playing.value) await StemPlayer.to.pause();
    } catch (e) {
      playing.value = false;
      loading.value = false;
      rethrow;
    }
  }

  Future<void> pause() async {
    final h = _h;
    if (h != null && _sl.getIsValidVoiceHandle(h)) _sl.setPause(h, true);
    playing.value = false;
    _persist();
  }

  Future<void> toggle() => playing.value ? pause() : play();

  /// Next song (wraps when repeating the queue).
  Future<void> next() async {
    if (queue.isEmpty) return;
    var i = index.value + 1;
    if (i >= queue.length) {
      if (repeat.value == MusicRepeat.off) return;
      i = 0;
    }
    await _openPlayable(i);
  }

  /// Back to the start of the song, or the song before when near its start.
  Future<void> previous() async {
    if (queue.isEmpty) return;
    if (position.value > const Duration(seconds: 3) || index.value == 0 && repeat.value != MusicRepeat.all) {
      seek(Duration.zero);
      return;
    }
    var i = index.value - 1;
    if (i < 0) i = queue.length - 1;
    await _open(i);
  }

  Future<void> stop() async {
    await _release();
    position.value = Duration.zero;
    _persist();
  }

  void seek(Duration at) {
    final total = length.value;
    final to = at < Duration.zero ? Duration.zero : (total > Duration.zero && at > total ? total : at);
    position.value = to;
    final h = _h;
    if (h != null && _sl.getIsValidVoiceHandle(h)) _sl.seek(h, to);
    _persist();
  }

  void seekShare(double share) => seek(Duration(milliseconds: (length.value.inMilliseconds * share.clamp(0.0, 1.0)).round()));

  void skipBy(Duration d) => seek(position.value + d);

  void setVolume(double v) {
    volume.value = v.clamp(0.0, 1.0);
    final h = _h;
    if (h != null && _sl.getIsValidVoiceHandle(h)) _sl.setVolume(h, volume.value);
    _box.write('music_volume', volume.value);
  }

  void setSpeed(double v) {
    speed.value = (v.clamp(0.5, 1.5) * 100).round() / 100;
    final h = _h;
    if (h != null && _sl.getIsValidVoiceHandle(h)) _sl.setRelativePlaySpeed(h, speed.value);
  }

  // ------------------------------------------------------------------ shuffle and repeat

  void _setShuffleFlag(bool on) {
    shuffle.value = on;
    _box.write('music_shuffle', on);
  }

  /// Shuffles what is left of the queue (the playing song stays), or puts it back in order.
  void toggleShuffle() {
    final cur = current;
    _setShuffleFlag(!shuffle.value);
    if (queue.length < 2) return;
    if (shuffle.value) {
      _unshuffled = [...queue];
      final rest = [...queue];
      if (cur != null) rest.remove(cur);
      rest.shuffle(Random());
      queue.assignAll([?cur, ...rest]);
      index.value = cur == null ? -1 : 0;
    } else {
      final back = _unshuffled;
      _unshuffled = null;
      if (back != null && back.length == queue.length) {
        queue.assignAll(back);
        index.value = cur == null ? -1 : queue.indexOf(cur);
      }
    }
    _persist();
  }

  void cycleRepeat() {
    repeat.value = MusicRepeat.values[(repeat.value.index + 1) % MusicRepeat.values.length];
    _box.write('music_repeat', repeat.value.name);
  }

  // ------------------------------------------------------------------ the queue

  /// Puts songs right after the one playing.
  void playNext(List<MusicTrack> list) {
    if (list.isEmpty) return;
    if (queue.isEmpty) {
      queue.assignAll(list);
      index.value = 0;
      _persist();
      return;
    }
    queue.insertAll(index.value + 1, list);
    _unshuffled?.addAll(list);
    _persist();
  }

  void addToQueue(List<MusicTrack> list) {
    if (list.isEmpty) return;
    final wasEmpty = queue.isEmpty;
    queue.addAll(list);
    _unshuffled?.addAll(list);
    if (wasEmpty) index.value = 0;
    _persist();
  }

  Future<void> removeAt(int i) async {
    if (i < 0 || i >= queue.length) return;
    final t = queue.removeAt(i);
    _unshuffled?.remove(t);
    if (i < index.value) {
      index.value--;
    } else if (i == index.value) {
      final was = playing.value;
      await _release();
      if (queue.isEmpty) {
        index.value = -1;
      } else {
        await _open(min(i, queue.length - 1), autoplay: was);
      }
    }
    _persist();
  }

  void move(int from, int to) {
    if (from < 0 || from >= queue.length) return;
    final cur = current;
    final t = queue.removeAt(from);
    queue.insert(to.clamp(0, queue.length), t);
    if (cur != null) index.value = queue.indexOf(cur);
    _persist();
  }

  /// Empties the queue except the song playing.
  void clearUpcoming() {
    final cur = current;
    if (cur == null) {
      queue.clear();
      index.value = -1;
    } else {
      queue.assignAll([cur]);
      index.value = 0;
    }
    _unshuffled = null;
    _persist();
  }

  /// Songs from the library were removed: they leave the queue too.
  Future<void> forget(Set<String> paths) async {
    final cur = current;
    if (cur != null && paths.contains(cur.path)) await stop();
    queue.removeWhere((t) => paths.contains(t.path));
    _unshuffled?.removeWhere((t) => paths.contains(t.path));
    index.value = cur == null || paths.contains(cur.path) ? (queue.isEmpty ? -1 : 0) : queue.indexOf(cur);
    _persist();
  }

  // ------------------------------------------------------------------ A–B loop

  void setLoopA([Duration? at]) {
    loopA.value = at ?? position.value;
    if (loopB.value != null && loopB.value! <= loopA.value!) loopB.value = null;
    _ensureMode();
  }

  void setLoopB([Duration? at]) {
    final b = at ?? position.value;
    if (loopA.value == null || b <= loopA.value!) return;
    loopB.value = b;
    _ensureMode();
    seek(loopA.value!);
  }

  void clearLoop() {
    loopA.value = null;
    loopB.value = null;
  }

  /// Loop from share [a] to share [b] of the song (dragged on the waveform).
  void setLoopShares(double a, double b) {
    final ms = length.value.inMilliseconds;
    if (ms <= 0) return;
    loopA.value = Duration(milliseconds: (ms * a.clamp(0.0, 1.0)).round());
    loopB.value = Duration(milliseconds: (ms * b.clamp(0.0, 1.0)).round());
    if (loopB.value! - loopA.value! < const Duration(milliseconds: 200)) loopB.value = null;
    _ensureMode();
  }

  LoadMode _wantedMode(MusicTrack t) => loopOn && t.extension == 'mp3' ? LoadMode.memory : LoadMode.disk;

  /// Opens the song again in memory (or back on disk) when the loop needs it, at the same place.
  Future<void> _ensureMode() async {
    final t = current;
    if (t == null || _src == null || _wantedMode(t) == _mode) return;
    final was = playing.value;
    final at = position.value;
    final token = ++_token;
    await _release();
    position.value = at;
    try {
      await _load(t, token, mode: _wantedMode(t));
      if (token == _token && was) await play();
    } catch (_) {}
  }

  // ------------------------------------------------------------------ inside

  Future<void> _release() async {
    _ticker?.cancel();
    _ticker = null;
    final h = _h;
    _h = null;
    if (h != null) {
      try {
        await _sl.stop(h);
      } catch (_) {}
    }
    final src = _src;
    _src = null;
    _srcPath = null;
    if (src != null) {
      try {
        await _sl.disposeSource(src);
      } catch (_) {}
    }
    playing.value = false;
  }

  void _startTicker() {
    _ticker?.cancel();
    _ticker = Timer.periodic(const Duration(milliseconds: 20), (_) => _tick());
  }

  void _tick() {
    final h = _h;
    if (h == null) return;
    if (!_sl.getIsValidVoiceHandle(h)) {
      _ended();
      return;
    }
    if (!playing.value) return;
    final pos = _sl.getPosition(h);
    position.value = pos;
    final a = loopA.value, b = loopB.value;
    if (a != null && b != null && pos >= b - const Duration(milliseconds: 15)) _sl.seek(h, a);
  }

  /// The song reached its end.
  Future<void> _ended() async {
    _ticker?.cancel();
    _ticker = null;
    _h = null;
    position.value = length.value;
    if (repeat.value == MusicRepeat.one) {
      position.value = Duration.zero;
      try {
        await play();
        return;
      } catch (_) {}
    }
    var i = index.value + 1;
    if (i >= queue.length && repeat.value == MusicRepeat.all) i = 0;
    if (i >= queue.length || !await _openPlayable(i)) {
      playing.value = false;
      position.value = Duration.zero;
      _persist();
    }
  }

  /// Opens song [i], or the first after it that opens: a song that cannot be played (moved,
  /// deleted, damaged) is skipped instead of stopping the music. False when none would open.
  Future<bool> _openPlayable(int i) async {
    for (var n = 0; n < queue.length; n++) {
      final at = (i + n) % queue.length;
      if (at < i && repeat.value != MusicRepeat.all) return false;
      try {
        await _open(at);
        return true;
      } catch (_) {
        QsToast.show('Skipped "${queue[at].title}": it could not be played', icon: Icons.error_outline, color: Qs.orange);
      }
    }
    return false;
  }

  @override
  void onClose() {
    _persistTimer?.cancel();
    _release();
    super.onClose();
  }
}
