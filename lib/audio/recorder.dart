import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter_soloud/flutter_soloud.dart';
import 'package:get/get.dart';
import 'package:get_storage/get_storage.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import '../audio/pattern.dart';
import '../services/crash_log.dart';
import 'audio_edit.dart';
import 'flex.dart';
import 'wav.dart';
import 'wav_reader.dart';

/// A recording kept on the device.
class Take {
  Take({required this.id, required this.name, required this.path, required this.createdAt, this.bpm, this.durationMs = 0});

  final String id;
  String name;
  final String path;
  final DateTime createdAt;
  double? bpm;
  int durationMs;

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'path': path, 'created_at': createdAt.millisecondsSinceEpoch, 'bpm': bpm, 'duration_ms': durationMs};

  factory Take.fromJson(Map j) => Take(
        id: '${j['id']}',
        name: '${j['name'] ?? 'Take'}',
        path: '${j['path']}',
        createdAt: DateTime.fromMillisecondsSinceEpoch((j['created_at'] as int?) ?? 0),
        bpm: (j['bpm'] as num?)?.toDouble(),
        durationMs: (j['duration_ms'] as int?) ?? 0,
      );
}

/// The recorder and audio editor: record from the microphone, then cut, copy, paste, fade,
/// normalize, gate, reverse, change speed, undo — and analyse the timing of what was played.
class RecorderService extends GetxService {
  static RecorderService get to => Get.find();

  static const rate = 44100;

  final _box = GetStorage();
  final AudioRecorder _rec = AudioRecorder();
  final SoLoud _sl = SoLoud.instance;

  final RxList<Take> takes = <Take>[].obs;
  final Rxn<Take> take = Rxn<Take>();

  // Recording
  final RxBool recording = false.obs;
  final RxBool paused = false.obs;

  /// Input level 0–1 (for the meter) and the live outline of what is being recorded.
  final RxDouble level = 0.0.obs;
  final RxList<double> livePeaks = <double>[].obs;
  final Rx<Duration> recorded = Duration.zero.obs;

  // Editing
  Float32List samples = Float32List(0);
  final RxInt version = 0.obs; // bumped on every edit
  final RxInt selStart = 0.obs;
  final RxInt selEnd = 0.obs;
  final RxInt cursor = 0.obs;
  final RxBool dirty = false.obs;
  Float32List? clipboard;
  final List<Float32List> _undo = [];
  final List<Float32List> _redo = [];

  // Playback
  final RxBool playing = false.obs;
  final RxBool loop = false.obs;
  final RxInt playhead = 0.obs;
  AudioSource? _src;
  SoundHandle? _h;
  Timer? _ticker;
  Timer? _clock;
  StreamSubscription? _amp;
  String? _recPath;

  bool get hasSelection => selEnd.value - selStart.value > 32;
  int get length => samples.length;
  Duration get duration => Duration(microseconds: (samples.length * 1e6 / rate).round());

  Future<RecorderService> start() async {
    takes.assignAll([for (final j in (_box.read<List>('takes') ?? const [])) if (j is Map) Take.fromJson(j)]);
    takes.removeWhere((t) => !File(t.path).existsSync());
    return this;
  }

  void _saveList() => _box.write('takes', [for (final t in takes) t.toJson()]);

  Future<Directory> _dir() async {
    final d = Directory('${(await getApplicationSupportDirectory()).path}${Platform.pathSeparator}recordings');
    await d.create(recursive: true);
    return d;
  }

  // ------------------------------------------------------------------ recording

  Future<bool> hasPermission() => _rec.hasPermission();

