import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_soloud/flutter_soloud.dart';
import 'package:get/get.dart';
import 'package:get_storage/get_storage.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import '../audio/keys/keys_fx.dart';
import '../audio/multitrack/ms_dsp.dart';
import '../audio/multitrack/ms_model.dart';
import '../audio/multitrack/ms_native.dart';
import '../audio/multitrack/ms_vst.dart';
import '../audio/music_player.dart';
import '../audio/pattern.dart';
import '../audio/recorder.dart';
import '../audio/sample_player.dart';
import '../audio/stem_player.dart';
import '../audio/wav.dart';
import '../audio/wav_reader.dart';
import '../services/crash_log.dart';
import 'player.dart';

/// The Record Studio: a multitrack recorder. Arm a track, record over the others with a click and
/// a count-in, keep every take, move and trim clips, mix with effects and export a WAV.
///
/// Every track is mixed in Dart (see [MsDsp]) and played as its own SoLoud voice, all started
/// together in a voice group, so volume, pan, mute and solo change live while playing.
///
/// On computers with the recording engine (native/qsrec, see [MsNative]) several tracks record at
/// once from an interface's inputs, the player can hear themself through the effects, and the song
/// plays from that engine while recording. Elsewhere one track records with the `record` package.
class RecordStudio extends GetxService {
  RecordStudio({MsEngine? engine, MsFxHost? plugins}) : engine = engine ?? MsNative.instance {
    final host = plugins ?? MsVst3.instance;
    if (host != null) rack = MsRack(host, folder: _dir, onChanged: _pluginTurned, onProblem: (m) => problem.value = m);
  }

  /// The tracks' effect plug-ins, where they can be used (Mac and Windows with native/qsvst3).
  MsRack? rack;

  /// The native recording engine, where there is one.
  final MsEngine? engine;

  static RecordStudio get to => Get.find();

  static const rate = MsProject.rate;

  final _box = GetStorage();
  final AudioRecorder _rec = AudioRecorder();
  final SoLoud _sl = SoLoud.instance;

  late MsProject p;

  /// Bumped on every change: the screen redraws from it.
  final RxInt version = 0.obs;

  /// The saved songs: id and name.
  final RxList<(String, String)> songs = <(String, String)>[].obs;

  final RxnString selectedTrack = RxnString();
  final RxnString selectedClip = RxnString();

  /// The tracks to record on: one, or several with the native engine and an interface.
  final RxList<String> armed = <String>[].obs;

  final RxBool playing = false.obs;
  final RxBool recording = false.obs;

  /// True while tracks are being mixed before playing or exporting.
  final RxBool busy = false.obs;

  /// The playhead on the timeline (samples). Negative during the count-in.
  final RxInt playhead = 0.obs;

  /// Input level 0–1 of each armed track, while recording or hearing the input.
  final RxMap<String, double> levels = <String, double>{}.obs;

  /// Hear the armed tracks' inputs through their effects (native engine).
  final RxBool monitor = false.obs;

  /// How many channels the chosen input has.
  final RxInt inputChannels = 1.obs;

  /// True while the delay of the input and output is being measured.
  final RxBool measuring = false.obs;

  /// Where the takes being recorded started, and their outlines so far, by track.
  final RxInt recFrom = 0.obs;

  /// Where they end by themselves (punch out), or null.
  final RxnInt recTo = RxnInt();

  /// Where the song started rolling for them.
  int _rollFrom = 0;
  final Map<String, List<double>> livePeaks = {};

  final RxList<InputDevice> inputs = <InputDevice>[].obs;
  final Rxn<InputDevice> input = Rxn<InputDevice>();

  /// Decoded takes and their outlines (one peak per [peakEvery] samples).
  final Map<String, Float32List> _audio = {};
  final Map<String, Float32List> peaks = {};
  static const peakEvery = 256;

  /// Each track's mixed audio, with the key it was made from.
  final Map<String, (String, MsSound)> _mixed = {};

  final List<String> _undo = [];
  final List<String> _redo = [];

  // Playback
  final List<(String, SoundHandle)> _voices = [];
  final List<AudioSource> _sources = [];
  SoundHandle? _group;
  Timer? _tick;
  Timer? _restart;
  final Stopwatch _clock = Stopwatch();
  int _playFrom = 0;
  int _countIn = 0;
  int _playEnd = 0;

  /// Bumped whenever playing starts or stops: a start still being prepared sees it and gives up.
  int _playRun = 0;
  bool _preparing = false;

  // Recording
  DateTime _recWall = DateTime.now();
  DateTime? _playWall; // null until the song rolls
  bool _startingRec = false;

  /// The tracks being recorded on and their files: they can't be disarmed or deleted until the
  /// takes are in.
  final Map<String, String> _recFiles = {};
  StreamSubscription? _amp;

  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;

  MsTrack? track(String? id) => id == null ? null : p.tracks.where((t) => t.id == id).firstOrNull;

  (MsTrack, MsClip)? clip(String? id) {
    if (id == null) return null;
    for (final t in p.tracks) {
      for (final c in t.clips) {
        if (c.id == id) return (t, c);
      }
    }
    return null;
  }

  Future<RecordStudio> start() async {
    final list = _box.read<List>('rs_songs') ?? const [];
    songs.assignAll([for (final j in list) if (j is Map) ('${j['id']}', '${j['name']}')]);
    final cur = _box.read<String>('rs_current');
    final saved = cur == null ? null : _box.read<Map>('rs_song_$cur');
    p = saved != null ? MsProject.fromJson(saved) : _blank('My song');
    if (saved == null) _save();
    _afterOpen();
    unawaited(refreshInputs());
    return this;
  }

  MsProject _blank(String name) {
    final s = MsProject(id: DrumPattern.newId(), name: name, bpm: 100);
    for (var i = 0; i < 2; i++) {
      s.tracks.add(MsTrack(id: DrumPattern.newId(), name: 'Track ${i + 1}', color: i));
    }
    return s;
  }

  void _afterOpen() {
    _undo.clear();
    _redo.clear();
    _mixed.clear();
    selectedClip.value = null;
    selectedTrack.value = p.tracks.firstOrNull?.id;
    armed.assignAll([?p.tracks.firstOrNull?.id]);
    _keepPlugins();
    unawaited(_syncEngine());
    playhead.value = 0;
    version.value++;
    unawaited(_loadTakes());
  }

  Future<void> _loadTakes() async {
    for (final t in p.takes) {
      await _audioOf(t);
    }
    version.value++;
  }

  Future<Float32List?> _audioOf(MsTake t) async {
    final have = _audio[t.id];
    if (have != null) return have;
    final f = File(t.path);
    if (!f.existsSync()) return null;
    try {
      final bytes = await f.readAsBytes();
      final info = WavReader.info(bytes);
      var mono = WavReader.mono(bytes) ?? Float32List(0);
      if (info != null && info.sampleRate != rate) mono = WavReader.resample(mono, info.sampleRate, rate);
      _audio[t.id] = mono;
      peaks[t.id] = MsDsp.peaks(mono, per: peakEvery);
      return mono;
    } catch (e, s) {
      CrashLog.error(e, s, where: 'record studio take');
      return null;
    }
  }

