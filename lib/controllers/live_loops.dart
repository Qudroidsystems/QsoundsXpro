import 'dart:async';

import 'package:get/get.dart';
import 'package:get_storage/get_storage.dart';

import '../audio/audio_engine.dart';
import '../audio/keys/keys_service.dart';
import '../audio/pattern.dart';
import '../audio/stem_player.dart';
import '../services/crash_log.dart';
import '../services/midi_input.dart';
import '../services/stems_service.dart';
import '../ui/toast.dart';
import 'player.dart';

/// One cell of the Live Loops grid: a drum pattern, or a section of a song's stems.
class LoopCell {
  LoopCell.pattern(Map<String, dynamic> this.pattern, {required this.name, this.repeats = 0})
      : songId = null,
        start = null,
        end = null;

  LoopCell.song({required String this.songId, required double this.start, required double this.end, required this.name, this.repeats = 0})
      : pattern = null;

  final Map<String, dynamic>? pattern;
  final String? songId;
  final double? start; // share of the song
  final double? end;
  String name;

  /// Plays this many times, then the lane moves on to the next cell (0 = until changed).
  int repeats;

  bool get isPattern => pattern != null;

  DrumPattern toPattern() => DrumPattern.fromJson(pattern!);

  Map<String, dynamic> toJson() => {
        'name': name,
        'repeats': repeats,
        if (pattern != null) 'pattern': pattern,
        if (songId != null) ...{'song': songId, 'start': start, 'end': end},
      };

  static LoopCell? fromJson(Map j) {
    try {
      if (j['pattern'] is Map) {
        return LoopCell.pattern(Map<String, dynamic>.from(j['pattern'] as Map), name: '${j['name'] ?? 'Groove'}', repeats: (j['repeats'] as int?) ?? 0);
      }
      if (j['song'] != null) {
        return LoopCell.song(
          songId: '${j['song']}',
          start: (j['start'] as num).toDouble(),
          end: (j['end'] as num).toDouble(),
          name: '${j['name'] ?? 'Section'}',
          repeats: (j['repeats'] as int?) ?? 0,
        );
      }
    } catch (_) {}
    return null;
  }
}

/// Live Loops: a grid of grooves and song sections launched live, like a pad controller.
///
/// Two lanes: drums (one pattern at a time, on the audio engine) and song (one section of a
/// song's stems at a time). Columns are scenes — Intro, Verse, Chorus… — launched together.
/// Launches wait for the next bar (or beat) so the band never drops a beat.
class LiveLoops extends GetxService {
  static LiveLoops get to => Get.find();

  static const lanes = 2; // 0 drums, 1 song
  static const laneNames = ['Drums', 'Song'];
  static const columns = 8;

  final _box = GetStorage();

  /// cells[lane][column]
  final List<List<LoopCell?>> cells = List.generate(lanes, (_) => List<LoopCell?>.filled(columns, null));
  final RxList<String> sceneNames = <String>['Intro', 'Verse', 'Pre-chorus', 'Chorus', 'Bridge', 'Break', 'Fill', 'Outro'].obs;

  /// The keyboard set each scene switches to (KeysService sets), or null.
  final RxList<String?> sceneKeys = List<String?>.filled(8, null, growable: true).obs;

  /// The column playing in each lane (-1 = none) and the one waiting for the bar line.
  final RxList<int> playing = <int>[-1, -1].obs;
  final RxList<int> queued = <int>[-1, -1].obs;

  /// When launches happen: 'bar', '2bars', 'beat' or 'now'.
  final RxString quantize = 'bar'.obs;

  /// Bumped on every change to the grid.
  final RxInt version = 0.obs;

  final List<Timer?> _timers = [null, null];
  int _loopsInCell = 0;
  Worker? _loopWatch, _playWatch;
  StreamSubscription<MidiNote>? _midi;

  Future<LiveLoops> start() async {
    final j = _box.read<Map>('live_loops');
    if (j != null) {
      final grid = j['cells'] as List? ?? const [];
      for (var l = 0; l < lanes && l < grid.length; l++) {
        final row = grid[l] as List? ?? const [];
        for (var c = 0; c < columns && c < row.length; c++) {
          final m = row[c];
          cells[l][c] = m is Map ? LoopCell.fromJson(m) : null;
        }
      }
      final names = (j['scenes'] as List?)?.map((e) => '$e').toList();
      if (names != null && names.length == columns) sceneNames.assignAll(names);
      quantize.value = '${j['quantize'] ?? 'bar'}';
      final keys = j['keys'] as List?;
      if (keys != null && keys.length == columns) sceneKeys.assignAll(keys.map((e) => e == null ? null : '$e'));
    }
    _loopWatch = ever<int>(AudioEngine.to.loopsDone, (_) => _onDrumLoop());
    // Something else took over the engine or the stem player: the lane is no longer playing.
    _playWatch = ever<String>(Player.to.playingItem, (id) {
      if (playing[0] >= 0 && !id.startsWith('live:')) playing[0] = -1;
    });
    _midi = MidiInput.to.notes.listen(_onNote);
    return this;
  }

  void _save() {
    _box.write('live_loops', {
      'cells': [
        for (final row in cells) [for (final c in row) c?.toJson()],
      ],
      'scenes': sceneNames.toList(),
      'quantize': quantize.value,
      'keys': sceneKeys.toList(),
    });
    version.value++;
  }

  // ------------------------------------------------------------------ editing

  void put(int lane, int col, LoopCell? cell) {
    if (lane == 0 && cell != null && !cell.isPattern) return;
    if (lane == 1 && cell != null && cell.isPattern) return;
    cells[lane][col] = cell;
    if (cell == null && playing[lane] == col) unawaited(stopLane(lane));
    _save();
  }