  /// Starts recording a new take (WAV, 44.1 kHz mono).
  Future<void> startRecording() async {
    if (recording.value) return;
    await stopPlayback();
    if (!await _rec.hasPermission()) throw 'Microphone access is needed to record. Allow it in the system settings.';
    final id = DrumPattern.newId();
    _recPath = '${(await _dir()).path}${Platform.pathSeparator}$id.wav';
    await _rec.start(const RecordConfig(encoder: AudioEncoder.wav, sampleRate: rate, numChannels: 1), path: _recPath!);
    livePeaks.clear();
    recorded.value = Duration.zero;
    recording.value = true;
    paused.value = false;
    final started = DateTime.now();
    _amp = _rec.onAmplitudeChanged(const Duration(milliseconds: 50)).listen((a) {
      // dBFS (-60…0) to 0–1.
      final v = ((a.current + 60) / 60).clamp(0.0, 1.0);
      level.value = v;
      if (!paused.value) livePeaks.add(v);
    });
    _clock = Timer.periodic(const Duration(milliseconds: 100), (_) {
      if (!paused.value) recorded.value = DateTime.now().difference(started);
    });
  }

  Future<void> pauseRecording() async {
    if (!recording.value) return;
    if (paused.value) {
      await _rec.resume();
    } else {
      await _rec.pause();
    }
    paused.value = !paused.value;
  }

  /// Stops and opens the new take in the editor.
  Future<Take?> stopRecording() async {
    if (!recording.value) return null;
    final path = await _rec.stop();
    await _amp?.cancel();
    _clock?.cancel();
    recording.value = false;
    paused.value = false;
    level.value = 0;
    final file = path ?? _recPath;
    if (file == null || !File(file).existsSync()) return null;
    final n = takes.length + 1;
    final t = Take(id: DrumPattern.newId(), name: 'Take $n', path: file, createdAt: DateTime.now());
    takes.insert(0, t);
    await open(t);
    t.durationMs = duration.inMilliseconds;
    _saveList();
    return t;
  }

  // ------------------------------------------------------------------ takes

  Future<void> open(Take t) async {
    await stopPlayback();
    final bytes = await File(t.path).readAsBytes();
    final info = WavReader.info(bytes);
    var mono = WavReader.mono(bytes) ?? Float32List(0);
    if (info != null && info.sampleRate != rate) mono = WavReader.resample(mono, info.sampleRate, rate);
    samples = mono;
    take.value = t;
    _undo.clear();
    _redo.clear();
    selStart.value = 0;
    selEnd.value = 0;
    cursor.value = 0;
    dirty.value = false;
    version.value++;
  }

  /// Imports an audio file (WAV) as a new take to edit.
  Future<Take> importWav(String path) async {
    final id = DrumPattern.newId();
    final dest = '${(await _dir()).path}${Platform.pathSeparator}$id.wav';
    await File(path).copy(dest);
    final name = path.split(RegExp(r'[\\/]')).last.replaceAll(RegExp(r'\.wav$', caseSensitive: false), '');
    final t = Take(id: id, name: name, path: dest, createdAt: DateTime.now());
    takes.insert(0, t);
    await open(t);
    t.durationMs = duration.inMilliseconds;
    _saveList();
    return t;
  }

  /// Keeps [audio] as a new take (Flashback, played performances, Beat Breaker) and opens it.
  Future<Take> addTake(Float32List audio, String name, {double? bpm, bool open = true}) async {
    final id = DrumPattern.newId();
    final path = '${(await _dir()).path}${Platform.pathSeparator}$id.wav';
    await File(path).writeAsBytes(Wav.encode(audio, rate, channels: 1));
    final t = Take(id: id, name: name, path: path, createdAt: DateTime.now(), bpm: bpm, durationMs: (audio.length * 1000 / rate).round());
    takes.insert(0, t);
    _saveList();
    if (open) await this.open(t);
    return t;
  }

  // ------------------------------------------------------------------ Flex Time

  /// True while a Flex edit is working (they can take a second on long takes).
  final RxBool flexing = false.obs;

  /// Pulls the hits of the selection (or the whole take) to a [bpm] grid; see [Flex.quantize].
  Future<void> quantizeAudio({required double bpm, int perBeat = 4, double strength = 1}) async {
    if (samples.isEmpty || flexing.value) return;
    final (a, b) = _range;
    flexing.value = true;
    try {
      final part = AudioEdit.slice(samples, a, b);
      final done = await compute(Flex.quantizeJob, (part, rate, bpm, perBeat, strength));
      _apply(AudioEdit.insert(AudioEdit.delete(samples, a, b), a, done), selA: a, selB: hasSelection ? a + done.length : null);
    } finally {
      flexing.value = false;
    }
  }