  Future<Directory> _dir() async {
    final d = Directory('${(await getApplicationSupportDirectory()).path}${Platform.pathSeparator}record_studio${Platform.pathSeparator}${p.id}');
    await d.create(recursive: true);
    return d;
  }

  void _save() {
    _box.write('rs_song_${p.id}', p.toJson());
    _box.write('rs_current', p.id);
    final i = songs.indexWhere((s) => s.$1 == p.id);
    if (i < 0) {
      songs.insert(0, (p.id, p.name));
    } else if (songs[i].$2 != p.name) {
      songs[i] = (p.id, p.name);
    }
    _box.write('rs_songs', [for (final s in songs) {'id': s.$1, 'name': s.$2}]);
  }

  // ------------------------------------------------------------------ changes and undo

  /// Makes a change that can be undone.
  void edit(void Function() change) {
    _undo.add(jsonEncode(p.toJson()));
    if (_undo.length > 60) _undo.removeAt(0);
    _redo.clear();
    change();
    _changed();
  }

  /// Starts a drag (move, trim): one undo step for the whole gesture; see [dragging] and [endDrag].
  void beginDrag() {
    _undo.add(jsonEncode(p.toJson()));
    if (_undo.length > 60) _undo.removeAt(0);
    _redo.clear();
  }

  void dragging() => version.value++;

  void endDrag() => _changed();

  void _changed({bool remix = true}) {
    _save();
    _keepPlugins();
    version.value++;
    if (remix && playing.value && !recording.value) {
      _restart?.cancel();
      _restart = Timer(const Duration(milliseconds: 250), () => play(from: playhead.value));
    }
  }

  void undo() {
    if (_undo.isEmpty || recording.value) return;
    _redo.add(jsonEncode(p.toJson()));
    p = MsProject.fromJson(jsonDecode(_undo.removeLast()) as Map);
    _fixSelection();
    _changed();
  }

  void redo() {
    if (_redo.isEmpty || recording.value) return;
    _undo.add(jsonEncode(p.toJson()));
    p = MsProject.fromJson(jsonDecode(_redo.removeLast()) as Map);
    _fixSelection();
    _changed();
  }

  void _fixSelection() {
    if (track(selectedTrack.value) == null) selectedTrack.value = p.tracks.firstOrNull?.id;
    armed.removeWhere((id) => track(id) == null);
    unawaited(_syncEngine());
    if (clip(selectedClip.value) == null) selectedClip.value = null;
  }

  // ------------------------------------------------------------------ songs

  Future<void> newSong(String name) async {
    await stop();
    p = _blank(name.trim().isEmpty ? 'Song ${songs.length + 1}' : name.trim());
    _save();
    _afterOpen();
  }

  Future<void> openSong(String id) async {
    if (id == p.id) return;
    final j = _box.read<Map>('rs_song_$id');
    if (j == null) return;
    await stop();
    p = MsProject.fromJson(j);
    _save();
    _afterOpen();
  }

  void renameSong(String name) {
    if (name.trim().isEmpty) return;
    p.name = name.trim();
    _changed(remix: false);
  }

  /// Deletes the song now open, its recordings too, and opens another (or a new one).
  Future<void> deleteSong() async {
    await stop();
    final id = p.id;
    try {
      final d = await _dir();
      if (d.existsSync()) await d.delete(recursive: true);
    } catch (_) {}
    _box.remove('rs_song_$id');
    songs.removeWhere((s) => s.$1 == id);
    _box.write('rs_songs', [for (final s in songs) {'id': s.$1, 'name': s.$2}]);
    for (final t in p.takes) {
      _audio.remove(t.id);
      peaks.remove(t.id);
    }
    final next = songs.firstOrNull;
    final j = next == null ? null : _box.read<Map>('rs_song_${next.$1}');
    p = j != null ? MsProject.fromJson(j) : _blank('My song');
    _save();
    _afterOpen();
  }

  void setBpm(double v) => edit(() => p.bpm = v.clamp(30, 300).roundToDouble());

  void setBeatsPerBar(int v) => edit(() => p.beatsPerBar = v.clamp(1, 12));

  void setClick(bool on) {
    p.click = on;
    _changed();
  }

  void setClickVolume(double v) {
    p.clickVolume = v.clamp(0, 1);
    _changed(remix: false);
  }

  void setCountIn(int bars) {
    p.countInBars = bars.clamp(0, 4);
    _changed(remix: false);
  }

  void setSnap(bool on) {
    p.snap = on;
    _changed(remix: false);
  }

  void setLatency(double ms) {
    if (engine != null) {
      _box.write(_latencyKey, ms.clamp(-500, 500).roundToDouble());
      version.value++;
      return;
    }
    p.latencyMs = ms.clamp(-500, 500).roundToDouble();
    _changed(remix: false);
  }

  void setMaster(double v) {
    p.master = v.clamp(0, 1.5);
    _applyMix();
    _changed(remix: false);
  }

  // ------------------------------------------------------------------ tracks

  void addTrack() {
    if (p.tracks.length >= MsProject.maxTracks) return;
    final used = {for (final t in p.tracks) t.color};
    final color = List.generate(8, (i) => i).firstWhere((c) => !used.contains(c), orElse: () => p.tracks.length % 8);
    final t = MsTrack(id: DrumPattern.newId(), name: 'Track ${p.tracks.length + 1}', color: color);
    edit(() => p.tracks.add(t));
    selectedTrack.value = t.id;
  }

  void removeTrack(String id) {
    if (_recFiles.containsKey(id)) return;
    edit(() => p.tracks.removeWhere((t) => t.id == id));
    _mixed.remove(id);
    _fixSelection();
  }

  void renameTrack(String id, String name) {
    final t = track(id);
    if (t == null || name.trim().isEmpty) return;
    edit(() => t.name = name.trim());
  }

  void moveTrack(String id, int by) {
    final i = p.tracks.indexWhere((t) => t.id == id);
    final j = i + by;
    if (i < 0 || j < 0 || j >= p.tracks.length) return;
    edit(() => p.tracks.insert(j, p.tracks.removeAt(i)));
  }

  void arm(String id) {
    if (_recFiles.isNotEmpty || _startingRec) return;
    final t = track(id);
    if (t == null) return;
    if (armed.contains(id)) {
      armed.remove(id);
    } else if (!canArmSeveral) {
      armed.assignAll([id]);
    } else {
      // An input of its own, if another armed track already records this one.
      final taken = {for (final a in armed) track(a)?.input};
      if (taken.contains(t.input) || t.input >= inputChannels.value) {
        t.input = List.generate(inputChannels.value, (i) => i).firstWhere((i) => !taken.contains(i), orElse: () => 0);
        _changed(remix: false);
      }
      armed.add(id);
    }
    unawaited(_syncEngine());
  }

  bool isArmed(String id) => armed.contains(id);