  void rename(int lane, int col, String name) {
    final c = cells[lane][col];
    if (c == null || name.trim().isEmpty) return;
    c.name = name.trim();
    _save();
  }

  void setRepeats(int lane, int col, int repeats) {
    final c = cells[lane][col];
    if (c == null) return;
    c.repeats = repeats.clamp(0, 64);
    _save();
  }

  void renameScene(int col, String name) {
    if (name.trim().isEmpty) return;
    sceneNames[col] = name.trim();
    _save();
  }

  void setSceneKeys(int col, String? set) {
    sceneKeys[col] = set;
    _save();
  }

  void setQuantize(String q) {
    quantize.value = q;
    _save();
  }

  /// Copies a cell to another place in the same lane.
  void copy(int lane, int from, int to) {
    final c = cells[lane][from];
    if (c == null) return;
    cells[lane][to] = LoopCell.fromJson(c.toJson());
    _save();
  }

  // ------------------------------------------------------------------ launching

  /// Steps to wait for: one bar, two bars or a beat of what the drums play now.
  int? _boundarySteps() {
    final p = Player.to.pattern;
    if (p == null || !Player.to.isPlaying) return null;
    return switch (quantize.value) {
      'beat' => p.stepsPerBeat,
      '2bars' => p.stepsPerBar * 2,
      'now' => null,
      _ => p.stepsPerBar,
    };
  }

  Duration _wait() {
    final steps = _boundarySteps();
    if (steps == null) return Duration.zero;
    final d = AudioEngine.to.timeToNext(steps) ?? Duration.zero;
    // Start the swap a little early: rendering and loading take a few ms.
    return d > const Duration(milliseconds: 40) ? d - const Duration(milliseconds: 25) : Duration.zero;
  }

  /// Tap on a cell: launch it (on the next bar), or stop it if it is playing.
  Future<void> tap(int lane, int col) async {
    if (playing[lane] == col && queued[lane] < 0) return stopLane(lane);
    await launch(lane, col);
  }

  Future<void> launch(int lane, int col) async {
    final cell = cells[lane][col];
    if (cell == null) return;
    _timers[lane]?.cancel();
    queued[lane] = col;
    final wait = _wait();
    if (wait == Duration.zero) return _start(lane, col);
    _timers[lane] = Timer(wait, () => _start(lane, col));
  }

  /// Launches every lane's cell in a column.
  Future<void> launchScene(int col) async {
    final keys = sceneKeys[col];
    if (keys != null && Get.isRegistered<KeysService>()) unawaited(KeysService.to.recall(keys));
    for (var l = 0; l < lanes; l++) {
      if (cells[l][col] != null) {
        await launch(l, col);
      } else if (playing[l] >= 0) {
        await stopLane(l);
      }
    }
  }

  Future<void> _start(int lane, int col) async {
    final cell = cells[lane][col];
    queued[lane] = -1;
    if (cell == null) return;
    try {
      if (lane == 0) {
        await Player.to.launchPattern(cell.toPattern(), itemId: 'live:$col', itemName: 'Live Loops · ${cell.name}');
      } else {
        await _startSong(cell);
      }
      playing[lane] = col;
      if (lane == 0) _loopsInCell = 0;
    } catch (e, s) {
      CrashLog.error(e, s, where: 'live loops launch');
      QsToast.error(e);
    }
  }

  Future<void> _startSong(LoopCell cell) async {
    final sp = StemPlayer.to;
    if (sp.song.value?.id != cell.songId) {
      final song = StemsService.to.songs.where((s) => s.id == cell.songId).firstOrNull;
      if (song == null || !song.ready) throw 'That song is no longer on this device.';
      await sp.load(song);
    }
    sp.setLoop(cell.start, cell.end);
    sp.seekTo(cell.start ?? 0);
    if (!sp.playing.value) await sp.play();
  }

  Future<void> stopLane(int lane) async {
    _timers[lane]?.cancel();
    queued[lane] = -1;
    if (playing[lane] < 0) return;
    playing[lane] = -1;
    if (lane == 0) {
      if (Player.to.playingItem.value.startsWith('live:')) await Player.to.stop();
    } else {
      await StemPlayer.to.pause();
    }
  }

  Future<void> stopAll() async {
    for (var l = 0; l < lanes; l++) {
      await stopLane(l);
    }
  }

  /// Follow actions: a drum cell with repeats moves on to the next filled cell when done.
  void _onDrumLoop() {
    final col = playing[0];
    if (col < 0 || queued[0] >= 0) return;
    final cell = cells[0][col];
    if (cell == null || cell.repeats == 0) return;
    _loopsInCell++;
    if (_loopsInCell < cell.repeats) return;
    for (var k = 1; k <= columns; k++) {
      final next = (col + k) % columns;
      if (cells[0][next] != null) {
        // The loop just wrapped: we are on the bar line now.
        unawaited(_start(0, next));
        if (cells[1][next] != null && playing[1] >= 0) unawaited(_start(1, next));
        return;
      }
    }
  }

  /// Pads: notes 36–43 launch the drum lane's columns, 44–51 the song lane's (a 16-pad controller
  /// in its usual layout), when MIDI is set to Live Loops.
  void _onNote(MidiNote n) {
    final launch = n.role == 'loops' || (n.role == 'drums' && MidiInput.to.target.value == 'loops');
    if (!launch) return;
    final i = n.note - 36;
    if (i < 0 || i >= lanes * columns) return;
    unawaited(tap(i ~/ columns, i % columns));
  }

  @override
  void onClose() {
    _loopWatch?.dispose();
    _playWatch?.dispose();
    _midi?.cancel();
    for (final t in _timers) {
      t?.cancel();
    }
    super.onClose();
  }
}