  /// Changes the tempo of the selection (or the take) from [fromBpm] to [toBpm] without changing
  /// the pitch. [slices] moves the hits (drums); otherwise the sound is stretched smoothly.
  Future<void> changeTempo(double fromBpm, double toBpm, {bool slices = true}) async {
    if (samples.isEmpty || flexing.value || fromBpm <= 0 || toBpm <= 0) return;
    final (a, b) = _range;
    flexing.value = true;
    try {
      final part = AudioEdit.slice(samples, a, b);
      final done = await compute(Flex.retimeJob, (part, rate, toBpm / fromBpm, slices));
      _apply(AudioEdit.insert(AudioEdit.delete(samples, a, b), a, done), selA: a, selB: hasSelection ? a + done.length : null);
      final t = take.value;
      if (t != null && !hasSelection) t.bpm = toBpm;
    } finally {
      flexing.value = false;
    }
  }

  /// The take's audio as it is now (for Beat Breaker).
  Float32List get audio => samples;

  Future<void> save() async {
    final t = take.value;
    if (t == null) return;
    await File(t.path).writeAsBytes(Wav.encode(samples, rate, channels: 1));
    t.durationMs = duration.inMilliseconds;
    dirty.value = false;
    _saveList();
    takes.refresh();
  }

  /// A copy of the take (or of the selection) as WAV bytes, for exporting.
  Uint8List exportBytes({bool selectionOnly = false}) {
    final s = selectionOnly && hasSelection ? AudioEdit.slice(samples, selStart.value, selEnd.value) : samples;
    return Wav.encode(s, rate, channels: 1);
  }

  void rename(Take t, String name) {
    t.name = name.trim().isEmpty ? t.name : name.trim();
    _saveList();
    takes.refresh();
  }

  Future<void> deleteTake(Take t) async {
    if (take.value?.id == t.id) {
      await stopPlayback();
      take.value = null;
      samples = Float32List(0);
      version.value++;
    }
    takes.removeWhere((x) => x.id == t.id);
    _saveList();
    try {
      await File(t.path).delete();
    } catch (_) {}
  }

  // ------------------------------------------------------------------ selection and edits

  void select(int a, int b) {
    final x = min(a, b).clamp(0, samples.length), y = max(a, b).clamp(0, samples.length);
    selStart.value = x;
    selEnd.value = y;
    cursor.value = x;
  }

  void selectAll() => select(0, samples.length);

  void clearSelection() {
    selEnd.value = selStart.value;
  }

  (int, int) get _range => hasSelection ? (selStart.value, selEnd.value) : (0, samples.length);

  void _apply(Float32List next, {int? selA, int? selB}) {
    _undo.add(samples);
    if (_undo.length > 25) _undo.removeAt(0);
    _redo.clear();
    samples = next;
    if (selA != null) selStart.value = selA.clamp(0, samples.length);
    if (selB != null) selEnd.value = selB.clamp(0, samples.length);
    if (selEnd.value > samples.length) selEnd.value = samples.length;
    if (selStart.value > samples.length) selStart.value = samples.length;
    dirty.value = true;
    version.value++;
  }

  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;

  void undo() {
    if (_undo.isEmpty) return;
    _redo.add(samples);
    samples = _undo.removeLast();
    dirty.value = true;
    version.value++;
  }

  void redo() {
    if (_redo.isEmpty) return;
    _undo.add(samples);
    samples = _redo.removeLast();
    dirty.value = true;
    version.value++;
  }

  void copy() {
    if (hasSelection) clipboard = AudioEdit.slice(samples, selStart.value, selEnd.value);
  }

  void cut() {
    if (!hasSelection) return;
    copy();
    final a = selStart.value;
    _apply(AudioEdit.delete(samples, a, selEnd.value), selA: a, selB: a);
  }