  /// Several tracks can record at once: an interface with more than one input.
  bool get canArmSeveral => engine != null && inputChannels.value > 1;

  /// Chooses which channel of the input a track records.
  void setTrackInput(String id, int channel) {
    if (_recFiles.isNotEmpty) return;
    track(id)?.input = max(0, channel);
    _changed(remix: false);
    unawaited(_syncEngine());
  }

  // ------------------------------------------------------------------ plug-ins

  void _keepPlugins() => unawaited(rack?.keep({for (final t in p.tracks) for (final x in t.plugins) x.id}));

  (MsTrack, MsPlugin)? _plugin(String id) {
    for (final t in p.tracks) {
      for (final x in t.plugins) {
        if (x.id == id) return (t, x);
      }
    }
    return null;
  }

  void addPlugin(String trackId, {required String path, required String classId, required String name, String vendor = ''}) {
    final t = track(trackId);
    if (t == null || rack == null) return;
    edit(() => t.plugins.add(MsPlugin(id: DrumPattern.newId(), path: path, classId: classId, name: name, vendor: vendor)));
  }

  void removePlugin(String id) {
    final x = _plugin(id);
    if (x != null) edit(() => x.$1.plugins.remove(x.$2));
  }

  void togglePlugin(String id) {
    final x = _plugin(id);
    if (x != null) edit(() => x.$2.on = !x.$2.on);
  }

  /// Moves a plug-in one place earlier in its track's chain.
  void raisePlugin(String id) {
    final x = _plugin(id);
    final i = x == null ? 0 : x.$1.plugins.indexOf(x.$2);
    if (x != null && i > 0) edit(() => x.$1.plugins.insert(i - 1, x.$1.plugins.removeAt(i)));
  }

  /// Opens the plug-in's own window. What is changed there is heard after a moment.
  Future<void> openPlugin(String id) async {
    final x = _plugin(id);
    if (x != null) await rack?.openEditor(x.$2, '${x.$2.name} · ${x.$1.name}');
  }

  void _pluginTurned(String id, String state) {
    final x = _plugin(id);
    if (x != null) edit(() => x.$2.state = state);
  }

  // ------------------------------------------------------------------ punch in and out

  /// Turns punch in/out on or off. The first time, it goes around the selected clip, or the bar
  /// at the playhead.
  void togglePunch() {
    if (recording.value || _startingRec) return;
    if (!p.punch && p.punchOut <= p.punchIn) {
      final c = clip(selectedClip.value)?.$2;
      final bar = max(0, playhead.value) ~/ p.samplesPerBar * p.samplesPerBar;
      p.punchIn = c?.start ?? bar;
      p.punchOut = c?.end ?? bar + p.samplesPerBar;
    }
    p.punch = !p.punch;
    _changed(remix: false);
  }

  /// Punch in and out at the selected clip's edges.
  void punchClip() {
    final c = clip(selectedClip.value)?.$2;
    if (c == null || recording.value || _startingRec) return;
    setPunch(c.start, c.end);
    p.punch = true;
    _changed(remix: false);
  }

  static const _minPunch = rate ~/ 4;

  /// Moves the punch points (at least a quarter of a second apart); [done] at the end of a drag.
  void setPunch(int from, int to, {bool done = false}) {
    if (recording.value || _startingRec) return;
    p.punchIn = max(0, from);
    p.punchOut = max(p.punchIn + _minPunch, to);
    done ? _changed(remix: false) : version.value++;
  }

  /// Where recording rolls from: the playhead, or a bar before the punch in if it is past that.
  int _startOfRecording() {
    final at = max(0, playhead.value);
    if (!p.punch) return at;
    return at < p.punchIn ? at : max(0, p.punchIn - p.samplesPerBar);
  }

  /// The clip of a take of [length] samples whose sample [lead] goes with the roll's first; null
  /// when nothing (much) was recorded.
  MsClip? _clipOfTake(String takeId, int length, int lead) {
    final start = recFrom.value, end = recTo.value;
    final offset = max(0, lead) + start - _rollFrom;
    var n = length - offset;
    if (end != null) n = min(n, end - start);
    if (n < rate ~/ 10) return null;
    return MsClip(id: DrumPattern.newId(), takeId: takeId, start: start, offset: offset, length: n, fadeIn: 64, fadeOut: 64);
  }

  /// True once everything up to the punch out must be in the file, whatever the delay.
  bool get _punchedOut {
    final end = recTo.value;
    return end != null && playhead.value > end + (max(0.0, latencyMs) * rate / 1000).round() + rate ~/ 4;
  }

  /// [m] without what is being replaced, for a track recorded on with punch in and out.
  MsSound _underPunch(String trackId, MsSound m) {
    final from = recFrom.value, to = recTo.value;
    if (to == null || !_recFiles.containsKey(trackId) || m.length <= from) return m;
    Float32List cut(Float32List x) {
      final y = Float32List.fromList(x);
      const fade = 256;
      for (var i = max(0, from - fade); i < min(y.length, to + fade); i++) {
        y[i] *= i < from ? (from - i) / fade : (i < to ? 0 : (i - to) / fade);
      }
      return y;
    }

    return MsSound(cut(m.left), m.right == null ? null : cut(m.right!));
  }

  void selectTrack(String id) => selectedTrack.value = id;

  void setVolume(String id, double v) {
    track(id)?.volume = v.clamp(0, 1.5);
    _applyMix();
    _changed(remix: false);
  }

  void setPan(String id, double v) {
    track(id)?.pan = v.clamp(-1, 1);
    _applyMix();
    _changed(remix: false);
  }

  void toggleMute(String id) {
    final t = track(id);
    if (t == null) return;
    t.mute = !t.mute;
    _applyMix();
    _changed(remix: false);
  }

  void toggleSolo(String id) {
    final t = track(id);
    if (t == null) return;
    t.solo = !t.solo;
    _applyMix();
    _changed(remix: false);
  }

  void setFx(String id, KeysFx fx) {
    final t = track(id);
    if (t == null) return;
    edit(() => t.fx = fx.copy());
    unawaited(_syncEngine());
  }

  double effectiveVolume(MsTrack t) {
    final anySolo = p.tracks.any((x) => x.solo);
    if (t.mute || (anySolo && !t.solo)) return 0;
    return t.volume * p.master;
  }

  // ------------------------------------------------------------------ clips

  void selectClip(String? id) {
    selectedClip.value = id;
    final c = clip(id);
    if (c != null) selectedTrack.value = c.$1.id;
  }

  /// [at] moved to the nearest beat when snapping is on.
  int snap(int at) {
    if (!p.snap) return at;
    final b = p.samplesPerBeat;
    return (at / b).round() * b;
  }

  /// Moves a clip (during a drag) to [start], and to another track if [toTrack] is given.
  void moveClip(String id, int start, {String? toTrack}) {
    final tc = clip(id);
    if (tc == null) return;
    final (t, c) = tc;
    final delta = max(0, start) - c.start;
    c.start += delta;
    for (final a in c.alts) {
      a.start += delta;
    }
    if (toTrack != null && toTrack != t.id) {
      final dest = track(toTrack);
      if (dest != null) {
        t.clips.remove(c);
        dest.clips.add(c);
        selectedTrack.value = dest.id;
      }
    }
    dragging();
  }

  /// Moves the clip's left edge to [at] (the audio stays where it is).
  void trimStart(String id, int at) {
    final tc = clip(id);
    if (tc == null) return;
    final c = tc.$2;
    final take = p.take(c.takeId);
    final minAt = c.start - c.offset; // can't go before the take's first sample
    final maxAt = c.end - rate ~/ 50;
    if (maxAt < max(0, minAt)) return;
    final a = at.clamp(max(0, minAt), maxAt).toInt();
    final d = a - c.start;
    c.start = a;
    c.offset += d;
    c.length -= d;
    if (take != null) c.length = min(c.length, take.length - c.offset);
    dragging();
  }

  /// Moves the clip's right edge to [at].
  void trimEnd(String id, int at) {
    final tc = clip(id);
    if (tc == null) return;
    final c = tc.$2;
    final take = p.take(c.takeId);
    final maxLen = take == null ? c.length : take.length - c.offset;
    c.length = (at - c.start).clamp(rate ~/ 50, max(rate ~/ 50, maxLen));
    dragging();
  }

  /// Cuts the clip in two at the playhead.
  void splitAtPlayhead() {
    final tc = clip(selectedClip.value);
    if (tc == null) return;
    final (t, c) = tc;
    final at = playhead.value;
    if (at <= c.start + 64 || at >= c.end - 64) return;
    edit(() {
      final right = c.copy(id: DrumPattern.newId())
        ..alts.clear()
        ..start = at
        ..offset = c.offset + (at - c.start)
        ..length = c.end - at
        ..fadeIn = 64;
      c.length = at - c.start;
      c.fadeOut = 64;
      t.clips.insert(t.clips.indexOf(c) + 1, right);
    });
  }

  void duplicateClip() {
    final tc = clip(selectedClip.value);
    if (tc == null) return;
    final (t, c) = tc;
    final d = c.copy(id: DrumPattern.newId())
      ..alts.clear()
      ..start = c.end;
    edit(() => t.clips.add(d));
    selectedClip.value = d.id;
  }

  void deleteClip() {
    final tc = clip(selectedClip.value);
    if (tc == null) return;
    edit(() => tc.$1.clips.remove(tc.$2));
    selectedClip.value = null;
  }

  void setClipGain(double g) {
    final tc = clip(selectedClip.value);
    if (tc == null) return;
    edit(() => tc.$2.gain = g.clamp(0, 4));
  }

  /// Fades in or out over [seconds] (0 = none).
  void setFade({required bool fadeIn, required double seconds}) {
    final tc = clip(selectedClip.value);
    if (tc == null) return;
    final c = tc.$2;
    final n = (seconds * rate).round().clamp(0, c.length ~/ 2);
    edit(() => fadeIn ? c.fadeIn = n : c.fadeOut = n);
  }

  /// Puts take [i] of the clip's other takes in its place.
  void useAlt(int i) {
    final tc = clip(selectedClip.value);
    if (tc == null || i < 0 || i >= tc.$2.alts.length) return;
    final (t, c) = tc;
    edit(() {
      final alt = c.alts.removeAt(i);
      final rest = [...c.alts];
      c.alts.clear();
      alt.alts
        ..clear()
        ..addAll([c, ...rest]);
      t.clips[t.clips.indexOf(c)] = alt;
      selectedClip.value = alt.id;
    });
  }

  String takeName(MsClip c) => p.take(c.takeId)?.name ?? 'Take';

  /// The clip's audio (gain and fades applied), e.g. to open in the Recorder's editor.
  Future<Float32List?> clipAudio(String id) async {
    final tc = clip(id);
    if (tc == null) return null;
    final c = tc.$2;
    final take = p.take(c.takeId);
    if (take == null) return null;
    final a = await _audioOf(take);
    if (a == null) return null;
    final one = c.copy()..start = 0;
    return MsDsp.layClips([one], {c.takeId: a}, c.length);
  }

  /// Opens the selected clip in the Recorder (cut, fade, Flex, timing check...).
  Future<bool> openInEditor() async {
    final tc = clip(selectedClip.value);
    if (tc == null) return false;
    final a = await clipAudio(tc.$2.id);
    if (a == null) return false;
    await stop();
    await RecorderService.to.addTake(a, '${p.name} · ${tc.$1.name}', bpm: p.bpm);
    return true;
  }

  /// Places [c] on [t]: what it covers of the clips there becomes its other takes (punch-in).
  void _place(MsTrack t, MsClip c) {
    for (final o in List.of(t.clips)) {
      if (o.end <= c.start || o.start >= c.end) continue;
      t.clips.remove(o);
      if (o.start < c.start) {
        t.clips.add(o.copy(id: DrumPattern.newId())
          ..alts.clear()
          ..length = c.start - o.start
          ..fadeOut = 64);
      }
      if (o.end > c.end) {
        final cut = c.end - o.start;
        t.clips.add(o.copy(id: DrumPattern.newId())
          ..alts.clear()
          ..start = c.end
          ..offset = o.offset + cut
          ..length = o.end - c.end
          ..fadeIn = 64);
      }
      final a = max(o.start, c.start), b = min(o.end, c.end);
      c.alts.add(o.copy(id: DrumPattern.newId())
        ..alts.clear()
        ..start = a
        ..offset = o.offset + (a - o.start)
        ..length = b - a);
      // Takes the covered clip itself had stay available too.
      for (final x in o.alts) {
        if (x.end > c.start && x.start < c.end) c.alts.add(x.copy()..alts.clear());
      }
    }
    t.clips.add(c);
    t.clips.sort((a, b) => a.start.compareTo(b.start));
  }

  // ------------------------------------------------------------------ importing

  /// Adds an audio file as a clip at the playhead on the selected track (WAV read directly;
  /// other formats decoded by the audio engine).
  Future<void> importFile(String path) async {
    var t = track(selectedTrack.value);
    if (t == null) {
      addTrack();
      t = track(selectedTrack.value);
      if (t == null) return;
    }
    Float32List mono;
    if (path.toLowerCase().endsWith('.wav')) {
      final bytes = await File(path).readAsBytes();
      final info = WavReader.info(bytes);
      mono = WavReader.mono(bytes) ?? Float32List(0);
      if (info != null && info.sampleRate != rate) mono = WavReader.resample(mono, info.sampleRate, rate);
    } else {
      final src = await _sl.loadFile(path);
      final len = _sl.getLength(src);
      await _sl.disposeSource(src);
      mono = await _sl.readSamplesFromFile(path, (len.inMicroseconds * rate / 1e6).round());
    }
    if (mono.isEmpty) throw 'That file has no audio this app can read.';
    final name = path.split(RegExp(r'[\\/]')).last.replaceAll(RegExp(r'\.[^.]+$'), '');
    final take = await _keep(mono, name);
    final c = MsClip(id: DrumPattern.newId(), takeId: take.id, start: max(0, playhead.value), offset: 0, length: mono.length);
    final dest = t;
    edit(() {
      p.takes.add(take);
      _place(dest, c);
    });
    selectedClip.value = c.id;
  }