  void paste() {
    final c = clipboard;
    if (c == null) return;
    final at = hasSelection ? selStart.value : cursor.value;
    final base = hasSelection ? AudioEdit.delete(samples, selStart.value, selEnd.value) : samples;
    _apply(AudioEdit.insert(base, at, c), selA: at, selB: at + c.length);
  }

  void deleteSelection() {
    if (!hasSelection) return;
    final a = selStart.value;
    _apply(AudioEdit.delete(samples, a, selEnd.value), selA: a, selB: a);
  }

  void trimToSelection() {
    if (!hasSelection) return;
    final len = selEnd.value - selStart.value;
    _apply(AudioEdit.trim(samples, selStart.value, selEnd.value), selA: 0, selB: len);
  }

  void silenceSelection() {
    final (a, b) = _range;
    _apply(AudioEdit.silence(samples, a, b));
  }

  void fadeIn() {
    final (a, b) = _range;
    _apply(AudioEdit.fadeIn(samples, a, b));
  }

  void fadeOut() {
    final (a, b) = _range;
    _apply(AudioEdit.fadeOut(samples, a, b));
  }

  void normalize() {
    final (a, b) = _range;
    _apply(AudioEdit.normalize(samples, a, b));
  }

  void amplify(double db) {
    final (a, b) = _range;
    _apply(AudioEdit.amplify(samples, a, b, db));
  }

  void reverse() {
    final (a, b) = _range;
    _apply(AudioEdit.reverse(samples, a, b));
  }

  void noiseGate(double thresholdDb) {
    final (a, b) = _range;
    _apply(AudioEdit.noiseGate(samples, a, b, rate, thresholdDb: thresholdDb));
  }

  void changeSpeed(double ratio) {
    final (a, b) = _range;
    final newLen = ((b - a) / ratio).floor();
    _apply(AudioEdit.changeSpeed(samples, a, b, ratio), selA: a, selB: hasSelection ? a + newLen : null);
  }

  void insertSilence(double seconds) {
    final at = hasSelection ? selStart.value : cursor.value;
    _apply(AudioEdit.insertSilence(samples, at, (seconds * rate).round()));
  }

  /// Trims silence from the start and end.
  void trimSilence() {
    final (a, b) = AudioEdit.soundBounds(samples, rate);
    if (a == 0 && b == samples.length) return;
    _apply(AudioEdit.trim(samples, a, b), selA: 0, selB: 0);
  }

  // ------------------------------------------------------------------ playback

  /// Plays the selection (looping if [loop] is on), or from the cursor to the end.
  Future<void> play() async {
    await stopPlayback();
    if (samples.isEmpty) return;
    final a = hasSelection ? selStart.value : cursor.value.clamp(0, samples.length - 1);
    final b = hasSelection ? selEnd.value : samples.length;
    final part = AudioEdit.slice(samples, a, b);
    try {
      _src = await _sl.loadMem('qsounds_take_${DateTime.now().microsecondsSinceEpoch}.wav', Wav.encode(part, rate, channels: 1));
      _h = await _sl.play(_src!, looping: loop.value && hasSelection);
      playing.value = true;
      _ticker = Timer.periodic(const Duration(milliseconds: 25), (_) {
        final h = _h;
        if (h == null) return;
        if (!_sl.getIsValidVoiceHandle(h)) {
          stopPlayback();
          return;
        }
        final pos = _sl.getPosition(h);
        playhead.value = a + (pos.inMicroseconds * rate / 1e6).round() % max(1, part.length);
      });
    } catch (e, s) {
      CrashLog.error(e, s, where: 'take playback');
      playing.value = false;
    }
  }

  Future<void> stopPlayback() async {
    _ticker?.cancel();
    final h = _h, src = _src;
    _h = null;
    _src = null;
    if (h != null) {
      try {
        await _sl.stop(h);
      } catch (_) {}
    }
    if (src != null) {
      try {
        await _sl.disposeSource(src);
      } catch (_) {}
    }
    playing.value = false;
  }

  Future<void> togglePlay() => playing.value ? stopPlayback() : play();

  @override
  void onClose() {
    stopPlayback();
    _rec.dispose();
    super.onClose();
  }
}