  Future<MsTake> _keep(Float32List mono, String name) async {
    final id = DrumPattern.newId();
    final path = '${(await _dir()).path}${Platform.pathSeparator}$id.wav';
    await File(path).writeAsBytes(Wav.encode(mono, rate, channels: 1));
    _audio[id] = mono;
    peaks[id] = MsDsp.peaks(mono, per: peakEvery);
    return MsTake(id: id, name: name, path: path, length: mono.length);
  }

  // ------------------------------------------------------------------ mixing

  String _keyOf(MsTrack t) => jsonEncode([for (final c in t.clips) c.toJson()..remove('alts')]) + jsonEncode(t.fx.toJson()) + _pluginKey(t);

  String _pluginKey(MsTrack t) {
    final on = _pluginsOf(t);
    return on.isEmpty ? '' : jsonEncode([p.bpm, p.beatsPerBar, for (final x in on) x.toJson()]);
  }

  List<MsPlugin> _pluginsOf(MsTrack t) => rack == null ? const [] : [for (final x in t.plugins) if (x.on) x];

  /// Each track's audio with its effects, mixed again only where something changed.
  Future<Map<String, MsSound>> _mixTracks() async {
    final out = <String, MsSound>{};
    for (final t in List.of(p.tracks)) {
      if (t.clips.isEmpty) continue;
      final key = _keyOf(t);
      final have = _mixed[t.id];
      if (have != null && have.$1 == key) {
        out[t.id] = have.$2;
        continue;
      }
      final audio = <String, Float32List>{};
      for (final c in t.clips) {
        final take = p.take(c.takeId);
        final a = take == null ? null : await _audioOf(take);
        if (a != null) audio[c.takeId] = a;
      }
      var len = 0;
      for (final c in t.clips) {
        len = max(len, c.end);
      }
      final clips = [for (final c in t.clips) c.toJson()..remove('alts')];
      final plugins = [for (final x in _pluginsOf(t)) MsPlugin.fromJson(x.toJson())], bpm = p.bpm, beats = p.beatsPerBar;
      final dry = await compute(MsDsp.renderTrackJob, (clips, audio, t.fx.toJson(), len));
      final done = plugins.isEmpty ? MsSound(dry) : await rack!.render(plugins, dry, bpm, beats);
      _mixed[t.id] = (key, done);
      out[t.id] = done;
    }
    return out;
  }

  /// The whole song as a stereo WAV (click left out).
  Future<Uint8List?> exportMix() async {
    busy.value = true;
    try {
      final mixed = await _mixTracks();
      final bufs = <Float32List>[], vols = <double>[], pans = <double>[];
      for (final t in p.tracks) {
        final m = mixed[t.id];
        final v = effectiveVolume(t);
        if (m == null || v <= 0) continue;
        final gain = v / max(0.0001, p.master), right = m.right;
        if (right == null) {
          bufs.add(m.left);
          vols.add(gain);
          pans.add(t.pan);
        } else {
          final a = (t.pan.clamp(-1.0, 1.0) + 1) * pi / 4;
          bufs.addAll([m.left, right]);
          vols.addAll([gain * cos(a), gain * sin(a)]);
          pans.addAll([-1, 1]);
        }
      }
      if (bufs.isEmpty) return null;
      final lr = await compute(MsDsp.mixJob, (bufs, vols, pans, p.master));
      return MsDsp.wavStereo(lr);
    } finally {
      busy.value = false;
    }
  }

  // ------------------------------------------------------------------ transport

  void seek(int at) {
    final to = max(0, at);
    if (playing.value && !recording.value) {
      play(from: to);
    } else {
      playhead.value = to;
    }
  }

  Future<void> togglePlay() async {
    if (recording.value) return stopRecording();
    if (_preparing) return stop();
    if (playing.value) {
      final at = _playFrom;
      await stop();
      playhead.value = at; // back to where play started
      return;
    }
    await play();
  }

  /// Plays every track from [from] (the playhead), with the click; [countIn] adds the count-in.
  Future<void> play({int? from, bool countIn = false}) async {
    _restart?.cancel();
    final stopping = _stopVoices();
    final run = _playRun;
    await stopping;
    if (run != _playRun) return;
    final start = max(0, from ?? playhead.value);
    // Kept apart until the song rolls: another start or a stop meanwhile leaves them to us.
    final voices = <(String, SoundHandle)>[];
    final sources = <AudioSource>[];
    Future<bool> overtaken() async {
      if (run == _playRun) return false;
      await _drop(voices, sources);
      return true;
    }

    _preparing = true;
    busy.value = true;
    try {
      await _quietOthers();
      final mixed = await _mixTracks();
      if (await overtaken()) return;
      _countIn = countIn ? p.samplesPerBar * p.countInBars : 0;
      _playFrom = start;
      var end = 0;
      for (final m in mixed.values) {
        end = max(end, m.length);
      }
      _playEnd = end;
      final handles = <SoundHandle>[];
      // The click loops one bar (with the count-in once before it).
      final bar = p.samplesPerBar;
      final click = MsDsp.click(bpm: p.bpm, beatsPerBar: p.beatsPerBar, from: start, length: bar, countInBars: countIn ? p.countInBars : 0, volume: p.clickVolume, clickOn: p.click);
      final cs = await _sl.loadMem('rs_click_${DateTime.now().microsecondsSinceEpoch}.wav', Wav.encode(click, rate, channels: 1));
      sources.add(cs);
      final ch = await _sl.play(cs, paused: true, looping: true, loopingStartAt: Duration(microseconds: (_countIn * 1e6 / rate).round()));
      voices.add(('click', ch));
      handles.add(ch);
      for (final t in p.tracks) {
        var m = mixed[t.id];
        if (m == null || m.length <= start) continue;
        if (recording.value) m = _underPunch(t.id, m);
        final frames = _countIn + m.length - start, right = m.right;
        final Uint8List wav;
        if (right == null) {
          wav = Wav.encode(Float32List(frames)..setRange(_countIn, frames, m.left, start), rate, channels: 1);
        } else {
          final lr = Float32List(frames * 2);
          for (var i = _countIn, j = start; i < frames; i++, j++) {
            lr[i * 2] = m.left[j];
            lr[i * 2 + 1] = right[j];
          }
          wav = MsDsp.wavStereo(lr);
        }
        final src = await _sl.loadMem('rs_${t.id}_${DateTime.now().microsecondsSinceEpoch}.wav', wav);
        sources.add(src);
        if (await overtaken()) return;
        final h = await _sl.play(src, paused: true, volume: effectiveVolume(t), pan: t.pan);
        voices.add((t.id, h));
        handles.add(h);
      }
      if (await overtaken()) return;
      _voices.addAll(voices);
      _sources.addAll(sources);
      final g = _sl.createVoiceGroup();
      _sl.addVoicesToGroup(g, handles);
      _group = g;
      _sl.setPause(g, false);
      _playWall = DateTime.now();
      _clock
        ..reset()
        ..start();
      playing.value = true;
      playhead.value = start - _countIn;
      _tick?.cancel();
      _tick = Timer.periodic(const Duration(milliseconds: 30), (_) => _onTick());
    } catch (e, s) {
      if (run != _playRun) {
        await _drop(voices, sources);
        return;
      }
      CrashLog.error(e, s, where: 'record studio play');
      if (_voices.isEmpty) await _drop(voices, sources);
      await _stopVoices();
      rethrow;
    } finally {
      if (run == _playRun) {
        _preparing = false;
        busy.value = false;
      }
    }
  }

  void _onTick() {
    final e = engine;
    if (_nativeRoll && e != null) {
      if (e.lost) {
        problem.value = 'The audio device was disconnected. What was recorded until then is kept.';
        unawaited(stopRecording());
        return;
      }
      playhead.value = _playFrom - _countIn + max(0, e.position);
      if (recording.value && _punchedOut) unawaited(stopRecording());
      return;
    }
    final at = _playFrom - _countIn + (_clock.elapsedMicroseconds * rate / 1e6).round();
    playhead.value = at;
    if (recording.value && _punchedOut) unawaited(stopRecording());
    if (!recording.value && at > _playEnd + rate ~/ 2) {
      final back = _playFrom;
      stop().then((_) => playhead.value = back);
    }
  }

  void _applyMix() {
    for (final (id, h) in _voices) {
      if (id == 'click') continue;
      final t = track(id);
      if (t == null) continue;
      try {
        _sl.setVolume(h, effectiveVolume(t));
        _sl.setPan(h, t.pan);
      } catch (_) {}
    }
    final e = engine;
    if (e == null || !_engineOpen) return;
    _nativeTracks.forEach((id, i) {
      final t = track(id);
      if (t == null) return;
      final (l, r) = _gains(t);
      if (i.$2 == null) {
        e.songGain(i.$1, l, r);
      } else {
        e.songGain(i.$1, l, 0);
        e.songGain(i.$2!, 0, r);
      }
    });
    _applySlots();
  }

  Future<void> _stopVoices() async {
    _playRun++;
    if (_preparing) {
      _preparing = false;
      busy.value = false;
    }
    _tick?.cancel();
    _clock.stop();
    if (_nativeRoll) {
      _nativeRoll = false;
      engine?.songClear();
      _nativeTracks.clear();
    }
    final g = _group;
    _group = null;
    playing.value = false;
    final voices = [..._voices], sources = [..._sources];
    _voices.clear();
    _sources.clear();
    await _drop(voices, sources);
    if (g != null) {
      try {
        _sl.destroyVoiceGroup(g);
      } catch (_) {}
    }
  }

  Future<void> _drop(List<(String, SoundHandle)> voices, List<AudioSource> sources) async {
    for (final (_, h) in voices) {
      try {
        await _sl.stop(h);
      } catch (_) {}
    }
    for (final s in sources) {
      try {
        await _sl.disposeSource(s);
      } catch (_) {}
    }
  }

  /// Stops whatever else the app is playing, so it isn't heard over the song or recorded into it.
  Future<void> _quietOthers() async {
    if (Get.isRegistered<Player>() && Player.to.isPlaying) await Player.to.stop();
    if (Get.isRegistered<StemPlayer>() && StemPlayer.to.playing.value) await StemPlayer.to.pause();
    if (Get.isRegistered<SamplePlayer>() && SamplePlayer.to.playing.value) await SamplePlayer.to.stop();
    if (Get.isRegistered<RecorderService>() && RecorderService.to.playing.value) await RecorderService.to.stopPlayback();
    if (Get.isRegistered<MusicPlayer>() && MusicPlayer.to.playing.value) await MusicPlayer.to.pause();
  }

  Future<void> stop() async {
    _restart?.cancel();
    if (recording.value) {
      await stopRecording();
      return;
    }
    await _stopVoices();
    if (playhead.value < 0) playhead.value = 0;
  }

  // ------------------------------------------------------------------ recording

  Future<void> refreshInputs() async {
    final e = engine;
    if (e != null) {
      try {
        final list = await e.inputs();
        _inputList = list;
        inputs.assignAll([for (final d in list) InputDevice(id: d.id, label: d.channels > 1 ? '${d.name} (${d.channels} inputs)' : d.name)]);
        if (input.value != null && !list.any((d) => d.id == input.value!.id)) input.value = null;
        _countChannels();
      } catch (e, s) {
        CrashLog.error(e, s, where: 'record studio inputs');
      }
      return;
    }
    try {
      final list = await _rec.listInputDevices();
      inputs.assignAll(list);
      if (input.value != null && !list.any((d) => d.id == input.value!.id)) input.value = null;
    } catch (_) {}
  }

  void setInput(String? id) {
    if (recording.value || _startingRec || measuring.value) return;
    input.value = inputs.where((d) => d.id == id).firstOrNull;
    _countChannels();
    unawaited(_syncEngine());
  }

  void _countChannels() {
    final id = input.value?.id;
    final d = _inputList.where((d) => id == null ? d.isDefault : d.id == id).firstOrNull;
    inputChannels.value = max(1, d?.channels ?? 1);
    if (!canArmSeveral && armed.length > 1 && _recFiles.isEmpty) armed.removeRange(1, armed.length);
  }

  // ------------------------------------------------------------------ the native engine

  List<MsInput> _inputList = const [];
  bool _engineOpen = false;
  String _openFor = '';
  bool _nativeRoll = false;

  /// The engine's track of each of ours; two for stereo ones, left and right.
  final Map<String, (int, int?)> _nativeTracks = {};
  Timer? _meter;
  Future<void> _engineJobs = Future.value();

  /// Something that went wrong by itself, for the screen to show.
  final RxnString problem = RxnString();

  /// What this engine adds to the delay the sound card reports, in ms, for the input in use.
  String get _latencyKey => 'rs_latency_${input.value?.id ?? 'default'}';
  double get latencyMs => engine == null ? p.latencyMs : _box.read<num>(_latencyKey)?.toDouble() ?? 0;

  (double, double) _gains(MsTrack t) {
    final v = effectiveVolume(t), a = (t.pan.clamp(-1.0, 1.0) + 1) * pi / 4; // as SoLoud pans
    return (v * cos(a), v * sin(a));
  }

  Future<void> setMonitor(bool on) async {
    if (on && !await _rec.hasPermission()) throw 'Microphone access is needed to hear the input. Allow it in the system settings.';
    monitor.value = on;
    await _syncEngine();
  }

  /// Opens the engine when it is needed (recording, hearing the input), closes it when not, and
  /// sets up the armed tracks' inputs. Calls run one after the other.
  Future<void> _syncEngine({bool needed = false}) {
    if (engine == null) return Future.value();
    final job = _engineJobs.then((_) => _sync(needed));
    _engineJobs = job.then((_) {}, onError: (Object e) {
      if (needed) return; // the caller shows it
      monitor.value = false;
      problem.value = '$e';
    });
    return needed ? job : _engineJobs;
  }

  Future<void> _sync(bool needed) async {
    final e = engine!;
    final busyNow = _recFiles.isNotEmpty || measuring.value || _startingRec;
    if (!needed && !busyNow && !(monitor.value && armed.isNotEmpty)) {
      if (_engineOpen) {
        _engineOpen = false;
        _meter?.cancel();
        levels.clear();
        await e.close();
      }
      return;
    }
    final want = input.value?.id ?? '';
    if (!_engineOpen || (_recFiles.isEmpty && (_openFor != want || e.lost))) {
      _engineOpen = false;
      final ch = await e.open(want);
      _engineOpen = true;
      _openFor = want;
      inputChannels.value = ch;
      _meter?.cancel();
      _meter = Timer.periodic(const Duration(milliseconds: 50), (_) => _onMeter());
    }
    _applySlots();
    for (var i = 0; i < MsProject.maxTracks; i++) {
      e.slotFx(i, i < armed.length ? track(armed[i])?.fx : null);
    }
  }

  /// Slot i of the engine is the i-th armed track.
  void _applySlots() {
    final e = engine;
    if (e == null || !_engineOpen) return;
    for (var i = 0; i < MsProject.maxTracks; i++) {
      final t = i < armed.length ? track(armed[i]) : null;
      if (t == null || measuring.value) {
        e.slot(i, channel: measuring.value && i == 0 ? (t?.input ?? 0) : -1, monitor: false);
        continue;
      }
      final (l, r) = _gains(t);
      e.slot(i, channel: t.input < inputChannels.value ? t.input : 0, monitor: monitor.value, left: l, right: r);
    }
  }

  void _onMeter() {
    final e = engine;
    if (e == null || !_engineOpen) return;
    if (e.lost && _recFiles.isEmpty && !measuring.value) {
      monitor.value = false;
      problem.value = 'The audio device was disconnected.';
      unawaited(_syncEngine());
      return;
    }
    for (var i = 0; i < armed.length; i++) {
      final a = e.level(i);
      final v = a <= 0.001 ? 0.0 : (1 + 20 * log(a) / ln10 / 60).clamp(0.0, 1.0);
      levels[armed[i]] = v;
      if (_inTake) (livePeaks[armed[i]] ??= []).add(v);
    }
  }

  /// The playhead is where the takes being recorded are.
  bool get _inTake => recording.value && playhead.value >= recFrom.value && playhead.value <= (recTo.value ?? playhead.value);

  void _setTakeRange(int from) {
    _rollFrom = from;
    recFrom.value = p.punch ? p.punchIn : from;
    recTo.value = p.punch ? p.punchOut : null;
  }

  Future<bool> _until(bool Function() done, {int ms = 4000}) async {
    final w = Stopwatch()..start();
    while (!done()) {
      if (w.elapsedMilliseconds > ms) return false;
      await Future<void>.delayed(const Duration(milliseconds: 8));
    }
    return true;
  }

  Future<void> _recordNative(MsEngine e, List<MsTrack> tracks) async {
    final stopping = _stopVoices();
    final run = _playRun; // a stop meanwhile changes it: give up then
    await stopping;
    await _quietOthers();
    if (!await _rec.hasPermission()) throw 'Microphone access is needed to record. Allow it in the system settings.';
    if (run != _playRun) return;
    _preparing = true;
    busy.value = true;
    final dir = await _dir();
    var going = false;
    try {
      await _syncEngine(needed: true);
      final mixed = await _mixTracks();
      if (!await _until(() => e.ready || e.lost) || e.lost) throw 'The sound card did not start. Check the input and try again.';
      if (run != _playRun) return;
      final from = _startOfRecording();
      _setTakeRange(from);
      final bars = p.countInBars;
      final click = MsDsp.click(bpm: p.bpm, beatsPerBar: p.beatsPerBar, from: from, length: p.samplesPerBar, countInBars: bars, volume: p.clickVolume, clickOn: p.click);
      e.songClear();
      _nativeTracks.clear();
      _countIn = click.length - p.samplesPerBar;
      e.songClick(click, _countIn);
      for (final t in tracks) {
        final path = '${dir.path}${Platform.pathSeparator}${DrumPattern.newId()}.wav';
        _recFiles[t.id] = path;
        if (!e.file(armed.indexOf(t.id), path)) throw e.error;
      }
      for (final t in p.tracks) {
        var m = mixed[t.id];
        if (m == null || m.length <= from) continue;
        m = _underPunch(t.id, m);
        final (l, r) = _gains(t);
        final right = m.right;
        _nativeTracks[t.id] = right == null ? (e.songTrack(m.left, l, r), null) : (e.songTrack(m.left, l, 0), e.songTrack(right, 0, r));
      }
      if (!e.record(true)) throw 'The recording could not start.';
      going = true;
      if (!await _until(() => e.written > 0 || e.lost) || e.lost) throw 'Nothing comes in from this input. Check it and try again.';
      if (run != _playRun) return;
      _playFrom = from;
      livePeaks.clear();
      _nativeRoll = true;
      e.roll(from);
      playhead.value = from - _countIn;
      recording.value = true;
      playing.value = true;
      _tick?.cancel();
      _tick = Timer.periodic(const Duration(milliseconds: 30), (_) => _onTick());
    } finally {
      if (!recording.value) {
        e.record(false); // also closes files opened before a failure
        if (going || _recFiles.isNotEmpty) e.songClear();
        for (final f in _recFiles.values) {
          try {
            await File(f).delete();
          } catch (_) {}
        }
        _recFiles.clear();
        _nativeTracks.clear();
      }
      if (run == _playRun) {
        _preparing = false;
        busy.value = false;
      }
    }
  }

  Future<void> _stopNative(MsEngine e) async {
    recording.value = false; // first: a second stop must not come in here
    final rolled = e.position >= 0;
    final lead = e.lead + (latencyMs * rate / 1000).round();
    final ok = e.record(false);
    final dropped = e.dropped;
    final files = Map.of(_recFiles);
    final from = _rollFrom;
    await _stopVoices();
    playhead.value = from;
    try {
      final done = <(MsTrack, MsTake, MsClip)>[];
      for (final MapEntry(key: trackId, value: path) in files.entries) {
        final t = track(trackId);
        final mono = t == null || !rolled ? null : WavReader.mono(await File(path).readAsBytes());
        final id = DrumPattern.newId();
        final c = mono == null ? null : _clipOfTake(id, mono.length, lead);
        if (t == null || mono == null || c == null) {
          await File(path).delete(); // stopped before the take began
          continue;
        }
        _audio[id] = mono;
        peaks[id] = MsDsp.peaks(mono, per: peakEvery);
        done.add((
          t,
          MsTake(id: id, name: _takeName(t), path: path, length: mono.length),
          c,
        ));
      }
      if (done.isNotEmpty) {
        edit(() {
          for (final (t, take, c) in done) {
            p.takes.add(take);
            _place(t, c);
          }
        });
        selectedClip.value = done.first.$3.id;
      }
      if (!ok) {
        problem.value = 'The disk could not save all of the recording. Is it full?';
      } else if (dropped > 0) {
        problem.value = 'The disk was too slow: ${(dropped / rate).toStringAsFixed(1)} s of the recording is missing.';
      }
    } catch (e, s) {
      CrashLog.error(e, s, where: 'record studio takes');
      problem.value = 'The recording could not be opened. Its files are kept.';
    } finally {
      _recFiles.clear();
      livePeaks.clear();
      unawaited(_syncEngine());
    }
  }

  String _takeName(MsTrack t) => '${t.name} take ${p.takes.where((x) => x.name.startsWith('${t.name} take ')).length + 1}';

  /// Plays a few pings out loud, finds them in the input and sets the latency from them. Returns
  /// the ms set, or throws when they weren't heard.
  Future<double> measureLatency() async {
    final e = engine;
    if (e == null || measuring.value || recording.value || _startingRec) throw 'Stop recording first.';
    if (!await _rec.hasPermission()) throw 'Microphone access is needed. Allow it in the system settings.';
    await _stopVoices();
    await _quietOthers();
    measuring.value = true;
    final path = '${(await _dir()).path}${Platform.pathSeparator}latency_test.wav';
    try {
      await _syncEngine(needed: true);
      if (!await _until(() => e.ready || e.lost) || e.lost) throw 'The sound card did not start.';
      final ping = MsDsp.ping();
      final at = [for (var i = 0; i < 5; i++) rate ~/ 4 + i * rate ~/ 2];
      final out = Float32List(rate * 3);
      for (final a in at) {
        out.setAll(a, ping);
      }
      e.songClear();
      e.songClick(out, out.length);
      if (!e.file(0, path) || !e.record(true)) throw e.error;
      if (!await _until(() => e.written > 0)) throw 'Nothing comes in from this input.';
      e.roll(0);
      if (!await _until(() => e.position >= out.length || e.lost, ms: 8000) || e.lost) throw 'The sound card stopped.';
      final lead = e.lead - out.length; // where the pings' buffer starts in the file
      e.record(false);
      final mono = WavReader.mono(await File(path).readAsBytes()) ?? Float32List(0);
      final d = await compute(MsDsp.findDelayJob, (mono, [for (final a in at) a + lead]));
      if (d == null) throw 'The test sound was not heard. Turn the volume up, or hold a headphone to the microphone, and try again.';
      setLatency(d * 1000 / rate);
      return latencyMs;
    } finally {
      e.record(false);
      e.songClear();
      measuring.value = false;
      try {
        await File(path).delete();
      } catch (_) {}
      await _syncEngine();
    }
  }

  // ------------------------------------------------------------------ starting and stopping

  /// Records onto the armed tracks (or the selected one) from the playhead, over the others.
  Future<void> record() async {
    if (recording.value) return stopRecording();
    if (_startingRec || measuring.value || _recFiles.isNotEmpty) return; // still saving the last takes
    _startingRec = true;
    try {
      await _record();
    } finally {
      _startingRec = false;
      if (!recording.value) unawaited(_syncEngine());
    }
  }

  Future<void> _record() async {
    var t = track(armed.firstOrNull) ?? track(selectedTrack.value);
    if (t == null) {
      addTrack();
      t = track(selectedTrack.value);
      if (t == null) return;
    }
    if (armed.isEmpty) armed.add(t.id);
    final e = engine;
    if (e != null) return _recordNative(e, [for (final id in armed) ?track(id)]);
    await _stopVoices();
    await _quietOthers();
    if (!await _rec.hasPermission()) throw 'Microphone access is needed to record. Allow it in the system settings.';
    final path = '${(await _dir()).path}${Platform.pathSeparator}${DrumPattern.newId()}.wav';
    final from = _startOfRecording();
    _setTakeRange(from);
    await _rec.start(
      RecordConfig(encoder: AudioEncoder.wav, sampleRate: rate, numChannels: 1, device: input.value, autoGain: false, echoCancel: false, noiseSuppress: false),
      path: path,
    );
    _recWall = DateTime.now();
    _playWall = null;
    _recFiles[t.id] = path;
    livePeaks.clear();
    recording.value = true;
    final id = t.id;
    _amp = _rec.onAmplitudeChanged(const Duration(milliseconds: 50)).listen((a) {
      final v = ((a.current + 60) / 60).clamp(0.0, 1.0);
      levels[id] = v;
      if (_inTake) (livePeaks[id] ??= []).add(v);
    });
    try {
      await play(from: from, countIn: p.countInBars > 0);
    } catch (e) {
      await _rec.stop();
      await _amp?.cancel();
      recording.value = false;
      _recFiles.clear();
      rethrow;
    }
  }

  bool _stoppingRec = false;

  Future<void> stopRecording() async {
    if (!recording.value) return;
    final e = engine;
    if (e != null) return _stopNative(e);
    if (_stoppingRec) return;
    _stoppingRec = true;
    final String? made;
    try {
      made = await _rec.stop();
      await _amp?.cancel();
    } finally {
      _stoppingRec = false;
      recording.value = false;
    }
    levels.clear();
    final from = _rollFrom;
    final trackId = _recFiles.keys.firstOrNull, rolled = _playWall;
    final path = made ?? _recFiles[trackId];
    _recFiles.clear();
    await _stopVoices();
    playhead.value = from;
    final t = track(trackId);
    if (rolled == null) return; // stopped before the song started: nothing was played yet
    if (path == null || t == null || !File(path).existsSync()) return;
    try {
      final bytes = await File(path).readAsBytes();
      final info = WavReader.info(bytes);
      var mono = WavReader.mono(bytes) ?? Float32List(0);
      if (info != null && info.sampleRate != rate) mono = WavReader.resample(mono, info.sampleRate, rate);
      // The file starts when the recorder did; the song (after the count-in) a little later.
      final lead = (rolled.difference(_recWall).inMicroseconds * rate / 1e6).round() + _countIn + (p.latencyMs * rate / 1000).round();
      final id = DrumPattern.newId();
      final c = _clipOfTake(id, mono.length, lead);
      if (c == null) return; // stopped before the take began
      await File(path).rename('${(await _dir()).path}${Platform.pathSeparator}$id.wav');
      final newPath = '${(await _dir()).path}${Platform.pathSeparator}$id.wav';
      _audio[id] = mono;
      peaks[id] = MsDsp.peaks(mono, per: peakEvery);
      final take = MsTake(id: id, name: _takeName(t), path: newPath, length: mono.length);
      edit(() {
        p.takes.add(take);
        _place(t, c);
      });
      selectedClip.value = c.id;
    } catch (e, s) {
      CrashLog.error(e, s, where: 'record studio take');
    } finally {
      livePeaks.clear();
    }
  }

  @override
  void onClose() {
    _stopVoices();
    _meter?.cancel();
    if (_engineOpen) engine?.close();
    rack?.dispose();
    _rec.dispose();
    super.onClose();
  }
}
